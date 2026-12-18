import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import UsagebarCore

struct SettingsView: View {
    let model: AppModel

    @State private var priceError: String?
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchError: String?

    var body: some View {
        Form {
            Section("Accounts") {
                ForEach(model.claudeAccounts, id: \.configDir) { account in
                    AccountRow(model: model, account: account,
                               isManual: model.accountSettings.manualConfigDirs.contains(account.configDir))
                }
                Button("Config-Ordner hinzufügen…", action: addConfigDir)
            }
            Section("Preise") {
                LabeledContent("Stand", value: model.priceAsOf ?? "unbekannt")
                Button("Preistabelle importieren…", action: importPrices)
                if let priceError {
                    Text(priceError).font(.caption).foregroundStyle(.red)
                }
            }
            Section("Allgemein") {
                Toggle("Beim Anmelden starten", isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin))
                if let launchError {
                    Text("\(launchError) Ggf. in Systemeinstellungen › Anmeldeobjekte erlauben.")
                        .font(.caption).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 460)
        .onAppear { launchAtLogin = SMAppService.mainApp.status == .enabled }
    }

    private func addConfigDir() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        panel.prompt = "Hinzufügen"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.addManualConfigDir(url.path)
    }

    private func importPrices() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try model.importPrices(from: url)
            priceError = nil
        } catch {
            priceError = "Import fehlgeschlagen: \(error.localizedDescription)"
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchError = SMAppService.mainApp.status == .requiresApproval ? "Autostart wartet auf Freigabe." : nil
        } catch {
            launchError = "Autostart nicht änderbar: \(error.localizedDescription)."
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct AccountRow: View {
    let model: AppModel
    let account: ClaudeAccount
    let isManual: Bool
    @State private var name: String
    @FocusState private var focused: Bool

    init(model: AppModel, account: ClaudeAccount, isManual: Bool) {
        self.model = model; self.account = account; self.isManual = isManual
        _name = State(initialValue: account.name)
    }

    private func commit() {
        if name != account.name { model.rename(configDir: account.configDir, to: name) }
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                TextField("Name", text: $name)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit(commit)
                    .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
                Text(account.configDir).font(.caption).foregroundStyle(.secondary)
            }
            if isManual {
                Button(role: .destructive) { model.removeManualConfigDir(account.configDir) } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("Entfernen")
            }
        }
    }
}
