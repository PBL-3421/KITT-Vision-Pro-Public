import SwiftUI
import RealityKit
import AVFoundation

/// Full immersive garage with an original, procedurally modeled Trans Am interpretation.
struct HologramView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.scenePhase) private var scenePhase
    @State private var animation: EventSubscription?
    @State private var audio = ScannerAudio()
    @State private var soundEnabled = true
    @State private var carAssetStatus = "Loading model…"

    var body: some View {
        RealityView { content, attachments in
            let (garage, purchasedModelLoaded) = await GarageScene.make()
            carAssetStatus = purchasedModelLoaded ? "Imported Trans Am" : "Built-in Trans Am"
            content.add(garage)
            if !ProcessInfo.processInfo.arguments.contains("--car-review"),
               let hud = attachments.entity(for: "hud") {
                hud.position = [-0.4, 1.55, -2.0]
                hud.scale = .init(repeating: 1.15)
                content.add(hud)
            }
            if let controls = attachments.entity(for: "garage-controls") {
                controls.position = [0, 1.02, -1.8]
                content.add(controls)
            }
            var elapsed: Double = 0
            let scanner = garage.findEntity(named: "scanner")
            let lamps = (0..<24).compactMap { scanner?.findEntity(named: "scanner-\($0)") as? ModelEntity }
            let intensities = (0..<64).map { level in
                UnlitMaterial(color: UIColor(red: max(0.025, Double(level)/63), green: 0, blue: 0, alpha: 1))
            }
            let scannerAudio = audio
            animation = content.subscribe(to: SceneEvents.Update.self) { event in
                elapsed += event.deltaTime
                let time = scannerAudio.playbackTime ?? elapsed
                let sweep = (1 - cos(time * .pi / 1.278125)) / 2
                for (index, lamp) in lamps.enumerated() {
                    let distance = abs(Double(index) / 23 - sweep)
                    let intensity = max(0.025, exp(-distance * distance * 100))
                    lamp.model?.materials = [intensities[min(63, Int(intensity * 63))]]
                }
            }
        } attachments: {
            Attachment(id: "hud") {
                CommandCenterView(immersive: true)
                    .environment(model)
            }
            Attachment(id: "garage-controls") {
                HStack(spacing: 18) {
                    Label("GARAGE · SPATIAL PROTOTYPE", systemImage: "car.side")
                    if ScannerAudio.isAvailable {
                        Toggle("Scanner sound", isOn: $soundEnabled)
                            .toggleStyle(.button)
                    }
                    Text(carAssetStatus)
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
                .padding(14)
                .glassBackgroundEffect()
            }
        }
        .onAppear {
            dismissWindow(id: AppModel.compactID)
            if soundEnabled && !model.voiceActivity { audio.start() }
        }
        .onChange(of: soundEnabled) { _, enabled in
            if enabled && scenePhase == .active && !model.voiceActivity { audio.start() }
            else { audio.stop() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && soundEnabled && !model.voiceActivity { audio.start() }
            else { audio.stop() }
        }
        .onChange(of: model.voiceActivity) { _, active in
            if active { audio.stop() }
            else if soundEnabled && scenePhase == .active { audio.start() }
        }
        .onDisappear {
            animation?.cancel()
            animation = nil
            audio.stop()
        }
    }
}

@MainActor
private final class ScannerAudio {
    static var isAvailable: Bool { Bundle.main.url(forResource: "ScannerSweep", withExtension: "wav") != nil }

    private var player: AVAudioPlayer?

    var playbackTime: TimeInterval? {
        guard let player, player.isPlaying else { return nil }
        return player.currentTime
    }

    func start() {
        guard player == nil, let url = Bundle.main.url(forResource: "ScannerSweep", withExtension: "wav") else { return }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.numberOfLoops = -1
            player.volume = 0.5
            player.prepareToPlay()
            player.play()
            self.player = player
        } catch {
            // Audio is optional; the garage remains usable if playback is unavailable.
        }
    }

    func stop() {
        player?.stop()
        player = nil
    }
}

private enum GarageScene {
    @MainActor
    static func make() async -> (Entity, Bool) {
        let root = Entity()
        root.name = "garage"
        // An unlit shell stays black in every direction regardless of garage lights.
        let shell = ModelEntity(mesh: .generateSphere(radius: 40), materials: [UnlitMaterial(color: .black)])
        shell.scale = [-1, 1, 1]
        root.addChild(shell)

        let carPosition: SIMD3<Float> = ProcessInfo.processInfo.arguments.contains("--car-review")
            ? [0, 0, -5] : [2.5, 0, -6.8]
        // Keep a dim surface for contact shadows under the car. The rest of the room has no lit geometry.
        let floor = ModelEntity(
            mesh: .generatePlane(width: 8, depth: 8),
            materials: [SimpleMaterial(color: .init(white: 0.065, alpha: 1), roughness: 1, isMetallic: false)]
        )
        floor.position = carPosition + [0, -0.03, 0]
        root.addChild(floor)
        func spotlight(_ name: String, offset: SIMD3<Float>, target: SIMD3<Float>,
                       intensity: Float, inner: Float, outer: Float, color: UIColor) {
            let light = SpotLight()
            light.name = name
            light.light.color = color
            light.light.intensity = intensity
            light.light.innerAngleInDegrees = inner
            light.light.outerAngleInDegrees = outer
            light.light.attenuationRadius = 8
            light.shadow = SpotLightComponent.Shadow()
            light.look(at: carPosition + target, from: carPosition + offset, relativeTo: nil)
            root.addChild(light)
        }
        // One dominant overhead cone creates a defined pool with a short feathered edge.
        spotlight("Car overhead spotlight", offset: [0, 5.0, 0.4], target: [0, 0, 0],
                  intensity: 100000, inner: 48, outer: 55,
                  color: .init(red: 0.96, green: 0.97, blue: 1, alpha: 1))
        // A restrained front reflection keeps the nose readable without flattening the shadows.
        spotlight("Soft front detail", offset: [-2.0, 2.8, 3.2], target: [0, 0.7, 0.65],
                  intensity: 2800, inner: 14, outer: 24,
                  color: .init(red: 0.88, green: 0.92, blue: 1, alpha: 1))

        let car: Entity
        let purchasedModelLoaded: Bool
        do {
            guard let url = Bundle.main.url(forResource: "KITT", withExtension: "usdz") else {
                throw CocoaError(.fileNoSuchFile)
            }
            car = try await Entity(contentsOf: url)
            car.name = "Purchased KITT Trans Am"
            // Replace the source's static red lenses with our audio-timed scanner.
            car.findEntity(named: "KITT_Scanner_Red_A")?.isEnabled = false
            car.findEntity(named: "KITT_Scanner_Red_B")?.isEnabled = false
            let scanner = Entity()
            scanner.name = "scanner"
            scanner.position = [0.00525, 0.602, 2.132]
            for i in 0..<24 {
                let lamp = glowingBox([0.0205, 0.032, 0.006],
                                      at: [Float(i) * 0.0224 - 0.2576, 0, 0], color: .red)
                lamp.name = "scanner-\(i)"
                scanner.addChild(lamp)
            }
            car.addChild(scanner)
            let redLight = PointLight()
            redLight.light.color = .red
            redLight.light.intensity = 65
            redLight.light.attenuationRadius = 1.8
            redLight.position = [0.00525, 0.60, 2.35]
            car.addChild(redLight)
            purchasedModelLoaded = true
        } catch {
            car = TransAmModel.make()
            purchasedModelLoaded = false
        }
        car.position = carPosition
        car.orientation = simd_quatf(angle: -.pi / 5, axis: [0, 1, 0])
        root.addChild(car)
        return (root, purchasedModelLoaded)
    }

    @MainActor
    private static func glowingBox(_ size: SIMD3<Float>, at position: SIMD3<Float>, color: UIColor) -> ModelEntity {
        let entity = ModelEntity(mesh: .generateBox(size: size), materials: [UnlitMaterial(color: color)])
        entity.position = position
        return entity
    }


}

/// More elaborate immersive-only visualizer. Compact and command-center versions stay unchanged.
struct HolographicVoiceVisualizer: View {
    let isRunning: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !(isRunning || model.speech.isPlaying) || reduceMotion)) { timeline in
            let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = size.width * 0.43
                for ring in 0..<3 {
                    let r = radius + CGFloat(ring) * 8
                    let rect = CGRect(x: center.x - r, y: center.y - r, width: 2*r, height: 2*r)
                    context.stroke(Path(ellipseIn: rect), with: .color(.red.opacity(0.2 - Double(ring)*0.05)), lineWidth: 0.8)
                }
                for tick in 0..<60 {
                    let angle = Double(tick) * .pi / 30 + (isRunning ? time * 0.05 : 0)
                    let inner = radius * 0.94
                    var path = Path()
                    path.move(to: CGPoint(x: center.x + cos(angle)*inner, y: center.y + sin(angle)*inner))
                    path.addLine(to: CGPoint(x: center.x + cos(angle)*(inner+5), y: center.y + sin(angle)*(inner+5)))
                    context.stroke(path, with: .color(.red.opacity(tick % 5 == 0 ? 0.8 : 0.25)), lineWidth: 1)
                }
                for column in 0..<3 {
                    let raw = model.speech.isPlaying ? model.audioLevel : (isRunning ? 0.25 + 0.6 * abs(sin(time*2.8 + Double(column)*0.6)) : 0)
                    for row in 0..<20 {
                        let distance = abs(Double(row) - 9.5) / 10
                        let lit = distance < raw * (column == 1 ? 1 : 0.75)
                        let width = 24.0 * (1 - distance*0.15)
                        let rect = CGRect(x: center.x + Double(column-1)*36 - width/2,
                                          y: center.y + Double(row)*7 - 70, width: width, height: 4)
                        if lit {
                            context.drawLayer { layer in
                                layer.addFilter(.shadow(color: .red, radius: 8))
                                layer.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(.red))
                            }
                        } else {
                            context.fill(Path(rect), with: .color(.red.opacity(0.12)))
                        }
                    }
                }
            }
        }
        .accessibilityLabel("Holographic KITT voice core")
        .accessibilityValue(model.speech.isPlaying ? "KITT speaking" : (isRunning ? "Synthetic demo active" : "Standby"))
    }
}
