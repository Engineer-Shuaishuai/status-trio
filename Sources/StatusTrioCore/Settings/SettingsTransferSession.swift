import Combine
import Foundation

struct SettingsTransferPreview: Identifiable {
    let id = UUID()
    let preferenceCount: Int
    /// Technical field paths. The view explains their meaning in the selected
    /// language and bounds the displayed list rather than rendering arbitrary JSON.
    let warnings: [String]
    let appVersion: String
    let exportedAt: Date
    let suggestedName: String
    fileprivate let preferences: [String: SettingsTransferValue]
    fileprivate let language: LanguagePreference?
    fileprivate let sourceData: Data
}

/// One settings-window session. Validation never mutates the store; confirmation
/// first writes a recoverable file, then uses the normal published setters.
@MainActor
final class SettingsTransferSession: ObservableObject {
    @Published private(set) var preview: SettingsTransferPreview?
    @Published private(set) var lastBackupURL: URL?
    @Published private(set) var canUndo = false
    @Published private(set) var profiles: [SettingsProfile] = []
    @Published private(set) var activeProfileID: UUID?

    private let store: SettingsStore
    private let localization: Localization
    private let backupDirectory: URL
    private let profileDirectory: URL
    private var profileLibrary: SettingsProfileLibrary
    private var profileStoreIsAvailable = true
    private var undoState: UndoState?

    private struct UndoState {
        let preferences: [String: SettingsTransferValue]
        let language: LanguagePreference
        let activeProfileID: UUID?
    }

    init(
        store: SettingsStore,
        localization: Localization,
        backupDirectory: URL? = nil,
        profileDirectory: URL? = nil
    ) {
        self.store = store
        self.localization = localization
        self.backupDirectory = backupDirectory ?? FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        )[0].appendingPathComponent("StatusTrio/Settings Backups", isDirectory: true)
        self.profileDirectory = profileDirectory ?? backupDirectory?.appendingPathComponent(
            "Profiles", isDirectory: true
        ) ?? FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        )[0].appendingPathComponent("StatusTrio/Settings Profiles", isDirectory: true)
        do {
            let library = try SettingsProfileLibrary.load(from: self.profileDirectory)
            profileLibrary = library
            profiles = library.profiles
            activeProfileID = library.activeProfileID
        } catch {
            profileLibrary = SettingsProfileLibrary()
            profileStoreIsAvailable = false
        }
    }

    func exportData() throws -> Data {
        try document().encoded()
    }

    private func document() -> SettingsTransferDocument {
        var preferences = SettingsPreferenceCatalog.snapshot(store)
        preferences["language"] = .string(localization.preference.id)
        return SettingsTransferDocument(
            appVersion: AppMetadata.versionShortString,
            preferences: preferences
        )
    }

    @discardableResult
    func stageImport(_ data: Data, suggestedName: String? = nil) throws -> SettingsTransferPreview {
        // Failed attempts cannot leave an earlier file's confirmation live.
        preview = nil
        let staged = try prepareImport(data, suggestedName: suggestedName)
        preview = staged
        return staged
    }

    private func prepareImport(_ data: Data, suggestedName: String?) throws -> SettingsTransferPreview {
        let document = try SettingsTransferDocument.decode(data)
        var fields = document.preferences
        let languageValue = fields.removeValue(forKey: "language")
        let prepared = SettingsPreferenceCatalog.prepare(fields)
        var warnings = document.unknownFields.map { "document.\($0)" } + prepared.warnings
        var language: LanguagePreference?
        if let languageValue {
            if case .string(let value) = languageValue, value == "system" {
                language = .system
            } else if case .string(let value) = languageValue,
                      let selected = AppLanguage(rawValue: value) {
                language = .language(selected)
            } else {
                language = .system
                warnings.append("language")
            }
        }
        let staged = SettingsTransferPreview(
            preferenceCount: prepared.values.count + (language == nil ? 0 : 1),
            warnings: warnings.sorted(),
            appVersion: document.appVersion,
            exportedAt: document.exportedAt,
            suggestedName: Self.boundedProfileName(
                suggestedName ?? localization.string(.settingsTransferProfileDefaultName)
            ),
            preferences: prepared.values,
            language: language,
            sourceData: data
        )
        return staged
    }

    func cancelImport() {
        preview = nil
    }

    @discardableResult
    func applyImport(named name: String? = nil) throws -> URL {
        guard let staged = preview else { throw SettingsTransferError.noPendingImport }
        var library = try usableProfileLibrary()
        let profileName = try name.map({ try SettingsProfile.normalizedName($0) }) ?? uniqueProfileName(
            basedOn: staged.suggestedName, in: library
        )
        let profile = SettingsProfile(name: profileName, documentData: staged.sourceData)
        try library.add(profile)
        let previous = makeUndoState()
        let backupURL = try writeBackup()
        try library.save(to: profileDirectory)
        profileLibrary = library
        publishProfileState()
        apply(staged)
        finishApplication(previous: previous, backupURL: backupURL)
        return backupURL
    }

    @discardableResult
    func saveCurrentProfile(named name: String) throws -> SettingsProfile {
        var library = try usableProfileLibrary()
        let normalized = try SettingsProfile.normalizedName(name)
        let profile = SettingsProfile(name: normalized, documentData: try exportData())
        try library.add(profile)
        try library.save(to: profileDirectory)
        profileLibrary = library
        publishProfileState()
        return profile
    }

    @discardableResult
    func applyProfile(id: UUID) throws -> URL {
        let library = try usableProfileLibrary()
        guard let profile = library.profiles.first(where: { $0.id == id }) else {
            throw SettingsTransferError.profileNotFound
        }
        let staged = try prepareImport(profile.documentData, suggestedName: profile.name)
        let previous = makeUndoState()
        let backupURL = try writeBackup()
        var updatedLibrary = library
        try updatedLibrary.activate(id: id)
        try updatedLibrary.save(to: profileDirectory)
        profileLibrary = updatedLibrary
        publishProfileState()
        apply(staged)
        finishApplication(previous: previous, backupURL: backupURL)
        return backupURL
    }

    func renameProfile(id: UUID, to name: String) throws {
        var library = try usableProfileLibrary()
        try library.rename(id: id, to: name)
        try library.save(to: profileDirectory)
        profileLibrary = library
        publishProfileState()
    }

    func deleteProfile(id: UUID) throws {
        var library = try usableProfileLibrary()
        try library.delete(id: id)
        try library.save(to: profileDirectory)
        profileLibrary = library
        publishProfileState()
    }

    func exportProfileData(id: UUID) throws -> Data {
        let library = try usableProfileLibrary()
        guard let profile = library.profiles.first(where: { $0.id == id }) else {
            throw SettingsTransferError.profileNotFound
        }
        return profile.documentData
    }

    private func makeUndoState() -> UndoState {
        UndoState(
            preferences: SettingsPreferenceCatalog.snapshot(store),
            language: localization.preference,
            activeProfileID: activeProfileID
        )
    }

    private func writeBackup() throws -> URL {
        // Read live in-memory slider values into the backup, not potentially
        // stale coalesced defaults. No setter or persistent flush before success.
        let backupURL = backupDirectory.appendingPathComponent("StatusTrio-\(UUID().uuidString).json")
        do {
            let backup = try exportData()
            try FileManager.default.createDirectory(
                at: backupDirectory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try backup.write(to: backupURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupURL.path)
            return backupURL
        } catch {
            throw SettingsTransferError.backupFailed
        }
    }

    private func apply(_ staged: SettingsTransferPreview) {
        apply(preferences: staged.preferences, language: staged.language)
    }

    private func apply(
        preferences: [String: SettingsTransferValue],
        language: LanguagePreference?
    ) {
        // A slider's delayed write must not later overwrite imported values.
        store.flushPendingPersists()
        SettingsPreferenceCatalog.apply(preferences, to: store)
        if let language { localization.setPreference(language) }
    }

    private func finishApplication(previous: UndoState, backupURL: URL) {
        undoState = previous
        lastBackupURL = backupURL
        canUndo = true
        preview = nil
    }

    func undoImport() throws {
        guard let previous = undoState else { throw SettingsTransferError.undoUnavailable }
        var library = try usableProfileLibrary()
        if let previousActiveID = previous.activeProfileID,
           library.profiles.contains(where: { $0.id == previousActiveID }) {
            try library.activate(id: previousActiveID)
        } else {
            library.clearActiveProfile()
        }
        try library.save(to: profileDirectory)
        profileLibrary = library
        publishProfileState()
        apply(preferences: previous.preferences, language: previous.language)
        undoState = nil
        canUndo = false
        preview = nil
    }

    private func usableProfileLibrary() throws -> SettingsProfileLibrary {
        guard profileStoreIsAvailable else { throw SettingsTransferError.profileStoreFailed }
        return profileLibrary
    }

    private func publishProfileState() {
        if profiles != profileLibrary.profiles { profiles = profileLibrary.profiles }
        if activeProfileID != profileLibrary.activeProfileID { activeProfileID = profileLibrary.activeProfileID }
    }

    private func uniqueProfileName(basedOn name: String, in library: SettingsProfileLibrary) -> String {
        let base = Self.boundedProfileName(name)
        if !library.profiles.contains(where: { $0.comparisonName == base.folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: nil
        ) }) { return base }
        for index in 2...SettingsProfileLibrary.maximumProfileCount + 1 {
            let suffix = " \(index)"
            let candidate = String(base.prefix(SettingsProfile.maximumNameLength - suffix.count)) + suffix
            if !library.profiles.contains(where: { $0.comparisonName == candidate.folding(
                options: [.caseInsensitive, .diacriticInsensitive], locale: nil
            ) }) { return candidate }
        }
        return "\(UUID().uuidString)"
    }

    private static func boundedProfileName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let nonempty = trimmed.isEmpty ? "Configuration" : trimmed
        return String(nonempty.prefix(SettingsProfile.maximumNameLength))
    }

}
