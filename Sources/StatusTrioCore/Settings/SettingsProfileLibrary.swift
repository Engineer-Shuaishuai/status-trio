import Foundation

struct SettingsProfile: Identifiable, Codable, Equatable, Sendable {
    static let maximumNameLength = 60

    let id: UUID
    var name: String
    let createdAt: Date
    var updatedAt: Date
    let documentData: Data

    init(id: UUID = UUID(), name: String, createdAt: Date = Date(), documentData: Data) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.documentData = documentData
    }

    static func normalizedName(_ name: String) throws -> String {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, normalized.count <= maximumNameLength else {
            throw SettingsTransferError.invalidProfileName
        }
        return normalized
    }

    var comparisonName: String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

struct SettingsProfileLibrary: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1
    static let maximumProfileCount = 50
    private static let maximumLibraryFileSize = 150 * 1024 * 1024
    private static let filename = "profiles.json"

    private(set) var schemaVersion: Int
    private(set) var profiles: [SettingsProfile]
    private(set) var activeProfileID: UUID?

    init(profiles: [SettingsProfile] = [], activeProfileID: UUID? = nil) {
        self.schemaVersion = Self.currentSchemaVersion
        self.profiles = profiles
        self.activeProfileID = activeProfileID
    }

    static func load(from directory: URL) throws -> Self {
        let url = directory.appendingPathComponent(filename)
        guard FileManager.default.fileExists(atPath: url.path) else { return Self() }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= maximumLibraryFileSize else { throw SettingsTransferError.profileStoreFailed }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let library = try decoder.decode(Self.self, from: data)
        try library.validate()
        return library
    }

    func save(to directory: URL) throws {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(self)
        guard data.count <= Self.maximumLibraryFileSize else { throw SettingsTransferError.profileStoreFailed }
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let url = directory.appendingPathComponent(Self.filename)
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            throw SettingsTransferError.profileStoreFailed
        }
    }

    mutating func add(_ profile: SettingsProfile) throws {
        guard profiles.count < Self.maximumProfileCount else { throw SettingsTransferError.tooManyProfiles }
        guard !profiles.contains(where: { $0.comparisonName == profile.comparisonName }) else {
            throw SettingsTransferError.duplicateProfileName
        }
        profiles.append(profile)
        activeProfileID = profile.id
    }

    mutating func rename(id: UUID, to name: String) throws {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else {
            throw SettingsTransferError.profileNotFound
        }
        let normalized = try SettingsProfile.normalizedName(name)
        guard !profiles.contains(where: { $0.id != id && $0.comparisonName == normalized.folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: nil
        ) }) else {
            throw SettingsTransferError.duplicateProfileName
        }
        profiles[index].name = normalized
    }

    mutating func delete(id: UUID) throws {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else {
            throw SettingsTransferError.profileNotFound
        }
        profiles.remove(at: index)
        if activeProfileID == id { activeProfileID = nil }
    }

    mutating func activate(id: UUID) throws {
        guard profiles.contains(where: { $0.id == id }) else { throw SettingsTransferError.profileNotFound }
        activeProfileID = id
    }

    mutating func clearActiveProfile() {
        activeProfileID = nil
    }

    private func validate() throws {
        guard schemaVersion == Self.currentSchemaVersion,
              profiles.count <= Self.maximumProfileCount,
              Set(profiles.map(\.id)).count == profiles.count,
              Set(profiles.map(\.comparisonName)).count == profiles.count,
              activeProfileID == nil || profiles.contains(where: { $0.id == activeProfileID })
        else { throw SettingsTransferError.profileStoreFailed }
        for profile in profiles {
            _ = try SettingsProfile.normalizedName(profile.name)
            guard !profile.documentData.isEmpty,
                  profile.documentData.count <= SettingsTransferDocument.maximumFileSize
            else { throw SettingsTransferError.profileStoreFailed }
        }
    }
}
