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

    var body: some View {
        NavigationStack {
            List {
                ownSection
                newsSection
            }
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
    }

    private var ownSection: some View {
        Section("Il tuo argomento") {
            Button {
                onPick(nil)
                dismiss()
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Scelgo io a voce").font(.headline)
                        Text("Avvia e di' al tutor di cosa vuoi parlare.")
                            .font(.callout)
                            .foregroundStyle(AppColor.fgMuted)
                    }
                } icon: {
                    Image(systemName: "mic.fill")
                }
            }
            TextField("Oppure scrivi un argomento", text: $ownText)
                .textInputAutocapitalization(.sentences)
            Button("Parla di questo") {
                let trimmed = ownText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                onPick(ProxyClient.Topic.own(trimmed))
                dismiss()
            }
            .disabled(ownText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    @ViewBuilder
    private var newsSection: some View {
        Section("Attualità di oggi") {
            if isLoading {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Cerco le notizie di oggi…")
                }
            } else if let errorMessage {
                VStack(spacing: 12) {
                    ContentUnavailableView("Notizie non disponibili", systemImage: "wifi.exclamationmark",
                                           description: Text(errorMessage))
                    Button("Riprova") { Task { await load() } }
                }
            } else if topics.isEmpty {
                Text("Oggi non ho trovato temi. Riprova più tardi.")
                    .foregroundStyle(AppColor.fgMuted)
                Button("Riprova") { Task { await load() } }
            } else {
                ForEach(topics) { (topic: ProxyClient.Topic) in
                    Button {
                        onPick(topic)
                        dismiss()
                    } label: {
                        topicRow(topic)
                    }
                }
            }
        }
    }

    private func topicRow(_ topic: ProxyClient.Topic) -> some View {
        let meta: String = [topic.area, topic.source].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 4) {
            Text(topic.title).font(.headline).foregroundStyle(AppColor.fg)
            Text(topic.summary).font(.callout).foregroundStyle(AppColor.fgMuted).lineLimit(3)
            Text(meta).font(.caption).foregroundStyle(AppColor.fgMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
