import SwiftUI

struct ContentView: View {
    @Environment(ConversationEngine.self) private var engine
    @State private var showTopics = false
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                TranscriptView(session: engine.session)

                if let p = engine.lastPronunciation {
                    PronunciationBadge(summary: p)
                }

                Text(statusText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 44)

                if engine.isActive {
                    HStack(spacing: 12) {
                        Button("Fine sessione") { engine.wrapUp() }
                            .buttonStyle(.bordered)
                        Button("Stop", role: .destructive) { engine.stop() }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    VStack(spacing: 10) {
                        Button {
                            Task { await engine.start() }
                        } label: {
                            Label("Chiacchierata libera", systemImage: "bubble.left.and.bubble.right.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)

                        Button {
                            showTopics = true
                        } label: {
                            Label("Attualità", systemImage: "newspaper.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)

                        Button {} label: {
                            Label("Test di livello (in arrivo)", systemImage: "chart.line.uptrend.xyaxis")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(true)
                    }
                }
            }
            .padding()
            .navigationTitle("English Tutor")
            .toolbar {
                Button { showSettings = true } label: { Image(systemName: "gearshape") }
            }
            .sheet(isPresented: $showTopics) { TopicsView() }
            .sheet(isPresented: $showSettings) { SettingsView() }
        }
    }

    private var statusText: String {
        switch engine.state {
        case .idle: "Scegli come vuoi parlare. Per proporre tu un argomento, avvia la chiacchierata e dillo."
        case .starting: "Preparo il microfono…"
        case .listening: engine.partialText.isEmpty ? "Ti ascolto…" : "🎙 \(engine.partialText)"
        case .thinking: "Il tutor sta pensando…"
        case .speaking: "Il tutor parla. Puoi interromperlo parlando."
        case .paused: "In pausa."
        case .error(let message): message
        }
    }
}

struct TranscriptView: View {
    let session: TutorSession?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(session?.orderedTurns ?? [], id: \.index) { turn in
                        Text(turn.content)
                            .padding(10)
                            .background(turn.role == "user" ? Color(.secondarySystemBackground) : Color.accentColor.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .frame(maxWidth: .infinity, alignment: turn.role == "user" ? .trailing : .leading)
                            .id(turn.index)
                    }
                }
            }
            .onChange(of: session?.turns.count) { _, _ in
                if let last = session?.orderedTurns.last { proxy.scrollTo(last.index, anchor: .bottom) }
            }
        }
    }
}

struct PronunciationBadge: View {
    let summary: PronunciationSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Pronuncia \(summary.overall) · Accuratezza \(summary.accuracy) · Fluenza \(summary.fluency)"
                 + (summary.prosody.map { " · Prosodia \($0)" } ?? ""))
                .font(.footnote.monospacedDigit())
            if !summary.words.isEmpty {
                Text("Da curare: " + summary.words.map { w in
                    w.phonemes.isEmpty ? w.word : "\(w.word) (/\(w.phonemes.map(\.p).joined(separator: "/, /"))/)"
                }.joined(separator: ", "))
                .font(.footnote)
                .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TopicsView: View {
    @Environment(ConversationEngine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    @State private var topics: [ProxyClient.Topic] = []
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List(topics) { topic in
                Button {
                    dismiss()
                    Task { await engine.start(topic: topic) }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(topic.title).font(.headline)
                        Text(topic.summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                        Text([topic.area, topic.source].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.tertiary)
                    }
                }
            }
            .overlay {
                if topics.isEmpty {
                    if let error { ContentUnavailableView("Notizie non disponibili", systemImage: "wifi.exclamationmark", description: Text(error)) }
                    else { ProgressView("Cerco le notizie di oggi…") }
                }
            }
            .navigationTitle("Attualità")
            .task {
                do { topics = try await engine.fetchTopics() } catch { self.error = error.localizedDescription }
            }
        }
    }
}

struct SettingsView: View {
    @Environment(ConversationEngine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    @State private var token = Keychain.get("appToken") ?? ""
    @State private var proxyURL = AppSettings.proxyBaseURLOverride ?? ""
    @State private var activePoints: [String] = []

    var body: some View {
        NavigationStack {
            Form {
                Section("Accesso al proxy") {
                    SecureField("APP_TOKEN", text: $token)
                    TextField("URL del proxy (vuoto = predefinito)", text: $proxyURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Text(AppConfig.proxyBaseURL.absoluteString).font(.caption).foregroundStyle(.secondary)
                }
                Section("Punti deboli attivi") {
                    if activePoints.isEmpty {
                        Text("Nessuno per ora: si calcolano dal test di livello e dalle sessioni.").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(activePoints, id: \.self) { Text($0).font(.footnote) }
                }
            }
            .navigationTitle("Impostazioni")
            .toolbar {
                Button("Salva") {
                    Keychain.set(token.trimmingCharacters(in: .whitespacesAndNewlines), for: "appToken")
                    AppSettings.proxyBaseURLOverride = proxyURL
                    dismiss()
                }
            }
            .onAppear { activePoints = WeakPointRegistry.shared.weakPointStrings() }
        }
    }
}
