import SwiftUI

/// Scelta dell'argomento: proprio (a voce o scritto) o un tema di attualità di oggi.
struct TopicPickerView: View {
    /// nil = argomento scelto a voce.
    let onPick: (ProxyClient.Topic?) -> Void

    @Environment(ConversationEngine.self) private var engine
    @Environment(\.dismiss) private var dismiss

    @State private var topics: [ProxyClient.Topic] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var ownText = ""
    /// Tema aperto per leggere il riassunto completo e la frase d'apertura.
    @State private var expandedId: String?

    var body: some View {
        NavigationStack {
            List {
                ownSection
                newsSection
            }
            .listSectionSpacing(.compact)
            .navigationTitle("Argomento")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Chiudi") { dismiss() }
                }
            }
            .task { await load() }
        }
        .presentationDetents([.large])
        .capDynamicType()
    }

    private var trimmedOwn: String {
        ownText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func startOwn() {
        guard !trimmedOwn.isEmpty else { return }
        onPick(ProxyClient.Topic.own(trimmedOwn))
        dismiss()
    }

    /// Una riga sola: campo di testo, pulsante a voce a destra. Il tasto Invio avvia l'argomento scritto.
    private var ownSection: some View {
        Section("Il tuo argomento") {
            HStack(spacing: 10) {
                TextField("Scrivi un argomento", text: $ownText)
                    .appFont(.body)
                    .textInputAutocapitalization(.sentences)
                    .submitLabel(.go)
                    .onSubmit { startOwn() }
                Button("Parla di questo") { startOwn() }
                    .appFont(.callout, weight: .semibold)
                    .buttonStyle(.borderless)
                    .disabled(trimmedOwn.isEmpty)
            }
            Button {
                onPick(nil)
                dismiss()
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Scelgo io a voce").appFont(.body).foregroundStyle(AppColor.fg)
                        Text("Avvia e di' al tutor di cosa vuoi parlare.")
                            .appFont(.caption)
                            .foregroundStyle(AppColor.fgMuted)
                    }
                } icon: {
                    Image(systemName: "mic.fill")
                }
            }
        }
    }

    @ViewBuilder
    private var newsSection: some View {
        Section("Attualità di oggi") {
            if isLoading {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Cerco le notizie di oggi…").appFont(.callout)
                }
            } else if let errorMessage {
                VStack(spacing: 8) {
                    ContentUnavailableView("Notizie non disponibili", systemImage: "wifi.exclamationmark",
                                           description: Text(errorMessage))
                    Button("Riprova") { Task { await load() } }
                }
            } else if topics.isEmpty {
                Text("Oggi non ho trovato temi. Riprova più tardi.")
                    .appFont(.callout)
                    .foregroundStyle(AppColor.fgMuted)
                Button("Riprova") { Task { await load() } }
            } else {
                ForEach(topics) { (topic: ProxyClient.Topic) in
                    topicRow(topic)
                }
            }
        }
    }

    private func topicRow(_ topic: ProxyClient.Topic) -> some View {
        let meta: String = [topic.area, topic.source].compactMap { $0 }.joined(separator: " · ")
        let isOpen: Bool = expandedId == topic.id
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                Button {
                    onPick(topic)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(topic.title)
                            .appFont(.headline)
                            .foregroundStyle(AppColor.fg)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(meta)
                            .appFont(.caption)
                            .foregroundStyle(AppColor.accent)
                            .lineLimit(1)
                        if !isOpen {
                            Text(topic.summary)
                                .appFont(.subheadline)
                                .foregroundStyle(AppColor.fgMuted)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button {
                    expandedId = isOpen ? nil : topic.id
                } label: {
                    Image(systemName: isOpen ? "chevron.up.circle" : "chevron.down.circle")
                        .appFont(.title3)
                        .foregroundStyle(AppColor.fgMuted)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isOpen ? "Nascondi i dettagli" : "Mostra i dettagli")
            }
            if isOpen {
                Text(topic.summary)
                    .appFont(.subheadline)
                    .foregroundStyle(AppColor.fg)
                if !topic.opener.isEmpty {
                    Text("Il tutor comincia con: \u{201C}\(topic.opener)\u{201D}")
                        .appFont(.footnote)
                        .foregroundStyle(AppColor.fgMuted)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        do {
            topics = try await engine.fetchTopics()
        } catch {
            errorMessage = ProxyError.from(error).localizedDescription
        }
        isLoading = false
    }
}
