import AppKit
import Foundation

/// Resolves the icon and colour of each card: explicit values first, then the user's
/// `~/.mac-island/projects.json`, then generic presets, then a stable hash.
@MainActor
final class ProjectThemeStore {
    private struct Rule {
        let keywords: [String]
        let icon: String
        let color: String
    }

    private static let colorKeys = [
        "mint", "aqua", "sky", "indigo", "lavender", "pink", "rose", "coral", "peach", "amber", "gold",
    ]

    // Order matters: the first matching rule wins.
    private static let presets: [Rule] = [
        Rule(keywords: ["github"], icon: "chevron.left.forwardslash.chevron.right", color: "indigo"),
        Rule(keywords: ["git"], icon: "arrow.triangle.branch", color: "coral"),
        Rule(keywords: ["docker"], icon: "shippingbox.fill", color: "sky"),
        Rule(keywords: ["xcode"], icon: "hammer.fill", color: "sky"),
        Rule(keywords: ["swift"], icon: "swift", color: "coral"),
        Rule(keywords: ["deploy"], icon: "paperplane.fill", color: "aqua"),
        Rule(keywords: ["build"], icon: "hammer.fill", color: "amber"),
        Rule(keywords: ["ci"], icon: "checkmark.seal.fill", color: "mint"),
        Rule(keywords: ["claude"], icon: "sparkle", color: "peach"),
        Rule(keywords: ["codex"], icon: "terminal.fill", color: "mint"),
        Rule(keywords: ["gemini"], icon: "sparkles", color: "sky"),
        Rule(keywords: ["t3"], icon: "sparkles", color: "mint"),
        Rule(keywords: ["handy", "voice"], icon: "waveform", color: "coral"),
        Rule(keywords: ["focus", "pomodoro"], icon: "timer", color: "indigo"),
        Rule(keywords: ["render"], icon: "film.fill", color: "lavender"),
        Rule(keywords: ["backup"], icon: "externaldrive.fill", color: "gold"),
        Rule(keywords: ["music"], icon: "music.note", color: "pink"),
    ]

    private let fileURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".mac-island/projects.json")
    private var userRules: [Rule] = []
    private var loadedModification: Date?

    func apply(to item: MacIslandItem) -> MacIslandItem {
        reloadIfNeeded()
        // "T3" as a source says nothing about the project, so it is not used for matching.
        let names = [item.projectName, item.source == "T3" ? "" : item.source]
            .map(Self.normalise)

        func firstValue(_ rules: [Rule], _ value: (Rule) -> String) -> String? {
            for name in names {
                for rule in rules where !value(rule).isEmpty {
                    if rule.keywords.contains(where: { name.contains(Self.normalise($0)) }) { return value(rule) }
                }
            }
            return nil
        }

        let seed = item.projectName.lowercased().unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        let fallbackIcons = ["sparkle", "bolt.fill", "cube.fill", "star.fill"]

        var themed = item
        if !Self.isSymbol(themed.iconName) {
            let candidates = [firstValue(userRules, \.icon), firstValue(Self.presets, \.icon)]
            themed.iconName = candidates.compactMap { $0 }.first(where: Self.isSymbol)
                ?? fallbackIcons[seed % fallbackIcons.count]
        }
        if !Self.colorKeys.contains(themed.colorKey) {
            let candidates = [firstValue(userRules, \.color), firstValue(Self.presets, \.color)]
            themed.colorKey = candidates.compactMap { $0 }.first(where: Self.colorKeys.contains)
                ?? Self.colorKeys[seed % Self.colorKeys.count]
        }
        return themed
    }

    private nonisolated static func isSymbol(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 64 && NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
    }

    /// Lowercased words padded with spaces, so "ci" matches "CI" but not "social".
    private nonisolated static func normalise(_ text: String) -> String {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }
        return " " + words.joined(separator: " ") + " "
    }

    private func reloadIfNeeded() {
        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let modification = attributes?[.modificationDate] as? Date
        guard modification != loadedModification else { return }
        loadedModification = modification

        userRules = []
        guard let data = try? Data(contentsOf: fileURL),
              let json = try? JSONSerialization.jsonObject(with: data) else { return }

        var entries: [(match: [String], body: [String: Any])] = []
        let list = (json as? [[String: Any]]) ?? ((json as? [String: Any])?["rules"] as? [[String: Any]])
        if let list {
            for body in list {
                let match = (body["match"] as? [String]) ?? (body["match"] as? String).map { [$0] } ?? []
                entries.append((match, body))
            }
        } else if let map = json as? [String: Any] {
            // Longest keyword first, so the more specific entry wins.
            for key in map.keys.sorted(by: { ($0.count, $1) > ($1.count, $0) }) {
                if let body = map[key] as? [String: Any] { entries.append(([key], body)) }
            }
        }

        userRules = entries.compactMap { entry in
            // A keyword with no letters or digits would match everything.
            let keywords = entry.match.filter { Self.normalise($0).count > 2 }
            guard !keywords.isEmpty else { return nil }
            return Rule(
                keywords: keywords,
                icon: entry.body["icon"] as? String ?? "",
                color: entry.body["color"] as? String ?? ""
            )
        }
    }
}
