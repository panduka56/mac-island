import ActivityKit
import Foundation

@available(macOS 27.3, *)
public struct MacIslandItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var source: String          // e.g. "T3", "Handy", "Claude", "Deploy", "Render"
    public var status: String          // "listening" | "transcribing" | "needs" | "failed" | "done" | "working" | "focus"
    public var projectName: String
    public var title: String
    public var subtitle: String
    public var deepLinkURL: String
    public var startedAt: Date?        // drives the live timer while working or listening
    public var agentLabel: String      // e.g. "Claude", "Codex"
    public var iconName: String        // SF Symbol, resolved by the host app
    public var colorKey: String        // pastel palette key, resolved by the host app
    public var progress: Double?       // 0.0 ... 1.0
    public var countdownEnd: Date?     // focus timers count down to this
    public var dismissible: Bool

    public init(
        id: String,
        source: String,
        status: String,
        projectName: String,
        title: String,
        subtitle: String,
        deepLinkURL: String,
        startedAt: Date? = nil,
        agentLabel: String = "",
        iconName: String = "",
        colorKey: String = "",
        progress: Double? = nil,
        countdownEnd: Date? = nil,
        dismissible: Bool = false
    ) {
        self.id = id
        self.source = source
        self.status = status
        self.projectName = projectName
        self.title = title
        self.subtitle = subtitle
        self.deepLinkURL = deepLinkURL
        self.startedAt = startedAt
        self.agentLabel = agentLabel
        self.iconName = iconName
        self.colorKey = colorKey
        self.progress = progress
        self.countdownEnd = countdownEnd
        self.dismissible = dismissible
    }
}

@available(macOS 27.3, *)
public struct MacIslandAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var status: String
        public var workingCount: Int
        public var needsCount: Int
        public var doneCount: Int
        public var failedCount: Int
        public var extraCount: Int
        public var primaryURL: String
        public var items: [MacIslandItem]
        public var updatedAt: Date

        public init(
            status: String,
            workingCount: Int,
            needsCount: Int,
            doneCount: Int = 0,
            failedCount: Int = 0,
            extraCount: Int = 0,
            primaryURL: String = "",
            items: [MacIslandItem] = [],
            updatedAt: Date = Date()
        ) {
            self.status = status
            self.workingCount = workingCount
            self.needsCount = needsCount
            self.doneCount = doneCount
            self.failedCount = failedCount
            self.extraCount = extraCount
            self.primaryURL = primaryURL
            self.items = items
            self.updatedAt = updatedAt
        }
    }

    public var hostName: String

    public init(hostName: String = "Mac") {
        self.hostName = hostName
    }
}
