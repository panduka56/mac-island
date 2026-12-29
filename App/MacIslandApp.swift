import ActivityKit
import AppKit
import Foundation
import SwiftUI

@available(macOS 27.3, *)
@MainActor
final class MacIslandCoordinator: ObservableObject {
    private enum Defaults {
        static let handy = "handyVoiceEnabled"
        static let t3 = "t3WatcherEnabled"
    }

    private struct IslandUpdate {
        let state: MacIslandAttributes.ContentState?   // nil ends the activity
        var alertTitle: String?
        var alertBody: String?
        var endImmediately = false                   // user asked, so skip the close animation
    }

    private struct ExternalMark {
        let updatedAt: Double
        let content: String
    }

    @Published var statusLine: String = "Idle"
    @Published var lastError: String?
    @Published var isActivityActive: Bool = false

    @Published var handyEnabled: Bool {
        didSet {
            UserDefaults.standard.set(handyEnabled, forKey: Defaults.handy)
            applyHandySetting()
            refresh(allowAlert: false, userInitiated: true)
        }
    }

    @Published var t3Enabled: Bool {
        didSet {
            UserDefaults.standard.set(t3Enabled, forKey: Defaults.t3)
            // Forget old thread states so switching back on does not replay alerts.
            prevT3Status.removeAll()
            prevT3Pending.removeAll()
            recentDoneByThread.removeAll()
            recentFailedByThread.removeAll()
            t3Primed = false
            watchT3()
            refresh(allowAlert: true, userInitiated: true)
        }
    }

    private let t3Reader = T3SourceReader()
    private let externalReader = ExternalSourcesReader()
    private let themes = ProjectThemeStore()
    private let voice = HandyVoiceAdapter()

    private var prevT3Status: [String: String] = [:]
    private var prevT3Pending: [String: Int] = [:]
    private var t3Primed = false
    private var recentDoneByThread: [String: Date] = [:]
    private var recentFailedByThread: [String: Date] = [:]
    private var seenExternal: [String: ExternalMark] = [:]
    private var panelRetryAfter = Date.distantPast
    private var runningCountdowns: Set<String> = []

    private var watchedPaths: Set<String> = []
    private var watchers: [DispatchSourceFileSystemObject] = []
    private var debounceWork: DispatchWorkItem?
    private var fallbackTimer: Timer?
    private var initialized = false

    // Items already shown as finished, hidden until they change.
    private var currentSignatures: [String: String] = [:]
    private var snoozedSignatures: [String: String] = [:]
    private var idleSignatures: [String: String] = [:]
    private var idleDismissWork: DispatchWorkItem?
    private var testHoldUntil: Date?

    private var pendingUpdate: IslandUpdate?
    private var syncTask: Task<Void, Never>?
    private var lastState: MacIslandAttributes.ContentState?
    private var lastSentAt = Date.distantPast
    private var isShuttingDown = false

    init() {
        let defaults = UserDefaults.standard
        let t3Database = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".t3/userdata/statev2.sqlite").path
        // Opt-in only: Handy draws its own overlay.
        handyEnabled = defaults.object(forKey: Defaults.handy) as? Bool ?? false
        t3Enabled = defaults.object(forKey: Defaults.t3) as? Bool ?? FileManager.default.fileExists(atPath: t3Database)
    }

    private func writeLog(_ line: String) {
        let logURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/MacIsland.log")
        let entry = "[\(ISO8601DateFormatter().string(from: Date()))] \(line)\n"
        if let data = entry.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: logURL.path),
               let fh = try? FileHandle(forWritingTo: logURL) {
                fh.seekToEndOfFile()
                fh.write(data)
                try? fh.close()
            } else {
                try? data.write(to: logURL)
            }
        }
    }

    // MARK: Lifecycle

    func start() {
        externalReader.ensureDirectory()
        writeLog("MacIslandCoordinator.start(); areActivitiesEnabled=\(ActivityAuthorizationInfo().areActivitiesEnabled)")
        voice.onChange = { [weak self] in
            // Voice cards never alert, but a source change picked up here still should.
            self?.refresh(allowAlert: true)
        }
        applyHandySetting()
        refresh(allowAlert: false)
        watchT3()
        watchDirectory(externalReader.sourcesDir.path)
        watchDirectory(externalReader.sourcesDir.deletingLastPathComponent().path)
        fallbackTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh(allowAlert: true)
            }
        }
    }

    func stop() {
        isShuttingDown = true
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        debounceWork?.cancel()
        idleDismissWork?.cancel()
        voice.stop()
        for source in watchers {
            source.cancel()
        }
        watchers.removeAll()
        watchedPaths.removeAll()
    }

    private func applyHandySetting() {
        if handyEnabled {
            voice.start()
        } else {
            voice.stop()
        }
    }

    private func watchT3() {
        guard t3Enabled else { return }
        watchDirectory(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".t3/userdata").path)
    }

    private func watchDirectory(_ path: String) {
        guard !watchedPaths.contains(path) else { return }
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .rename, .attrib, .delete],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.scheduleRefresh()
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        watchedPaths.insert(path)
        watchers.append(source)
        source.resume()
    }

    private func scheduleRefresh() {
        debounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.refresh(allowAlert: true)
            }
        }
        debounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    // MARK: Actions

    func sendTestActivity() {
        let now = Date()
        let items = [
            MacIslandItem(
                id: "test-needs", source: "Claude", status: "needs", projectName: "Website",
                title: "Pick a route for the next launch", subtitle: "Your turn, the agent is waiting",
                deepLinkURL: "", startedAt: now.addingTimeInterval(-540), agentLabel: "Claude"
            ),
            MacIslandItem(
                id: "test-done", source: "Render", status: "done", projectName: "Mobile App",
                title: "Fresh gallery layout is ready for a peek", subtitle: "Fresh out of the oven",
                deepLinkURL: "", startedAt: now.addingTimeInterval(-900), agentLabel: "Gemini"
            ),
            MacIslandItem(
                id: "test-working", source: "Deploy", status: "working", projectName: "Mac Island",
                title: "Polishing the Dynamic Island until it sparkles", subtitle: "Stirring the pot",
                deepLinkURL: "", startedAt: now.addingTimeInterval(-83), agentLabel: "Codex", progress: 0.62
            ),
        ].map { themes.apply(to: $0) }

        let sample = MacIslandAttributes.ContentState(
            status: "needs",
            workingCount: 1,
            needsCount: 1,
            doneCount: 1,
            items: items
        )
        // Hold the sample on screen, then let the real items take over again.
        testHoldUntil = now.addingTimeInterval(20)
        panelRetryAfter = .distantPast
        submit(IslandUpdate(state: sample, alertTitle: "Mac Island", alertBody: "Multi-source Dynamic Island ready"))
        DispatchQueue.main.asyncAfter(deadline: .now() + 20.5) { [weak self] in
            Task { @MainActor in
                self?.refresh(allowAlert: false)
            }
        }
    }

    func clearAll() {
        testHoldUntil = nil
        recentDoneByThread.removeAll()
        recentFailedByThread.removeAll()
        externalReader.removeAll()
        voice.dismiss()
        // Anything still running (for example a T3 thread) stays; otherwise this ends the activity.
        refresh(allowAlert: false, userInitiated: true)
    }

    func dismiss(itemID: String) {
        if itemID == HandyVoiceAdapter.itemID {
            voice.dismiss()
        } else if itemID.hasPrefix("ext:") {
            externalReader.remove(recordID: String(itemID.dropFirst(4)))
        }
        refresh(allowAlert: false, userInitiated: true)
    }

    func endAllActivitiesNow() async {
        isShuttingDown = true
        pendingUpdate = nil
        await syncTask?.value
        await endActivities(immediately: true)
    }

    // MARK: Refresh

    func refresh(allowAlert: Bool, userInitiated: Bool = false) {
        guard !isShuttingDown else { return }
        let now = Date()
        if let hold = testHoldUntil {
            // Voice and real alerts interrupt the sample.
            if now < hold && voice.item == nil { return }
            testHoldUntil = nil
        }

        let threads = t3Enabled ? t3Reader.fetchActiveThreads() : []
        let external = externalReader.fetchActiveRecords(now: now.timeIntervalSince1970)

        var alertTitle: String?
        var alertBody: String?

        if initialized && allowAlert {
            for t in threads where t3Primed {
                let prevStatus = prevT3Status[t.threadId]
                let prevPending = prevT3Pending[t.threadId] ?? 0
                if t.pendingRequests > prevPending && alertTitle == nil {
                    alertTitle = "\(t.projectName) needs you"
                    alertBody = t.title
                }
                if prevStatus == "running" && t.runStatus == "completed" {
                    recentDoneByThread[t.threadId] = now
                    if alertTitle == nil {
                        alertTitle = "\(t.projectName) finished"
                        alertBody = t.title
                    }
                }
                if prevStatus == "running" && t.runStatus == "failed" {
                    recentFailedByThread[t.threadId] = now
                    if alertTitle == nil {
                        alertTitle = "\(t.projectName) failed"
                        alertBody = t.title
                    }
                }
                if t.runStatus == "running" {
                    recentDoneByThread.removeValue(forKey: t.threadId)
                    recentFailedByThread.removeValue(forKey: t.threadId)
                }
            }

            for ext in external {
                let previous = seenExternal[ext.id]
                guard ext.updatedAt > previous?.updatedAt ?? 0 else { continue }
                // A hook repeating the same card must not reopen the Island.
                let changed = previous?.content != "\(ext.status)|\(ext.title)"
                if ext.alert == true || (changed && ["needs", "failed", "done"].contains(ext.status)) {
                    if alertTitle == nil {
                        alertTitle = "\(ext.project) · \(ext.source)"
                        alertBody = ext.title
                    }
                }
            }
        }

        recentDoneByThread = recentDoneByThread.filter { now.timeIntervalSince($0.value) < 120 }
        recentFailedByThread = recentFailedByThread.filter { now.timeIntervalSince($0.value) < 180 }

        for t in threads {
            prevT3Status[t.threadId] = t.runStatus
            prevT3Pending[t.threadId] = t.pendingRequests
        }
        // Removed cards are forgotten, so the same card posted again later counts as new.
        seenExternal = Dictionary(
            external.map { ($0.id, ExternalMark(updatedAt: $0.updatedAt, content: "\($0.status)|\($0.title)")) },
            uniquingKeysWith: { newest, _ in newest }
        )
        initialized = true
        t3Primed = t3Enabled

        // Gather all items across voice, T3 and pluggable external sources
        var allItems: [MacIslandItem] = []
        var signatures: [String: String] = [:]
        var seen = Set<String>()

        // 1. Voice
        if let item = voice.item {
            allItems.append(item)
        }

        // 2. T3 items
        for t in threads {
            let status: String?
            let subtitle: String
            if t.pendingRequests > 0 {
                status = "needs"; subtitle = "Your turn, the agent is waiting"
            } else if recentFailedByThread[t.threadId] != nil {
                status = "failed"; subtitle = "Run failed, take a look"
            } else if recentDoneByThread[t.threadId] != nil {
                status = "done"; subtitle = "Fresh out of the oven"
            } else if t.runStatus == "running" {
                status = "working"; subtitle = "Stirring the pot"
            } else {
                status = nil; subtitle = ""
            }
            guard let status, seen.insert("t3:" + t.threadId).inserted else { continue }
            signatures["t3:" + t.threadId] = "\(status)|\(t.updatedAt)"
            allItems.append(
                MacIslandItem(
                    id: "t3:" + t.threadId,
                    source: "T3",
                    status: status,
                    projectName: clipped(t.projectName, 32),
                    title: clipped(t.title, 80),
                    subtitle: subtitle,
                    deepLinkURL: t3Reader.deepLink(for: t.threadId),
                    startedAt: t.startedAt,
                    agentLabel: clipped(t.agentLabel, 16)
                )
            )
        }

        // 3. Pluggable external source items (~/.mac-island/sources/*.json)
        var countdowns: Set<String> = []
        for ext in external {
            let key = "ext:" + ext.id
            guard seen.insert(key).inserted else { continue }

            var status = ["needs", "failed", "done", "working", "focus"].contains(ext.status) ? ext.status : "working"
            var subtitle = ext.subtitle ?? ""
            let countdownEnd = ext.countdownEnd.map { Date(timeIntervalSince1970: $0) }
            if status == "focus", let countdownEnd {
                if countdownEnd > now {
                    countdowns.insert(key)
                } else {
                    status = "done"
                    subtitle = "Time is up, take a break"
                    if allowAlert && runningCountdowns.contains(key) && alertTitle == nil {
                        alertTitle = "Focus complete"
                        alertBody = ext.title
                    }
                }
            }

            signatures[key] = "\(status)|\(ext.updatedAt)"
            allItems.append(
                MacIslandItem(
                    id: key,
                    source: clipped(ext.source, 16),
                    status: status,
                    projectName: clipped(ext.project, 32),
                    title: clipped(ext.title, 80),
                    subtitle: clipped(subtitle, 60),
                    deepLinkURL: ext.url ?? "",
                    startedAt: Date(timeIntervalSince1970: ext.startedAt ?? ext.updatedAt),
                    agentLabel: clipped(ext.source, 16),
                    iconName: ext.icon ?? "",
                    colorKey: ext.color ?? "",
                    progress: ext.fraction,
                    countdownEnd: countdownEnd,
                    dismissible: true
                )
            )
        }
        runningCountdowns = countdowns
        currentSignatures = signatures
        allItems.removeAll { item in
            guard let signature = signatures[item.id] else { return false }
            return snoozedSignatures[item.id] == signature
        }

        // Priority order, keeping the original order within each rank.
        func rank(_ status: String) -> Int {
            switch status {
            case "listening": return 0
            case "transcribing": return 1
            case "needs": return 2
            case "failed": return 3
            case "done": return 4
            case "focus": return 5
            default: return 6
            }
        }
        allItems = allItems.enumerated()
            .sorted { (rank($0.element.status), $0.offset) < (rank($1.element.status), $1.offset) }
            .map { themes.apply(to: $0.element) }

        guard let top = allItems.first else {
            statusLine = "Idle"
            cancelIdleEnd()
            submit(IslandUpdate(state: nil, endImmediately: userInitiated))
            return
        }

        let workingCount = allItems.filter { $0.status == "working" }.count
        let needsCount = allItems.filter { $0.status == "needs" }.count
        let doneCount = allItems.filter { $0.status == "done" }.count
        let failedCount = allItems.filter { $0.status == "failed" }.count

        let visibleItems = Array(allItems.prefix(5))
        let extraCount = max(0, allItems.count - visibleItems.count)
        let primaryURL = allItems.first(where: { !$0.deepLinkURL.isEmpty })?.deepLinkURL ?? ""

        let state = MacIslandAttributes.ContentState(
            status: top.status,
            workingCount: workingCount,
            needsCount: needsCount,
            doneCount: doneCount,
            failedCount: failedCount,
            extraCount: extraCount,
            primaryURL: primaryURL,
            items: visibleItems
        )

        statusLine = "\(allItems.count) active · \(top.projectName)"
        if allItems.allSatisfy({ $0.status == "done" || $0.status == "failed" }) {
            // The voice card times itself out, so it must not restart this countdown.
            scheduleIdleEnd(for: signatures.filter { entry in allItems.contains { $0.id == entry.key } })
        } else {
            cancelIdleEnd()
        }

        submit(IslandUpdate(state: fitted(state), alertTitle: alertTitle, alertBody: alertBody))
    }

    // Short strings keep five items within ActivityKit's 4 KB payload limit.
    private func clipped(_ text: String, _ limit: Int) -> String {
        text.count > limit ? String(text.prefix(limit - 1)) + "…" : text
    }

    /// Long URLs or multi-byte text can still exceed the limit, so trim until the payload fits.
    private func fitted(_ state: MacIslandAttributes.ContentState) -> MacIslandAttributes.ContentState {
        var result = state
        func tooBig() -> Bool { (try? JSONEncoder().encode(result).count) ?? 0 > 3500 }
        while tooBig() && result.items.count > 1 {
            result.items.removeLast()
            result.extraCount += 1
        }
        if tooBig() {
            result.primaryURL = ""
            for index in result.items.indices {
                result.items[index].deepLinkURL = ""
            }
        }
        return result
    }

    private func scheduleIdleEnd(for signatures: [String: String]) {
        guard !signatures.isEmpty, idleDismissWork == nil || signatures != idleSignatures else { return }
        cancelIdleEnd()
        idleSignatures = signatures
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.idleDismissWork = nil
                for (id, signature) in self.idleSignatures where self.currentSignatures[id] == signature {
                    self.snoozedSignatures[id] = signature
                }
                self.refresh(allowAlert: false)
            }
        }
        idleDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 90, execute: work)
    }

    private func cancelIdleEnd() {
        idleDismissWork?.cancel()
        idleDismissWork = nil
    }

    // MARK: ActivityKit

    /// All activity changes run one at a time, so an end can never overtake a slow request.
    private func submit(_ update: IslandUpdate) {
        guard !isShuttingDown else { return }
        var next = update
        if next.state != nil && next.alertTitle == nil {
            next.alertTitle = pendingUpdate?.alertTitle
            next.alertBody = pendingUpdate?.alertBody
        }
        if next.state == nil, let pending = pendingUpdate, pending.state == nil, pending.endImmediately {
            next.endImmediately = true
        }
        pendingUpdate = next
        guard syncTask == nil else { return }
        syncTask = Task { @MainActor in
            while let update = pendingUpdate {
                pendingUpdate = nil
                await apply(update)
            }
            syncTask = nil
        }
    }

    /// Ended activities stay listed for a while, so only these can still be updated.
    private func liveActivityIDs() -> [String] {
        Activity<MacIslandAttributes>.activities
            .filter { $0.activityState != .ended && $0.activityState != .dismissed }
            .map(\.id)
    }

    /// `immediately` also removes cards still lingering from an earlier natural close.
    private func endActivities(immediately: Bool) async {
        let live = Set(liveActivityIDs())
        for activity in Activity<MacIslandAttributes>.activities {
            if immediately {
                await activity.end(nil, dismissalPolicy: .immediate)
            } else if live.contains(activity.id) {
                // Read the id first: Activity is not Sendable, so leave it alone after the await.
                let id = activity.id
                await activity.end(nil, dismissalPolicy: .default)
                writeLog("Ended activity \(id) with the system close animation")
            }
        }
        lastState = nil
        isActivityActive = false
    }

    private func updateActivity(
        id: String,
        _ content: ActivityContent<MacIslandAttributes.ContentState>,
        alert: AlertConfiguration?
    ) async {
        for activity in Activity<MacIslandAttributes>.activities where activity.id == id {
            await activity.update(content, alertConfiguration: alert)
        }
    }

    private func apply(_ update: IslandUpdate) async {
        guard let state = update.state else {
            await endActivities(immediately: update.endImmediately)
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            lastError = "Live Activities are disabled in System Settings for Mac Island."
            return
        }

        let live = liveActivityIDs()
        var comparable = state
        comparable.updatedAt = .distantPast
        if update.alertTitle == nil && comparable == lastState {
            // Removed by the user or macOS: do not pop it back up with nothing new to say.
            if live.isEmpty { return }
            // Skip identical refreshes, but renew well before the content goes stale.
            if Date().timeIntervalSince(lastSentAt) < 1800 { return }
        }

        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(3600))
        let alert: AlertConfiguration? = if let title = update.alertTitle, let body = update.alertBody {
            AlertConfiguration(
                title: LocalizedStringResource(stringLiteral: title),
                body: LocalizedStringResource(stringLiteral: body),
                // The alert is only for the visual expansion. build.sh generates this silent file.
                sound: .named("Silence.wav")
            )
        } else {
            nil
        }

        // Clear out duplicates and cards left over from an earlier close.
        for activity in Activity<MacIslandAttributes>.activities where activity.id != live.first {
            await activity.end(nil, dismissalPolicy: .immediate)
        }

        if let id = live.first {
            await updateActivity(id: id, content, alert: alert)
            writeLog("Updated activity \(id) -> status=\(state.status) items=\(state.items.count) alert=\(alert != nil)")
        } else {
            guard let id = await requestActivity(content, status: state.status) else {
                isActivityActive = false
                return
            }
            // A request cannot carry an alert, so expand it once the pill has settled.
            if let alert {
                try? await Task.sleep(for: .milliseconds(600))
                if !isShuttingDown {
                    await updateActivity(id: id, content, alert: alert)
                }
            }
        }
        lastState = comparable
        lastSentAt = Date()
        isActivityActive = true
        lastError = nil
    }

    /// Tries quietly first. If macOS insists on a visible app, activates as an accessory with an
    /// invisible panel and then hands focus back. The activation policy never changes, so there is
    /// no Dock icon. Returns the new activity's id, or nil after logging why it failed.
    private func requestActivity(
        _ content: ActivityContent<MacIslandAttributes.ContentState>,
        status: String
    ) async -> String? {
        let attributes = MacIslandAttributes(hostName: Host.current().localizedName ?? "Mac")
        do {
            let created = try Activity.request(attributes: attributes, content: content, pushType: nil)
            writeLog("Created activity \(created.id) in background -> status=\(status)")
            return created.id
        } catch ActivityAuthorizationError.visibility {
            // Back off after a failed fallback, so retries cannot keep taking focus.
            guard Date() >= panelRetryAfter else { return nil }
            writeLog("Background Activity.request rejected (visibility); trying invisible accessory panel")
        } catch {
            lastError = error.localizedDescription
            writeLog("Activity.request FAILED in background: \(error)")
            return nil
        }

        let previous = NSWorkspace.shared.frontmostApplication
        let panel = makeInvisiblePanel()
        NSApp.activate(ignoringOtherApps: true)
        panel.orderFront(nil)
        defer {
            panel.orderOut(nil)
            restoreFocus(to: previous)
        }
        try? await Task.sleep(for: .milliseconds(80))
        guard !isShuttingDown else { return nil }

        do {
            let created = try Activity.request(attributes: attributes, content: content, pushType: nil)
            writeLog("Created activity \(created.id) via invisible accessory panel -> status=\(status)")
            return created.id
        } catch {
            panelRetryAfter = Date().addingTimeInterval(60)
            lastError = error.localizedDescription
            writeLog("Activity.request FAILED via invisible accessory panel (appActive=\(NSApp.isActive), "
                + "a .regular app may be required): \(error)")
            return nil
        }
    }

    private func makeInvisiblePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: -10000, y: -10000, width: 1, height: 1),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.alphaValue = 0.0
        panel.isOpaque = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        return panel
    }

    private func restoreFocus(to app: NSRunningApplication?) {
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        NSApp.yieldActivation(to: app)
        _ = app.activate(from: .current, options: [])
    }
}

@available(macOS 27.3, *)
@MainActor
final class MacIslandAppDelegate: NSObject, NSApplicationDelegate {
    let coordinator = MacIslandCoordinator()
    private var sigtermSource: DispatchSourceSignal?
    private var isTerminating = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // LSUIElement already keeps us out of the Dock; this also covers unbundled launches.
        NSApp.setActivationPolicy(.accessory)

        // Handle graceful SIGTERM (e.g. during rebuilds/updates) by ending Live Activities
        // before exiting so macOS never leaves an orphaned spinning pill.
        signal(SIGTERM, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        src.setEventHandler {
            NSApp.terminate(nil)
        }
        src.resume()
        sigtermSource = src

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            self.coordinator.start()
            if CommandLine.arguments.contains("--test") {
                self.coordinator.sendTestActivity()
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isTerminating else {
            return .terminateNow
        }
        isTerminating = true
        coordinator.stop()
        Task { @MainActor in
            await coordinator.endAllActivitiesNow()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard url.scheme == "macisland",
                  let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                continue
            }
            func query(_ name: String) -> String? {
                comps.queryItems?.first(where: { $0.name == name })?.value
            }
            switch comps.host {
            case "open":
                if let raw = query("target"), let target = URL(string: raw), isSafeToOpen(target) {
                    NSWorkspace.shared.open(target)
                }
            case "dismiss":
                if let id = query("id") {
                    coordinator.dismiss(itemID: id)
                    handBackFocus()
                }
            case "clear":
                coordinator.clearAll()
                handBackFocus()
            default:
                break
            }
        }
    }

    /// Any app or web page can send a macisland:// link, so never let one launch a local program.
    private func isSafeToOpen(_ url: URL) -> Bool {
        guard url.isFileURL else { return url.scheme != nil && url.scheme != "macisland" }
        let blocked = ["app", "command", "tool", "terminal", "workflow", "scpt", "sh", "pkg", "fileloc", "inetloc"]
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !blocked.contains(url.pathExtension.lowercased()) else { return false }
        return isDirectory.boolValue || !FileManager.default.isExecutableFile(atPath: url.path)
    }

    private func handBackFocus() {
        if NSApp.isActive {
            NSApp.hide(nil)
        }
    }
}

@available(macOS 27.3, *)
private struct MacIslandMenuContent: View {
    @ObservedObject var coordinator: MacIslandCoordinator

    var body: some View {
        Text(coordinator.statusLine)
            .font(.caption)
        if let err = coordinator.lastError {
            Divider()
            Text("Error: \(err)")
                .font(.caption2)
        }
        Divider()
        Toggle("Handy Voice Island", isOn: $coordinator.handyEnabled)
        Toggle("T3 Code Watcher", isOn: $coordinator.t3Enabled)
        Divider()
        Button("Send Test to Dynamic Island") {
            coordinator.sendTestActivity()
        }
        Button("Clear Dynamic Island") {
            coordinator.clearAll()
        }
        if coordinator.t3Enabled {
            Button("Open T3 Code") {
                if let url = URL(string: "t3code://app/welcome") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        Divider()
        Button("Quit Mac Island") {
            NSApplication.shared.terminate(nil)
        }
    }
}

@available(macOS 27.3, *)
private struct MacIslandMenuLabel: View {
    @ObservedObject var coordinator: MacIslandCoordinator

    var body: some View {
        Image(systemName: coordinator.isActivityActive ? "sparkles" : "sparkle")
    }
}

@available(macOS 27.3, *)
@main
struct MacIslandApp: App {
    @NSApplicationDelegateAdaptor(MacIslandAppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MacIslandMenuContent(coordinator: appDelegate.coordinator)
        } label: {
            MacIslandMenuLabel(coordinator: appDelegate.coordinator)
        }
    }
}
