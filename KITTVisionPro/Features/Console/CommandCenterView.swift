import SwiftUI

/// Voice-first workspace: visualizer, artifacts, and a read-only conversation.
struct CommandCenterView: View {
    var immersive = false
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var showSampleDialogue = false
    @State private var reviewConnectionSettings = false
    @AppStorage("kitt.workspaceWidth") private var savedWorkspaceWidth = 900.0
    @GestureState private var workspaceDrag: CGFloat = 0

    private var workspaceWidth: CGFloat {
        immersive ? 900 : Self.clampedWidth(CGFloat(savedWorkspaceWidth) + workspaceDrag)
    }

    private static func clampedWidth(_ width: CGFloat) -> CGFloat {
        min(1240, max(640, width))
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            voicePanel
                .rotation3DEffect(.degrees(22), axis: (x: 0, y: 1, z: 0),
                                  anchor: .trailing, perspective: 0.3)
                .padding(.trailing, 16)
            artifactPanel
            if immersive { Color.clear.frame(width: 16, height: 1) }
            else { workspaceResizeHandle }
            dialoguePanel
                .rotation3DEffect(.degrees(-22), axis: (x: 0, y: 1, z: 0),
                                  anchor: .leading, perspective: 0.3)
        }
        .padding(20)
        .frame(width: (immersive ? 652 : 668) + workspaceWidth, height: 700)
        .onAppear {
            reviewConnectionSettings = !immersive && ProcessInfo.processInfo.arguments.contains("--connection-settings")
        }
        .sheet(isPresented: $reviewConnectionSettings) { ConnectionSettingsView().environment(model) }
    }

    private var workspaceResizeHandle: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 15, weight: .semibold))
            .rotationEffect(.degrees(90))
            .foregroundStyle(.primary)
            .frame(width: 22, height: 48)
            .background(.regularMaterial, in: Capsule())
            .frame(width: 32, height: 660)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .updating($workspaceDrag) { value, translation, _ in
                        translation = value.translation.width
                    }
                    .onEnded { value in
                        savedWorkspaceWidth = Double(Self.clampedWidth(CGFloat(savedWorkspaceWidth) + value.translation.width))
                    }
            )
            .accessibilityLabel("Workspace width")
            .accessibilityValue("\(Int(workspaceWidth)) points")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: savedWorkspaceWidth = Double(Self.clampedWidth(workspaceWidth + 60))
                case .decrement: savedWorkspaceWidth = Double(Self.clampedWidth(workspaceWidth - 60))
                @unknown default: break
                }
            }
            .help("Drag to resize the workspace")
    }

    private var voicePanel: some View {
        VStack(spacing: 10) {
            VStack(spacing: 6) {
                Text("KITT").font(.system(size: 30, weight: .bold, design: .rounded)).italic()
                Text("VOICE INTERFACE").font(.system(size: 10)).tracking(2)
                    .foregroundStyle(.secondary)
            }
            Divider()
            Spacer(minLength: 0)
            Group {
                if immersive { HolographicVoiceVisualizer(isRunning: model.isDemoRunning) }
                else { SegmentedVoiceVisualizer(isRunning: model.isDemoRunning) }
            }
                .frame(width: 204)
                .frame(maxHeight: .infinity)
            Text(model.isDemoRunning ? "DEMO ACTIVE" : (model.voiceActivity ? "VOICE ACTIVE" : "STANDBY"))
                .font(.system(size: 11, design: .monospaced)).tracking(2)
                .foregroundStyle(.red)
            Spacer(minLength: 0)
            VoiceControls()
            Text(model.voiceStatus)
                .font(.caption).foregroundStyle(.secondary)
            Button(immersive ? "Leave garage" : "Compact view",
                   systemImage: immersive ? "door.left.hand.open" : "rectangle.compress.vertical") {
                model.showsCommandCenter = false
                if immersive {
                    Task { @MainActor in
                        await dismissImmersiveSpace()
                        openWindow(id: AppModel.compactID)
                    }
                }
            }
            .font(.callout)
        }
        .padding(22)
        .frame(width: 260, height: 660)
        .background { SmokePane() }
    }

    private var artifactPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center) {
                KITTWordmark()
                Spacer()
                Label("WORKSPACE", systemImage: "square.stack.3d.up")
                    .font(.system(size: 11, weight: .medium)).tracking(2)
                    .foregroundStyle(.secondary)
            }
            Divider()
            if let findings = model.webFindings {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Label("Web findings", systemImage: "globe")
                            .font(.title2)
                        Text(findings.text)
                            .font(.body)
                            .lineSpacing(6)
                            .textSelection(.enabled)
                        Divider()
                        Text("Sources").font(.headline)
                        ForEach(findings.sources) { source in
                            Link(destination: source.url) {
                                Label(source.title, systemImage: "arrow.up.right.square")
                                    .multilineTextAlignment(.leading)
                            }
                            .help(source.url.host ?? "")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 10)
                }
                .environment(\.openURL, OpenURLAction { url in
                    WebFindings.isWebURL(url) ? .systemAction : .discarded
                })
                .id(findings.id)
            } else {
                ContentUnavailableView(
                    "Workspace",
                    systemImage: "square.stack.3d.up",
                    description: Text("Ask KITT to look something up to see its findings and sources here.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(26)
        .frame(width: workspaceWidth, height: 660)
        .background { SmokePane() }
    }

    private var dialoguePanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            panelHeading("CONVERSATION", subtitle: "YOU & KITT", icon: "text.bubble")
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 22) {
                        if model.conversation.isEmpty {
                            if showSampleDialogue {
                                Label("Sample dialogue · Layout preview", systemImage: "eye")
                                    .font(.caption2).foregroundStyle(.secondary)
                                dialogueTurn(speaker: "YOU", text: "KITT, what will appear in the workspace?", isUser: true)
                                dialogueTurn(speaker: "KITT", text: "The things we create together. Your spoken words and my replies will stay here in our conversation.", isUser: false)
                            } else {
                                Text("Your recognized words will appear here first, followed by KITT’s reply.")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                        } else {
                            ForEach(model.conversation) { turn in
                                dialogueTurn(speaker: turn.speaker.rawValue, text: turn.text,
                                             isUser: turn.speaker == .user)
                            }
                        }
                        if !model.voice.transcript.isEmpty {
                            dialogueTurn(speaker: "YOU · LISTENING", text: model.voice.transcript, isUser: true)
                        }
                        if !model.assistantDraft.isEmpty {
                            dialogueTurn(speaker: "KITT · REPLYING", text: model.assistantDraft, isUser: false)
                        }
                        Color.clear.frame(height: 1).id("latest")
                    }
                    .padding(.vertical, 8)
                }
                .onChange(of: model.assistantDraft) { _, _ in
                    proxy.scrollTo("latest", anchor: .bottom)
                }
                .onChange(of: model.voice.transcript) { _, _ in
                    proxy.scrollTo("latest", anchor: .bottom)
                }
                .onChange(of: model.conversation.count) { _, _ in
                    withAnimation { proxy.scrollTo("latest", anchor: .bottom) }
                }
            }
            if model.conversation.isEmpty {
                Button(showSampleDialogue ? "Hide sample dialogue" : "Preview sample dialogue") {
                    showSampleDialogue.toggle()
                }
                .font(.caption)
            }
            Label(model.gateway.status, systemImage: model.gateway.isConnected ? "checkmark.circle" : "network")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(22)
        .frame(width: 320, height: 660)
        .background { SmokePane() }
    }

    private func panelHeading(_ title: String, subtitle: String, icon: String) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(.system(size: 13, weight: .semibold)).tracking(2)
                Text(subtitle).font(.system(size: 9)).tracking(2).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: icon).foregroundStyle(.white.opacity(0.6))
        }
    }

    private func dialogueTurn(speaker: String, text: String, isUser: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(speaker)
                .font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(2)
                .foregroundStyle(isUser ? .white.opacity(0.65) : .red)
            Text(text).font(.system(size: 16)).lineSpacing(5)
                .foregroundStyle(.white.opacity(0.92))
                .textSelection(.enabled)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 14)
                .fill(isUser ? Color.white.opacity(0.05) : Color.red.opacity(0.07))
        }
        .accessibilityElement(children: .combine)
    }
}


/// Crisp native lettering and scanner segments inspired by the concept rendering.
private struct KITTWordmark: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .bottom, spacing: 16) {
                AngularKITTLettering()
                    .frame(width: 190, height: 34)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.white, Color(white: 0.65), .white, Color(white: 0.5)],
                            startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.35), radius: 1, y: 2)
                HStack(spacing: 2) {
                    ForEach(0..<14) { segment in
                        Parallelogram()
                            .fill(Color.red.opacity(max(0.12, 1 - Double(segment) * 0.075)))
                            .frame(width: 7, height: 10)
                    }
                }
                .shadow(color: .red.opacity(0.55), radius: 5)
                .padding(.bottom, 9)
            }
            Text("KNIGHT INDUSTRIES TWO THOUSAND")
                .font(.system(size: 8, weight: .medium, design: .default))
                .fontWidth(.expanded)
                .tracking(1.5)
                .foregroundStyle(.white.opacity(0.8))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("KITT. Knight Industries Two Thousand.")
    }

    /// Custom vector letters: broad, square-cut strokes with a forward shear.
    /// The concept image does not contain an identifiable font file.
    private struct AngularKITTLettering: Shape {
        func path(in rect: CGRect) -> Path {
            let outlines: [[CGPoint]] = [
                // K stem and diagonals.
                [CGPoint(x: 0, y: 0), CGPoint(x: 12, y: 0),
                 CGPoint(x: 12, y: 40), CGPoint(x: 0, y: 40)],
                [CGPoint(x: 10, y: 17), CGPoint(x: 33, y: 0),
                 CGPoint(x: 50, y: 0), CGPoint(x: 26, y: 20),
                 CGPoint(x: 48, y: 40), CGPoint(x: 30, y: 40),
                 CGPoint(x: 10, y: 24)],
                // I.
                [CGPoint(x: 57, y: 0), CGPoint(x: 70, y: 0),
                 CGPoint(x: 70, y: 40), CGPoint(x: 57, y: 40)],
                // First T.
                [CGPoint(x: 78, y: 0), CGPoint(x: 126, y: 0),
                 CGPoint(x: 126, y: 10), CGPoint(x: 109, y: 10),
                 CGPoint(x: 109, y: 40), CGPoint(x: 95, y: 40),
                 CGPoint(x: 95, y: 10), CGPoint(x: 78, y: 10)],
                // Second T.
                [CGPoint(x: 133, y: 0), CGPoint(x: 181, y: 0),
                 CGPoint(x: 181, y: 10), CGPoint(x: 164, y: 10),
                 CGPoint(x: 164, y: 40), CGPoint(x: 150, y: 40),
                 CGPoint(x: 150, y: 10), CGPoint(x: 133, y: 10)]
            ]
            return Path { path in
                for outline in outlines {
                    for (index, point) in outline.enumerated() {
                        let transformed = CGPoint(
                            x: rect.minX + (point.x + (40 - point.y) * 0.32) / 194 * rect.width,
                            y: rect.minY + point.y / 40 * rect.height)
                        if index == 0 { path.move(to: transformed) }
                        else { path.addLine(to: transformed) }
                    }
                    path.closeSubpath()
                }
            }
        }
    }

    private struct Parallelogram: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                let inset = rect.width * 0.35
                path.move(to: CGPoint(x: inset, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.closeSubpath()
            }
        }
    }
}


struct VoiceControls: View {
    @Environment(AppModel.self) private var model
    @State private var showConnection = false
    var body: some View {
        VStack(spacing: 8) {
            if model.isResponding {
                Button("Stop KITT", systemImage: "stop.fill") { model.cancelVoiceTurn() }.tint(.red)
            } else {
                Button(model.voice.state == .listening ? "Done speaking" : "Talk to KITT",
                       systemImage: model.voice.state == .listening ? "checkmark" : "mic.fill") {
                    if model.voice.state == .listening { model.voice.finish() }
                    else { model.beginListening() }
                }
                .tint(.red)
                .disabled(model.voice.state == .authorizing || model.voice.state == .finishing)
            }
            if model.voice.state != .idle {
                Button("Cancel", role: .cancel) { model.cancelVoiceTurn() }.font(.caption)
            }
            Toggle("Hands-free turns", isOn: Binding(get: { model.conversationMode }, set: { model.conversationMode = $0 }))
                .font(.caption).toggleStyle(.button)
            Button(model.gateway.isConnected ? "Connection" : "Connect KITT", systemImage: "link") {
                showConnection = true
            }.font(.caption)
            if let error = model.voice.errorMessage {
                Text(error).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .controlSize(.small)
        .sheet(isPresented: $showConnection) { ConnectionSettingsView().environment(model) }
    }
}
