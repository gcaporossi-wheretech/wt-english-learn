import Foundation

/// Cache su disco delle forme del test, per `formId` + `version` (Application Support: non si svuota da sola).
enum FormCache {
    private static func directory() -> URL? {
        guard let base = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return nil }
        let dir = base.appendingPathComponent("AssessmentForms", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func fileURL(id: String, version: Int) -> URL? {
        directory()?.appendingPathComponent("\(id)-v\(version).json")
    }

    static func load(id: String, version: Int) -> AssessmentForm? {
        guard let url = fileURL(id: id, version: version), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(AssessmentForm.self, from: data)
    }

    /// La versione più alta in cache per quella forma (se il server non risponde).
    static func loadLatest(id: String) -> AssessmentForm? {
        guard let dir = directory(),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return nil }
        let forms = files
            .filter { $0.lastPathComponent.hasPrefix("\(id)-v") }
            .compactMap { try? Data(contentsOf: $0) }
            .compactMap { try? JSONDecoder().decode(AssessmentForm.self, from: $0) }
        return forms.max { $0.version < $1.version }
    }

    static func save(_ data: Data, id: String, version: Int) {
        guard let url = fileURL(id: id, version: version) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
