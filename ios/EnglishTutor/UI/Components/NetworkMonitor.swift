import Foundation
import Network
import Observation

/// Stato della rete, per il banner "Sei offline: vedi solo i dati salvati.".
@MainActor
@Observable
final class NetworkMonitor {
    static let shared = NetworkMonitor()

    private(set) var isOnline = true
    @ObservationIgnored private let monitor = NWPathMonitor()

    private init() {
        Self.start(monitor) { (online: Bool) in
            Task { @MainActor [weak self] in self?.isOnline = online }
        }
    }

    /// Fuori dall'isolamento del MainActor: il gestore viene chiamato su una coda di sistema.
    nonisolated private static func start(_ monitor: NWPathMonitor, onChange: @escaping @Sendable (Bool) -> Void) {
        monitor.pathUpdateHandler = { (path: NWPath) in
            onChange(path.status == .satisfied)
        }
        monitor.start(queue: DispatchQueue(label: "it.wheretech.englishlearn.network"))
    }
}
