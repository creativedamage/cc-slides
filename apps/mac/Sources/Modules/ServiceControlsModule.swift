import SwiftUI

enum ServiceControlsModule: String, Codable, CaseIterable, Sendable {
    case audio
    case mixer
    case timers
    case productionClock

    case tracking
    case alerts
    case combos
    case confidence

    case outputs

    case timecode

    static let defaultOrder: [ServiceControlsModule] = [
        .combos, .timers, .productionClock, .tracking, .audio, .alerts,
        .mixer, .confidence, .outputs, .timecode,
    ]

    var title: String {
        switch self {
        case .audio: "Music"
        case .mixer: "Mixer"
        case .timers: "Timers"
        case .productionClock: "Production Clock"
        case .tracking: "Service Tracking"
        case .alerts: "Alerts"
        case .combos: "Combos"
        case .confidence: "Confidence Monitor"
        case .outputs: "Outputs"
        case .timecode: "Timecode"
        }
    }

    var glyph: GlyphKind {
        switch self {
        case .audio: .audio
        case .mixer: .mixer
        case .timers: .timers
        case .productionClock: .timers
        case .tracking: .timers
        case .alerts: .alerts
        case .combos: .combos
        case .confidence: .confidence
        case .outputs: .screens
        case .timecode: .timers
        }
    }
}

extension View {

    @ViewBuilder
    func draggablePayload(_ payload: String?) -> some View {
        if let payload {
            draggable(payload)
        } else {
            self
        }
    }
}

extension EnvironmentValues {

    @Entry var moduleCompact: Bool = true

    @Entry var runOnly: Bool = false
}
