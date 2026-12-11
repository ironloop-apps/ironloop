import LocalAuthentication
import SwiftUI

struct SettingsView: View {
    @ObservedObject private var backup = BackupManager.shared
    @State private var url = ServerConfig.url?.absoluteString ?? ""
    @State private var token = ServerConfig.token ?? ""
    @State private var showCode = false
    @State private var restoreCode = ""
    @State private var confirmRestore = false
    @State private var testResult: String?

    var body: some View {
        Form {
            Section {
                TextField("Server address (from Tailscale)", text: $url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Access token", text: $token)
                Button("Save and test") { Task { await saveAndTest() } }
                if let testResult {
                    Text(testResult).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Your server")
            } footer: {
                Text("Used for Claude features, scanning, air quality and the encrypted backup. Only this phone has the token.")
            }

            Section {
                LabeledContent("Last backup") {
                    if let last = backup.lastBackup {
                        Text(last, format: .relative(presentation: .named))
                    } else {
                        Text("Never")
                    }
                }
                Button {
                    Task { await backup.backUp() }
                } label: {
                    HStack {
                        Text("Back up now")
                        if backup.running { Spacer(); ProgressView() }
                    }
                }
                .disabled(!ServerConfig.isConfigured || backup.running)
                if let message = backup.message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Backup")
            } footer: {
                Text("Everything is encrypted on this phone before upload. Your server stores it but can't read it. Backs up automatically when you leave the app, at most once a day.")
            }

            Section {
                if showCode {
                    Text(backup.recoveryCode)
                        .font(.system(.body, design: .monospaced).weight(.semibold))
                        .textSelection(.enabled)
                    Text("Write this down and keep it somewhere safe, away from your phone. Without it, a backup can't be opened on a new phone — by anyone, including you.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Button("Show recovery code") { Task { await revealCode() } }
                }
            } header: {
                Text("Recovery code")
            }

            Section {
                TextField("Recovery code", text: $restoreCode, axis: .vertical)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.system(.body, design: .monospaced))
                Button("Restore from backup", role: .destructive) { confirmRestore = true }
                    .disabled(restoreCode.filter(\.isLetter).count + restoreCode.filter(\.isNumber).count < 52 || !ServerConfig.isConfigured)
            } header: {
                Text("Restore on a new phone")
            } footer: {
                Text("Replaces everything on this phone with the latest backup.")
            }

            Section {
                Text("Ironloop keeps your data on this phone and your own server. Claude features send only what you ask about (the text, or the photos you scan) to your server, which asks Claude using your subscription.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Settings")
        .confirmationDialog("Replace everything with the backup?", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("Restore", role: .destructive) { Task { _ = await backup.restore(code: restoreCode) } }
        }
    }

    private func saveAndTest() async {
        ServerConfig.url = URL(string: url.trimmingCharacters(in: .whitespaces))
        ServerConfig.token = token.trimmingCharacters(in: .whitespaces)
        guard var req = ServerConfig.request("v1/backup/app/info") else {
            testResult = "Enter both the address and the token."
            return
        }
        req.timeoutInterval = 10
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            switch (resp as? HTTPURLResponse)?.statusCode {
            case 200: testResult = "Connected."
            case 401: testResult = "The server rejected the token."
            default: testResult = "The server answered, but not as expected."
            }
        } catch {
            testResult = "Couldn't reach the server. Is Tailscale on?"
        }
    }

    /// The recovery code unlocks every backup, so showing it needs Face ID or the passcode.
    private func revealCode() async {
        let ctx = LAContext()
        if (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Show your backup recovery code")) == true {
            showCode = true
        }
    }
}
