import SwiftUI
import AVFoundation

@main
struct KITTVisionProApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup(id: AppModel.compactID) {
            Group {
                if model.showsCommandCenter {
                    CommandCenterView()
                } else {
                    ConsoleView()
                }
            }
            .modifier(VoiceLifecycle(phase: scenePhase))
            .environment(model)
        }
        .windowStyle(.plain)
        .windowResizability(.contentSize)
        .defaultSize(width: 420, height: ConsoleView.minimumHeight)

        ImmersiveSpace(id: AppModel.hologramID) {
            HologramView()
                .modifier(VoiceLifecycle(phase: scenePhase))
                .environment(model)
        }
        .immersionStyle(selection: .constant(.full), in: .full)
    }
}


private struct VoiceLifecycle: ViewModifier {
    let phase: ScenePhase
    @Environment(AppModel.self) private var model
    func body(content: Content) -> some View {
        content
            .onChange(of: phase) { _, phase in
                if phase == .background { model.suspendVoice() }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notice in
                if let value = notice.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                   value == AVAudioSession.InterruptionType.began.rawValue { model.suspendVoice() }
            }
    }
}
