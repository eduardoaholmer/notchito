// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// Advanced page: saving the settings to a file and bringing them back.
struct AdvancedSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @State private var exported: Bool?
    @State private var importFailed = false
    @State private var pendingImport: [String: Any]?
    @State private var showImportConfirm = false
    @State private var showConfigFileConfirm = false

    private var backup: BackupFeatureStrings {
        FeatureStrings.backup(l10n.language)
    }

    var body: some View {
        Form {
            Section(backup.title) {
                Text(backup.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                FlowLayoutLite(spacing: 10) {
                    Button {
                        importFailed = false
                        exported = SettingsBackup.runExportPanel()
                    } label: {
                        Label(backup.exportButton, systemImage: "square.and.arrow.up")
                    }
                    Button {
                        exported = nil
                        importFailed = false
                        guard let url = SettingsBackup.runImportPanel() else { return }
                        if let settings = SettingsBackup.readSettings(at: url) {
                            pendingImport = settings
                            showImportConfirm = true
                        } else {
                            importFailed = true
                        }
                    } label: {
                        Label(backup.importButton, systemImage: "square.and.arrow.down")
                    }
                    Button {
                        exported = nil
                        importFailed = false
                        showConfigFileConfirm = true
                    } label: {
                        Label(backup.configFileButton, systemImage: "doc.badge.gearshape")
                    }
                }
                if exported == true {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(backup.exported).font(.caption).foregroundStyle(.green)
                    }
                } else if exported == false {
                    Text(backup.exportFailed)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if importFailed {
                    Text(backup.invalidFile)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

        }
        .formStyle(.grouped)
        .alert(backup.importConfirmTitle, isPresented: $showImportConfirm) {
            Button(l10n.s.uninstallerCancel, role: .cancel) { pendingImport = nil }
            Button(backup.importAction) {
                if let pendingImport {
                    SettingsBackup.applyAndRelaunch(settings: pendingImport)
                }
            }
        } message: {
            let body = backup.importConfirmBody
            if FileManager.default.fileExists(atPath: SettingsBackup.configFileURL.path) {
                Text(body + "\n\n" + backup.importConfigFileNotice)
            } else {
                Text(body)
            }
        }
        .alert(backup.configFileConfirmTitle, isPresented: $showConfigFileConfirm) {
            Button(l10n.s.uninstallerCancel, role: .cancel) {}
            Button(backup.configFileAction) {
                exported = SettingsBackup.writeConfigFile()
            }
        } message: {
            // The path names the folder XDG_CONFIG_HOME selected, so a user
            // can tell which file a dotfiles manager will see change.
            Text(String(format: backup.configFileConfirmFormat,
                        (SettingsBackup.configFileURL.path as NSString).abbreviatingWithTildeInPath))
        }
    }
}
