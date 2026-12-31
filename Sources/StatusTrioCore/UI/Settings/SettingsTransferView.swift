import SwiftUI
import UniformTypeIdentifiers

/// File selection and confirmation only; the session owns validation, backup and mutation.
@MainActor
struct SettingsTransferView: View {
    @ObservedObject var localization: Localization
    @ObservedObject var session: SettingsTransferSession
    @State private var isImporting = false
    @State private var isExporting = false
    @State private var exportFile: TransferJSONFile?
    @State private var exportFilename = "Status-Trio-Settings.json"
    @State private var message: LocalizationKey?
    @State private var failure: String?
    @State private var importName = ""
    @State private var profileName = ""
    @State private var profileDialog: ProfileDialog?

    init(
        session: SettingsTransferSession,
        localization: Localization
    ) {
        self.session = session
        self.localization = localization
    }

    var body: some View {
        SettingsGroup(
            localization.string(.settingsTransferTitle),
            revealID: "general.group.profiles"
        ) {
            SettingsHintRow(text: localization.string(.settingsTransferDescription))

            SettingsDivider()

            HStack(spacing: 8) {
                Button {
                    beginExport()
                } label: {
                    Label(localization.string(.settingsTransferExport), systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)

                Button {
                    profileName = localization.string(.settingsTransferProfileDefaultName)
                    profileDialog = .save
                } label: {
                    Label(localization.string(.settingsTransferSaveCurrent), systemImage: "plus.square.on.square")
                }
                .buttonStyle(.bordered)

                Button {
                    isImporting = true
                } label: {
                    Label(localization.string(.settingsTransferImport), systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.bordered)

                Spacer(minLength: 0)
            }
            .controlSize(.small)
            .padding(.horizontal, SettingsMetrics.rowPaddingH)
            .padding(.vertical, SettingsMetrics.rowPaddingV)
            .disabled(session.preview != nil || isImporting || isExporting)

            if session.profiles.isEmpty {
                SettingsHintRow(text: localization.string(.settingsTransferProfilesEmpty))
            } else {
                SettingsDivider()
                profileList
            }

            if let preview = session.preview {
                SettingsDivider()
                importPreview(preview)
            }

            if let failure {
                SettingsDivider()
                statusRow(failure, symbol: "exclamationmark.triangle.fill", tint: .red)
            } else if let message, session.preview == nil {
                SettingsDivider()
                statusRow(localization.string(message), symbol: "checkmark.circle.fill", tint: .green)
            }

            if let backup = session.lastBackupURL {
                SettingsDivider()
                backupRow(backup)
            }

            SettingsHintRow(text: localization.string(.settingsTransferExclusions))
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
            receiveImport(result)
        }
        .fileExporter(
            isPresented: $isExporting,
            document: exportFile,
            contentType: .json,
            defaultFilename: exportFilename
        ) { result in
            switch result {
            case .success:
                failure = nil
                message = .settingsTransferExported
            case .failure(let error):
                report(error)
            }
            exportFile = nil
        }
        .alert(profileDialog?.title(localization) ?? "", isPresented: profileDialogPresented) {
            if let profileDialog {
                switch profileDialog {
                case .save, .rename:
                    TextField(
                        localization.string(.settingsTransferProfileName),
                        text: $profileName
                    )
                    Button(localization.string(.settingsTransferCancel), role: .cancel) {
                        self.profileDialog = nil
                    }
                    Button(localization.string(.settingsTransferProfileSaveAction)) {
                        commitProfileDialog(profileDialog)
                    }
                case .delete(let profile):
                    Button(localization.string(.settingsTransferCancel), role: .cancel) {
                        self.profileDialog = nil
                    }
                    Button(localization.string(.settingsTransferProfileDelete), role: .destructive) {
                        deleteProfile(profile)
                    }
                }
            }
        } message: {
            if case .delete(let profile) = profileDialog {
                Text(localization.format(.settingsTransferProfileDeleteMessage, profile.name))
            }
        }
    }

    private var isBusy: Bool {
        session.preview != nil || isImporting || isExporting
    }

    private var profileDialogPresented: Binding<Bool> {
        Binding(
            get: { profileDialog != nil },
            set: { if !$0 { profileDialog = nil } }
        )
    }

    private var profileList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(localization.string(.settingsTransferProfilesTitle))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, SettingsMetrics.rowPaddingH)
                .padding(.top, SettingsMetrics.rowPaddingV)

            ForEach(session.profiles) { profile in
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: session.activeProfileID == profile.id ? "checkmark.circle.fill" : "doc.text")
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(session.activeProfileID == profile.id ? Color.green : Color.secondary)
                        .frame(width: 18, height: 18)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(profile.name)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                                .truncationMode(.tail)
                            if session.activeProfileID == profile.id {
                                Text(localization.string(.settingsTransferProfileActive))
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.green)
                                    .fixedSize()
                            }
                        }
                        Text(localization.format(
                            .settingsTransferProfileUpdated,
                            profile.updatedAt.formatted(
                                .dateTime.year().month().day().hour().minute()
                                    .locale(localization.resolvedLanguage.locale)
                            )
                        ))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    Button(localization.string(.settingsTransferProfileUse)) {
                        applyProfile(profile)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("\(localization.string(.settingsTransferProfileUse)) \(profile.name)")

                    Menu {
                        Button(localization.string(.settingsTransferProfileRename)) {
                            profileName = profile.name
                            profileDialog = .rename(profile)
                        }
                        Button(localization.string(.settingsTransferExport)) {
                            beginProfileExport(profile)
                        }
                        Divider()
                        Button(localization.string(.settingsTransferProfileDelete), role: .destructive) {
                            profileDialog = .delete(profile)
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 14))
                            .frame(width: 22, height: 22)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel(profile.name)
                }
                .disabled(isBusy)
                .padding(.horizontal, SettingsMetrics.rowPaddingH)
                .padding(.vertical, 8)
            }
        }
        .padding(.bottom, 2)
    }

    private func statusRow(_ text: String, symbol: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SettingsMetrics.rowPaddingH)
        .padding(.vertical, 10)
    }

    private func backupRow(_ backup: URL) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(localization.string(.settingsTransferBackup))
                    .font(.system(size: 12, weight: .semibold))
                Text(backup.path)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            Button(localization.string(.settingsTransferUndo)) {
                undoImport()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!session.canUndo || session.preview != nil || isImporting || isExporting)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SettingsMetrics.rowPaddingH)
        .padding(.vertical, SettingsMetrics.rowPaddingV)
    }

    private func importPreview(_ preview: SettingsTransferPreview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(localization.string(.settingsTransferPreviewTitle), systemImage: "doc.text.magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
            Text(localization.string(.settingsTransferPreviewDescription))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 4) {
                Text(localization.string(.settingsTransferProfileName))
                    .font(.system(size: 11, weight: .medium))
                TextField(
                    localization.string(.settingsTransferProfileName),
                    text: $importName
                )
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 320)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(localization.format(.settingsTransferPreferenceCount, preview.preferenceCount))
                Text(localization.format(
                    .settingsTransferSource,
                    preview.appVersion,
                    preview.exportedAt.formatted(
                        .dateTime.year().month().day().hour().minute().locale(localization.resolvedLanguage.locale)
                    )
                ))
                .foregroundStyle(.secondary)
            }
            .font(.system(size: 11))

            if !preview.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                            .accessibilityHidden(true)
                        Text(localization.string(.settingsTransferWarnings))
                            .font(.system(size: 12, weight: .semibold))
                        Spacer(minLength: 0)
                        Text(localization.format(.settingsTransferWarningCount, preview.warnings.count))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(Self.visibleWarnings(preview.warnings).enumerated()), id: \.offset) { _, warning in
                                Text(verbatim: warning)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .frame(maxHeight: 140)
                }
            }

            Divider()
                .opacity(0.4)

            HStack(spacing: 8) {
                Button(localization.string(.settingsTransferConfirm)) {
                    applyImport()
                }
                .buttonStyle(.borderedProminent)

                Button(localization.string(.settingsTransferCancel)) {
                    session.cancelImport()
                    failure = nil
                    message = nil
                }
                .buttonStyle(.bordered)

                Spacer(minLength: 0)
            }
            .controlSize(.small)
        }
        .font(.system(size: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .padding(.horizontal, SettingsMetrics.rowPaddingH)
        .padding(.vertical, SettingsMetrics.rowPaddingV)
    }

    /// Unknown JSON field names are untrusted: bound both row count and per-row text.
    static func visibleWarnings(_ warnings: [String]) -> [String] {
        warnings.prefix(50).map { warning in
            let scalars = warning.unicodeScalars.prefix(257)
            let prefix = String(String.UnicodeScalarView(scalars.prefix(256)))
            return scalars.count > 256 ? prefix + "…" : prefix
        }
    }

    private func beginExport() {
        do {
            exportFile = TransferJSONFile(data: try session.exportData())
            exportFilename = "Status-Trio-Settings.json"
            isExporting = true
        } catch {
            report(error)
        }
    }

    private func beginProfileExport(_ profile: SettingsProfile) {
        do {
            exportFile = TransferJSONFile(data: try session.exportProfileData(id: profile.id))
            let safeName = profile.name.replacingOccurrences(of: "/", with: "-")
            exportFilename = "\(safeName).json"
            isExporting = true
        } catch {
            report(error)
        }
    }

    private func receiveImport(_ result: Result<[URL], Error>) {
        do {
            guard let url = try result.get().first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let data = try Self.readImportData(from: url)
            let staged = try session.stageImport(
                data,
                suggestedName: url.deletingPathExtension().lastPathComponent
            )
            importName = staged.suggestedName
            // Preview is inline, not an alert: export success cannot replace confirmation.
            failure = nil
            message = nil
        } catch {
            report(error)
        }
    }

    static func readImportData(from url: URL) throws -> Data {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, let size = values.fileSize else {
            throw SettingsTransferError.malformedFile
        }
        guard size <= SettingsTransferDocument.maximumFileSize else {
            throw SettingsTransferError.fileTooLarge
        }
        let data = try Data(contentsOf: url)
        guard data.count <= SettingsTransferDocument.maximumFileSize else {
            throw SettingsTransferError.fileTooLarge
        }
        return data
    }

    private func applyImport() {
        do {
            _ = try session.applyImport(named: importName)
            failure = nil
            message = .settingsTransferImported
        } catch {
            report(error)
        }
    }

    private func applyProfile(_ profile: SettingsProfile) {
        do {
            _ = try session.applyProfile(id: profile.id)
            failure = nil
            message = .settingsTransferProfileApplied
        } catch {
            report(error)
        }
    }

    private func commitProfileDialog(_ dialog: ProfileDialog) {
        do {
            switch dialog {
            case .save:
                _ = try session.saveCurrentProfile(named: profileName)
                message = .settingsTransferProfileSaved
            case .rename(let profile):
                try session.renameProfile(id: profile.id, to: profileName)
                message = .settingsTransferProfileRenamed
            case .delete:
                return
            }
            failure = nil
            profileDialog = nil
        } catch {
            profileDialog = nil
            report(error)
        }
    }

    private func deleteProfile(_ profile: SettingsProfile) {
        do {
            try session.deleteProfile(id: profile.id)
            failure = nil
            message = .settingsTransferProfileDeleted
            profileDialog = nil
        } catch {
            profileDialog = nil
            report(error)
        }
    }

    private func undoImport() {
        do {
            try session.undoImport()
            failure = nil
            message = .settingsTransferUndone
        } catch {
            report(error)
        }
    }

    private func report(_ error: Error) {
        let cocoa = error as NSError
        guard !(cocoa.domain == NSCocoaErrorDomain && cocoa.code == NSUserCancelledError) else { return }
        failure = Self.errorMessage(error, localization: localization)
        message = nil
    }

    static func errorMessage(_ error: Error, localization: Localization) -> String {
        guard let transfer = error as? SettingsTransferError else {
            return localization.string(.settingsTransferErrorFileAccess)
        }
        switch transfer {
        case .malformedFile: return localization.string(.settingsTransferErrorMalformedFile)
        case .unsupportedVersion(let version):
            return localization.format(.settingsTransferErrorUnsupportedVersion, version)
        case .fileTooLarge: return localization.string(.settingsTransferErrorFileTooLarge)
        case .noPendingImport: return localization.string(.settingsTransferErrorNoPendingImport)
        case .backupFailed: return localization.string(.settingsTransferErrorBackupFailed)
        case .undoUnavailable: return localization.string(.settingsTransferErrorUndoUnavailable)
        case .invalidProfileName: return localization.string(.settingsTransferErrorInvalidProfileName)
        case .duplicateProfileName: return localization.string(.settingsTransferErrorDuplicateProfileName)
        case .profileNotFound: return localization.string(.settingsTransferErrorProfileNotFound)
        case .tooManyProfiles: return localization.string(.settingsTransferErrorTooManyProfiles)
        case .profileStoreFailed: return localization.string(.settingsTransferErrorProfileStoreFailed)
        }
    }

    private enum ProfileDialog: Identifiable {
        case save
        case rename(SettingsProfile)
        case delete(SettingsProfile)

        var id: String {
            switch self {
            case .save: return "save"
            case .rename(let profile): return "rename-\(profile.id.uuidString)"
            case .delete(let profile): return "delete-\(profile.id.uuidString)"
            }
        }

        @MainActor func title(_ localization: Localization) -> String {
            switch self {
            case .save: return localization.string(.settingsTransferSaveCurrent)
            case .rename: return localization.string(.settingsTransferProfileRename)
            case .delete: return localization.string(.settingsTransferProfileDelete)
            }
        }
    }

    private struct TransferJSONFile: FileDocument {
        static var readableContentTypes: [UTType] { [.json] }
        let data: Data

        init(data: Data) { self.data = data }
        init(configuration: ReadConfiguration) throws {
            guard let data = configuration.file.regularFileContents else {
                throw CocoaError(.fileReadCorruptFile)
            }
            self.data = data
        }
        func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
            FileWrapper(regularFileWithContents: data)
        }
    }
}
