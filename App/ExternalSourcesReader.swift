import Foundation

struct ExternalSourceRecord: Codable, Sendable {
    let id: String
    let source: String
    let status: String          // "needs" | "failed" | "done" | "working" | "focus"
    let project: String
    let title: String
    let subtitle: String?
    let url: String?
    let updatedAt: Double       // epoch seconds
    let startedAt: Double?      // optional epoch seconds, keeps timers steady across updates
    let expiresAt: Double?      // optional epoch seconds TTL
    let alert: Bool?
    let icon: String?           // SF Symbol name
    let color: String?          // palette key
    let progress: Double?       // 0...1, or 0...100
    let countdownEnd: Double?   // optional epoch seconds

    var fraction: Double? {
        guard let progress, progress.isFinite else { return nil }
        return min(max(progress > 1 ? progress / 100 : progress, 0), 1)
    }
}

final class ExternalSourcesReader: Sendable {
    let sourcesDir: URL

    init() {
        self.sourcesDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".mac-island/sources", isDirectory: true)
    }

    func ensureDirectory() {
        try? FileManager.default.createDirectory(at: sourcesDir, withIntermediateDirectories: true)
    }

    func fetchActiveRecords(now: TimeInterval = Date().timeIntervalSince1970) -> [ExternalSourceRecord] {
        ensureDirectory()
        var active: [ExternalSourceRecord] = []

        for (fileURL, record) in storedRecords() {
            if let exp = record.expiresAt, exp < now {
                // Clean up expired transient drops automatically
                try? FileManager.default.removeItem(at: fileURL)
                continue
            }
            active.append(record)
        }

        return active.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Ids are matched against file contents and never turned into paths.
    func remove(recordID: String) {
        for (fileURL, record) in storedRecords() where record.id == recordID {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    func removeAll() {
        for (fileURL, _) in storedRecords() {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    private func storedRecords() -> [(URL, ExternalSourceRecord)] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: sourcesDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let decoder = JSONDecoder()
        return urls.compactMap { fileURL in
            guard fileURL.pathExtension == "json",
                  let data = try? Data(contentsOf: fileURL),
                  let record = try? decoder.decode(ExternalSourceRecord.self, from: data) else {
                return nil
            }
            return (fileURL, record)
        }
    }
}
