import SwiftUI
import UIKit

/// Conversazione vocale a schermo intero: lo schermo conferma ciò che la voce già dice.
struct ConversationView: View {
    @Environment(ConversationEngine.self) private var engine
    @Environment(AppRouter.self) private var router
    @AppStorage(SettingsKey.hapticsEnabled) private var haptics = true

    @State private var showEndDialog = false
    @State private var sawActive = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            mainContent
        }
        .screenBackground()
        .onAppear {
            sawActive = engine.state != .idle
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: engine.state) { old, new in
            if new != .idle { sawActive = true }
            announce(new)
        }
        .onChange(of: engine.wrapUpState) { _, new in
            if new == .finished { openSummaryAfterWrapUp() }
        }
        .sensoryFeedback(trigger: engine.state) { (old: ConversationEngine.State, new: ConversationEngine.State) -> SensoryFeedback? in
            feedback(from: old, to: new)
        }
        .confirmationDialog("Termina la sessione", isPresented: $showEndDialog, titleVisibility: .visible) {
            Button("Termina con riepilogo parlato") { engine.wrapUp() }
            Button("Termina e vai al riepilogo") { router.endConversation(summarize: true) }
            if userTurns < 3 {
                Button("Esci senza salvare", role: .destructive) {
                    engine.discardAndStop()
                    router.closeCover()
                }
            }
            Button("Continua", role: .cancel) {}
        }
    }

    // MARK: Dati

    private var turns: [Turn] { engine.session?.orderedTurns ?? [] }
    private var userTurns: Int { engine.session?.userTurnCount ?? 0 }

    private var isPreparing: Bool {
        engine.state == .starting || (engine.state == .idle && !sawActive)
    }

    private var isClosed: Bool {
        engine.state == .idle && sawActive
    }

    private var stateLabel: String {
        switch engine.state {
        case .idle: return isClosed ? "Sessione chiusa" : "Preparo il microfono…"
        case .starting: return "Preparo il microfono…"
        case .listening: return "Ti ascolto"
        case .thinking: return engine.wrapUpState == .speaking ? "Il tutor sta concludendo…" : "Il tutor sta pensando…"
        case .speaking: return userTurns <= 3 ? "Il tutor parla. Puoi interromperlo parlando." : "Parla il tutor"
        case .paused: return "In pausa"
        case .error(let message): return message
        }
    }

    // MARK: Parti

    private var topBar: some View {
        HStack {
            Text(engine.session?.topicTitle ?? "Libera")
                .font(.footnote)
                .foregroundStyle(AppColor.fgMuted)
                .lineLimit(1)
            Spacer()
            TimelineView(.periodic(from: .now, by: 1.0)) { context in
                let start: Date = engine.session?.startedAt ?? context.date
                Text(Fmt.clock(context.date.timeIntervalSince(start)))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(AppColor.fgMuted)
            }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var mainContent: some View {
        if case .error(let message) = engine.state {
            errorContent(message)
        } else {
            conversationContent
        }
    }

    private func errorContent(_ message: String) -> some View {
        VStack {
            Spacer()
            ErrorPanel(
                kind: engine.errorKind,
                message: message,
                onRetry: { retryAfterError() },
                secondaryTitle: turns.isEmpty ? "Chiudi" : "Termina",
                onSecondary: { router.endConversation(summarize: true) }
            )
            Spacer()
        }
        .padding(.horizontal, 16)
    }

    private var conversationContent: some View {
        VStack(spacing: 16) {
            TranscriptList(turns: turns, partial: engine.state == .listening ? engine.partialText : "")
            if let p = engine.lastPronunciation {
                PronunciationStrip(summary: p, compact: true)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            VoiceStateIndicator(state: engine.state, level: engine.inputLevel, size: 120)
            Text(stateLabel)
                .font(.callout)
                .foregroundStyle(AppColor.fg)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
            controls
        }
    }

    @ViewBuilder
    private var controls: some View {
        if isPreparing {
            BigActionButton(title: "Annulla", systemImage: "xmark", kind: .secondary) {
                engine.discardAndStop()
                router.closeCover()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        } else if isClosed {
            BigActionButton(title: "Chiudi", systemImage: "xmark", kind: .secondary) {
                router.closeCover()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        } else {
            AdaptiveStack(spacing: 16) {
                if engine.state == .paused {
                    BigActionButton(title: "Riprendi", systemImage: "play.fill") {
                        Task { await engine.resume() }
                    }
                } else {
                    BigActionButton(title: "Pausa", systemImage: "pause.fill", kind: .secondary) {
                        engine.pause()
                    }
                }
                BigActionButton(title: "Termina", systemImage: "flag.checkered", kind: .destructive) {
                    showEndDialog = true
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }

    // MARK: Azioni

    private func retryAfterError() {
        if let s = engine.session, s.endedAt == nil, s.orderedTurns.last?.role == "user" {
            engine.retry()
        } else {
            router.restartConversation()
        }
    }

    private func openSummaryAfterWrapUp() {
        if let ended = engine.lastEndedSession {
            router.showSummary(ended)
        } else {
            router.closeCover()
        }
    }

    private func announce(_ state: ConversationEngine.State) {
        var text: String? = nil
        switch state {
        case .listening: text = "Ti ascolto"
        case .thinking: text = "Il tutor sta pensando"
        case .speaking: text = "Il tutor parla"
        case .paused: text = "In pausa"
        default: break
        }
        if let text { AccessibilityNotification.Announcement(text).post() }
    }

    private func feedback(from old: ConversationEngine.State, to new: ConversationEngine.State) -> SensoryFeedback? {
        guard haptics else { return nil }
        switch new {
        case .listening:
            if old == .speaking { return SensoryFeedback.impact(weight: .light) }
            return SensoryFeedback.impact(flexibility: .soft)
        case .paused:
            return SensoryFeedback.impact(weight: .medium)
        case .error:
            return SensoryFeedback.error
        default:
            return nil
        }
    }
}

/// Trascritto con scorrimento automatico e riga "live" per il testo parziale.
struct TranscriptList: View {
    let turns: [Turn]
    let partial: String

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(turns, id: \.index) { (turn: Turn) in
                        TurnBubble(turn: turn).id(turn.index)
                    }
                    if !partial.isEmpty {
                        Text(partial)
                            .italic()
                            .foregroundStyle(AppColor.fgMuted)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .id("partial")
                    }
                }
                .padding(16)
            }
            .onChange(of: turns.count) { _, _ in scrollToEnd(proxy) }
            .onChange(of: partial) { _, _ in scrollToEnd(proxy) }
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        if !partial.isEmpty {
            proxy.scrollTo("partial", anchor: .bottom)
        } else if let last = turns.last {
            proxy.scrollTo(last.index, anchor: .bottom)
        }
    }
}
