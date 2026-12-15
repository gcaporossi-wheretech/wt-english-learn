import SwiftUI

/// Aspetto dell'indicatore vocale, comune a conversazione, esercizio e test.
enum VoiceVisual: Equatable {
    case starting, listening, thinking, speaking, paused, error

    init(_ state: ConversationEngine.State) {
        switch state {
        case .idle, .starting: self = .starting
        case .listening: self = .listening
        case .thinking: self = .thinking
        case .speaking: self = .speaking
        case .paused: self = .paused
        case .error: self = .error
        }
    }

    init(_ activity: AssessmentEngine.Activity) {
        switch activity {
        case .idle: self = .starting
        case .playing: self = .speaking
        case .listening: self = .listening
        case .processing: self = .thinking
        }
    }
}

/// Cerchio con simbolo e animazione per stato (ux-ui §5). Con "Riduci movimento" niente pulsazioni.
struct VoiceStateIndicator: View {
    let visual: VoiceVisual
    var level: Double = 0
    var size: CGFloat = 120

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(state: ConversationEngine.State, level: Double = 0, size: CGFloat = 120) {
        self.visual = VoiceVisual(state)
        self.level = level
        self.size = size
    }

    init(activity: AssessmentEngine.Activity, size: CGFloat = 120) {
        self.visual = VoiceVisual(activity)
        self.level = 0
        self.size = size
    }

    var body: some View {
        ZStack {
            if visual == .listening {
                let scale: CGFloat = reduceMotion ? 1.0 : 1.0 + CGFloat(min(max(level, 0), 1)) * 0.25
                let ringAnimation: Animation? = reduceMotion ? nil : Animation.easeOut(duration: 0.12)
                Circle()
                    .stroke(AppColor.accent.opacity(0.35), lineWidth: 4)
                    .scaleEffect(scale)
                    .animation(ringAnimation, value: level)
            }
            Circle().fill(fillColor)
            symbol
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var fillColor: Color {
        switch visual {
        case .starting, .thinking: return AppColor.accent.opacity(0.85)
        case .listening: return AppColor.accent
        case .speaking: return AppColor.tutorBubble
        case .paused: return AppColor.fgMuted.opacity(0.35)
        case .error: return AppColor.bad.opacity(0.15)
        }
    }

    @ViewBuilder
    private var symbol: some View {
        switch visual {
        case .starting:
            ProgressView().tint(AppColor.onAccent)
        case .listening:
            Image(systemName: "mic.fill").font(.system(size: size * 0.36)).foregroundStyle(AppColor.onAccent)
        case .thinking:
            Image(systemName: "ellipsis")
                .font(.system(size: size * 0.36))
                .foregroundStyle(AppColor.onAccent)
                .symbolEffect(.variableColor.iterative, isActive: !reduceMotion)
        case .speaking:
            Image(systemName: "waveform")
                .font(.system(size: size * 0.36))
                .foregroundStyle(AppColor.accent)
                .symbolEffect(.variableColor.iterative, isActive: !reduceMotion)
        case .paused:
            Image(systemName: "pause.fill").font(.system(size: size * 0.36)).foregroundStyle(AppColor.fg)
        case .error:
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: size * 0.36)).foregroundStyle(AppColor.bad)
        }
    }
}
