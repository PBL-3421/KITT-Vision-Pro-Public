import SwiftUI

struct ConnectionSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var profile = ConnectionProfile.load()
    @State private var gatewayToken = ""
    @State private var voiceToken = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("KITT voice") {
                    TextField("Streaming address · https://…/synthesize/stream", text: $profile.speechURL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Voice-server token", text: $voiceToken)
                }
                Section("OpenClaw pairing") {
                    TextField("Gateway address · wss://…", text: $profile.gatewayURL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Gateway token or OpenClaw setup code", text: $gatewayToken)
                    TextField("Conversation session", text: $profile.sessionKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text("Vision Pro has its own device identity. Approve KITT Vision Pro in OpenClaw’s Devices page when requested. Use a session key for an agent on your own gateway.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Label(model.gateway.status, systemImage: model.gateway.isConnected ? "checkmark.circle" : "network")
                        .font(.caption).lineLimit(3)
                    if let error, error != model.gateway.status { Text(error).font(.caption).foregroundStyle(.red) }
                    if !model.gateway.deviceID.isEmpty {
                        Text("Device: \(model.gateway.deviceID.prefix(12))…").font(.caption2.monospaced())
                    }
                }
            }
            .navigationTitle("Connect KITT")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }.disabled(working)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(working ? "Connecting…" : "Save and connect") { connect() }
                        .tint(.red).disabled(working)
                }
            }
        }
        .frame(width: 660, height: 680)
        .task {
            if ProcessInfo.processInfo.arguments.contains("--check-connection") { connect() }
        }
    }

    private func connect() {
        guard !working else { return }
        working = true
        error = nil
        Task { @MainActor in
            defer { working = false }
            do {
                let gateway = try profile.gateway()
                guard !profile.sessionKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw ConnectionFailure("Enter a conversation session.")
                }
                if !profile.speechURL.isEmpty { _ = try profile.speech() }
                let setupToken = try OpenClawSetupCode.token(from: gatewayToken, for: gateway)
                if !gatewayToken.isEmpty, setupToken == nil {
                    try SecureStore.write(Data(gatewayToken.utf8), account: "bootstrap:\(gateway.absoluteString)")
                    try SecureStore.remove("device:\(gateway.absoluteString)")
                }
                if !voiceToken.isEmpty {
                    let voice = try profile.speech()
                    try SecureStore.write(Data(voiceToken.utf8), account: "speech:\(voice.absoluteString)")
                }
                try profile.save()
                model.cancelVoiceTurn()
                model.gateway.disconnect()
                model.connection = profile
                voiceToken = ""
                try await model.gateway.connect(profile, setupToken: setupToken)
                gatewayToken = ""
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }

}
