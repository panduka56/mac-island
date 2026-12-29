import Foundation
import SQLite3

struct T3ThreadSnapshot: Equatable, Sendable {
    let threadId: String
    let projectName: String
    let title: String
    let runStatus: String
    let pendingRequests: Int
    let completedAt: String?
    let updatedAt: String
    let startedAt: Date?
    let agentLabel: String
}

final class T3SourceReader: Sendable {
    private let userdataURL: URL
    private let dbPath: String

    init(userdataURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".t3/userdata")) {
        self.userdataURL = userdataURL
        self.dbPath = userdataURL.appendingPathComponent("statev2.sqlite").path
    }

    func environmentId() -> String {
        let envURL = userdataURL.appendingPathComponent("environment-id")
        if let raw = try? String(contentsOf: envURL, encoding: .utf8) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return "local"
    }

    func deepLink(for threadId: String) -> String {
        let env = environmentId()
        let encodedThread = threadId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? threadId
        return "t3code://threads/\(env)/\(encodedThread)"
    }

    func fetchActiveThreads() -> [T3ThreadSnapshot] {
        guard FileManager.default.fileExists(atPath: dbPath) else { return [] }
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(dbPath, &db, flags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return []
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 400)

        let sql = """
        SELECT
            t.thread_id,
            COALESCE(p.title, 'General'),
            COALESCE(NULLIF(t.title, ''), 'New chat'),
            COALESCE(r.status, ''),
            (SELECT count(*) FROM orchestration_v2_projection_runtime_requests rr
             WHERE rr.thread_id = t.thread_id AND rr.status = 'pending'),
            r.completed_at,
            COALESCE(t.updated_at, ''),
            COALESCE(r.requested_at, ''),
            COALESCE(r.provider, '')
        FROM orchestration_v2_projection_threads t
        LEFT JOIN projection_projects p ON p.project_id = t.project_id
        LEFT JOIN orchestration_v2_projection_runs r ON r.run_id = (
            SELECT r2.run_id FROM orchestration_v2_projection_runs r2
            WHERE r2.thread_id = t.thread_id
            ORDER BY r2.ordinal DESC
            LIMIT 1
        )
        WHERE t.deleted_at IS NULL
          AND t.archived_at IS NULL
          AND t.thread_id NOT LIKE 'thread:delegated-task:%'
        ORDER BY t.updated_at DESC
        LIMIT 30;
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        var results: [T3ThreadSnapshot] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            func col(_ idx: Int32) -> String {
                guard let cStr = sqlite3_column_text(stmt, idx) else { return "" }
                return String(cString: cStr)
            }
            let completed = col(5)
            results.append(
                T3ThreadSnapshot(
                    threadId: col(0),
                    projectName: col(1),
                    title: col(2),
                    runStatus: col(3),
                    pendingRequests: Int(sqlite3_column_int(stmt, 4)),
                    completedAt: completed.isEmpty ? nil : completed,
                    updatedAt: col(6),
                    startedAt: Self.parseDate(col(7)),
                    agentLabel: Self.agentLabel(for: col(8))
                )
            )
        }
        return results
    }

    private static func parseDate(_ raw: String) -> Date? {
        guard !raw.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: raw) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)
    }

    private static func agentLabel(for provider: String) -> String {
        switch provider {
        case "claudeAgent": return "Claude"
        case "codex": return "Codex"
        case "gemini": return "Gemini"
        case "pi": return "Pi"
        default: return provider.capitalized
        }
    }
}
