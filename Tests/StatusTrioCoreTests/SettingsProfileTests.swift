import Combine
import Foundation
import Testing
@testable import StatusTrioCore

@MainActor
struct SettingsProfileTests {
    private func fixture() throws -> (
        store: SettingsStore,
        localization: Localization,
        backupDirectory: URL,
        profileDirectory: URL,
        defaults: UserDefaults,
        suiteName: String
    ) {
        let suiteName = "SettingsProfileTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suiteName)
        return (
            SettingsStore(defaults: defaults, systemChargeLimit: { nil }),
            Localization(defaults: defaults, preferredLanguages: ["en"]),
            root.appendingPathComponent("Backups"),
            root.appendingPathComponent("Profiles"),
            defaults,
            suiteName
        )
    }

    @Test func namedProfilesPersistSwitchAndUndo() throws {
        let fixture = try fixture()
        defer {
            fixture.defaults.removePersistentDomain(forName: fixture.suiteName)
            try? FileManager.default.removeItem(at: fixture.profileDirectory.deletingLastPathComponent())
        }
        let session = SettingsTransferSession(
            store: fixture.store,
            localization: fixture.localization,
            backupDirectory: fixture.backupDirectory,
            profileDirectory: fixture.profileDirectory
        )
        fixture.store.iconSize = 22
        let laptop = try session.saveCurrentProfile(named: "MacBook")
        fixture.store.iconSize = 34
        let desktop = try session.saveCurrentProfile(named: "Mac Studio")
        fixture.store.iconSize = 36

        _ = try session.applyProfile(id: laptop.id)
        #expect(fixture.store.iconSize == 22)
        #expect(session.activeProfileID == laptop.id)
        #expect(session.canUndo)

        try session.undoImport()
        #expect(fixture.store.iconSize == 36)
        #expect(session.activeProfileID == desktop.id)
        #expect(!session.canUndo)

        let reloaded = SettingsTransferSession(
            store: fixture.store,
            localization: fixture.localization,
            backupDirectory: fixture.backupDirectory,
            profileDirectory: fixture.profileDirectory
        )
        #expect(reloaded.profiles.map(\.name) == ["MacBook", "Mac Studio"])
        #expect(reloaded.activeProfileID == desktop.id)
        _ = try reloaded.applyProfile(id: desktop.id)
        #expect(fixture.store.iconSize == 34)
    }

    @Test func confirmedImportBecomesARawPortableProfile() throws {
        let fixture = try fixture()
        defer {
            fixture.defaults.removePersistentDomain(forName: fixture.suiteName)
            try? FileManager.default.removeItem(at: fixture.profileDirectory.deletingLastPathComponent())
        }
        fixture.store.iconSize = 20
        let session = SettingsTransferSession(
            store: fixture.store,
            localization: fixture.localization,
            backupDirectory: fixture.backupDirectory,
            profileDirectory: fixture.profileDirectory
        )
        let data = try SettingsTransferDocument(
            appVersion: "1.0.8",
            preferences: ["iconSize": .number(32)]
        ).encoded()
        let preview = try session.stageImport(data, suggestedName: "Office")
        #expect(preview.suggestedName == "Office")
        #expect(fixture.store.iconSize == 20)
        #expect(session.profiles.isEmpty)

        _ = try session.applyImport(named: "  Office  ")
        let profile = try #require(session.profiles.first)
        #expect(profile.name == "Office")
        #expect(session.activeProfileID == profile.id)
        #expect(fixture.store.iconSize == 32)
        #expect(try session.exportProfileData(id: profile.id) == data)

        try session.renameProfile(id: profile.id, to: "Mac mini")
        #expect(session.profiles.first?.name == "Mac mini")
        try session.deleteProfile(id: profile.id)
        #expect(session.profiles.isEmpty)
        #expect(session.activeProfileID == nil)
        #expect(fixture.store.iconSize == 32)
    }

    @Test func validatesNamesWithoutReplacingAnExistingProfile() throws {
        let fixture = try fixture()
        defer {
            fixture.defaults.removePersistentDomain(forName: fixture.suiteName)
            try? FileManager.default.removeItem(at: fixture.profileDirectory.deletingLastPathComponent())
        }
        let session = SettingsTransferSession(
            store: fixture.store,
            localization: fixture.localization,
            backupDirectory: fixture.backupDirectory,
            profileDirectory: fixture.profileDirectory
        )
        let original = try session.saveCurrentProfile(named: "Laptop")
        #expect(throws: SettingsTransferError.invalidProfileName) {
            try session.saveCurrentProfile(named: "   ")
        }
        #expect(throws: SettingsTransferError.invalidProfileName) {
            try session.saveCurrentProfile(named: String(repeating: "x", count: 61))
        }
        #expect(throws: SettingsTransferError.duplicateProfileName) {
            try session.saveCurrentProfile(named: " laptop ")
        }
        #expect(session.profiles == [original])
    }

    @Test func damagedProfileStoreBlocksMutationWithoutChangingSettings() throws {
        let fixture = try fixture()
        defer {
            fixture.defaults.removePersistentDomain(forName: fixture.suiteName)
            try? FileManager.default.removeItem(at: fixture.profileDirectory.deletingLastPathComponent())
        }
        try FileManager.default.createDirectory(
            at: fixture.profileDirectory, withIntermediateDirectories: true
        )
        try Data("not json".utf8).write(
            to: fixture.profileDirectory.appendingPathComponent("profiles.json")
        )
        fixture.store.iconSize = 26
        let session = SettingsTransferSession(
            store: fixture.store,
            localization: fixture.localization,
            backupDirectory: fixture.backupDirectory,
            profileDirectory: fixture.profileDirectory
        )
        #expect(throws: SettingsTransferError.profileStoreFailed) {
            try session.saveCurrentProfile(named: "Test")
        }
        _ = try session.stageImport(SettingsTransferDocument(
            appVersion: "1", preferences: ["iconSize": .number(34)]
        ).encoded())
        #expect(throws: SettingsTransferError.profileStoreFailed) {
            try session.applyImport(named: "Imported")
        }
        #expect(fixture.store.iconSize == 26)
        #expect(session.profiles.isEmpty)
    }
}
