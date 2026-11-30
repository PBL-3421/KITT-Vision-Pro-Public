import Foundation

struct SpeechBridgeCommand: Codable {
    let id: UUID
    let session: UUID
    let action: String
    let timestamp: Date
}
struct SpeechBridgeEvent: Codable {
    let session: UUID
    let phase: String
    let text: String
    let level: Double
    let timestamp: Date
    let error: String?
}
