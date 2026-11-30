import SwiftUI

struct ConsoleView: View {
    static let minimumHeight: CGFloat = 760

    @Environment(AppModel.self) private var model
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 8) {
                Text("K.I.T.T.")
                    .font(.system(size: 36, weight: .light, design: .rounded))
                    .tracking(10)
                Text("PROJECT HOLOGRAM")
                    .font(.caption).tracking(4).foregroundStyle(.secondary)
            }

            SegmentedVoiceVisualizer(isRunning: model.isDemoRunning)
                .frame(width: 216, height: 360)

            VoiceControls()
            Text(model.voiceStatus)
                .font(.caption).foregroundStyle(.secondary)

            Button("Enter garage", systemImage: "cube.transparent") {
                Task { await enterGarage() }
            }
            .disabled(model.isTransitioning)
            Button("Command center", systemImage: "rectangle.split.3x1") {
                model.showsCommandCenter = true
            }
            .disabled(model.isTransitioning)
            if let message = model.message {
                Text(message).font(.callout).foregroundStyle(.secondary)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .padding(24)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: Self.minimumHeight)
        .background { SmokePane() }
        .task {
            guard !model.didHandleLaunchPresentation else { return }
            model.didHandleLaunchPresentation = true
            if ProcessInfo.processInfo.arguments.contains("--garage") { await enterGarage() }
        }
    }

    @MainActor
    private func enterGarage() async {
        guard !model.isTransitioning else { return }
        model.isTransitioning = true
        model.message = nil
        defer { model.isTransitioning = false }
        switch await openImmersiveSpace(id: AppModel.hologramID) {
        case .opened: break
        case .userCancelled: model.message = "Garage opening cancelled."
        case .error: model.message = "Unable to open the garage. Please try again."
        @unknown default: model.message = "Garage is unavailable."
        }
    }
}


/// Port of Voice-Visualizer / Version 4 - Apple Silicon's canvas renderer.
/// Shared by non-immersive presentations; measured voice levels override the optional demo.
struct SegmentedVoiceVisualizer: View {
    let isRunning: Bool
    @Environment(AppModel.self) private var model
    @State private var levels = [Double](repeating: 0, count: 3)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Canvas { context, size in
            let sx = size.width / 480
            let sy = size.height / 800
            let barHeight = max(3, 30 * sy)
            let gap = max(1, 3 * sy)
            let midWidth = max(10, 100 * sx)
            let minWidth = midWidth * 0.8
            let top = (size.height - (16 * barHeight + 15 * gap)) / 2

            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.78)))
            for column in 0..<3 {
                let level = levels[column]
                let centerX = size.width * CGFloat(1 + column * 2) / 6
                for row in 1...16 {
                    let distance = row <= 8 ? 8 - row : row - 9
                    let width = midWidth - CGFloat(distance) * (midWidth - minWidth) / 7
                    let rect = CGRect(x: centerX - width / 2,
                                      y: top + CGFloat(row - 1) * (barHeight + gap),
                                      width: width, height: barHeight)
                    let lit = distance == 0 ? level > 0.015 : level * 7 >= Double(distance) - 0.05
                    let color = lit
                        ? Color(red: Double(Int(255 * (1 - Double(distance) * 0.038))) / 255,
                                green: 0, blue: 0)
                        : Color(red: 18 / 255.0, green: 0, blue: 0)
                    if lit {
                        context.drawLayer { glow in
                            glow.addFilter(.shadow(color: .red, radius: max(4, 10 * sx)))
                            glow.fill(Path(rect), with: .color(color))
                        }
                    } else {
                        context.fill(Path(rect), with: .color(color))
                    }
                }
            }
        }
        .accessibilityLabel("KITT voice visualizer, three segmented red columns")
        .accessibilityValue(model.speech.isPlaying ? "KITT speaking" : (isRunning ? "Synthetic voice demo running" : "Idle"))
        .task(id: isRunning || model.speech.isPlaying) {
            // Match the original 60 Hz fast attack (0.42) and slow release (0.10).
            // Stop updates once the idle display has faded to black.
            while !Task.isCancelled {
                let time = Date().timeIntervalSinceReferenceDate
                let raw: Double
                if model.speech.isPlaying { raw = model.audioLevel }
                else if !isRunning { raw = 0 }
                else if reduceMotion { raw = 0.5 }
                else {
                    let voice = 0.30 + 0.22 * abs(sin(time * 3.8))
                        + 0.12 * sin(time * 7.1) + 0.06 * sin(time * 13.5)
                    raw = max(0, min(1, voice * (sin(time * 1.3) > -0.6 ? 1 : 0.25)))
                }
                for column in 0..<3 {
                    let target = min(1, raw * [0.792, 1.1, 0.792][column])
                    levels[column] += (target - levels[column]) * (target > levels[column] ? 0.42 : 0.10)
                }
                if !isRunning && !model.speech.isPlaying && levels.allSatisfy({ $0 < 0.001 }) {
                    levels = [0, 0, 0]
                    return
                }
                do { try await Task.sleep(for: .seconds(1.0 / 60)) }
                catch { return }
            }
        }
    }
}

struct SmokePane: View {
    var body: some View {

            RoundedRectangle(cornerRadius: 28)
                .fill(.ultraThinMaterial)
                .opacity(0.55)
                .overlay {
                    RoundedRectangle(cornerRadius: 28)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.16, green: 0.15, blue: 0.17).opacity(0.42),
                                    Color(red: 0.09, green: 0.085, blue: 0.10).opacity(0.50),
                                    Color(red: 0.18, green: 0.16, blue: 0.16).opacity(0.40)
                                ],
                                startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 28)
                        .strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.42), .white.opacity(0.10),
                                         .white.opacity(0.28)],
                                startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 0.8)
                }

    }
}
