import AppKit
import CoreAudio
import Foundation
import SQLite3

private let handyBundleID = "com.pais.handy"

/// Carries CoreAudio callbacks (delivered on a CoreAudio thread) back to the main actor.
private final class CoreAudioRelay: Sendable {
    let handler: @MainActor @Sendable () -> Void

    init(handler: @escaping @MainActor @Sendable () -> Void) {
        self.handler = handler
    }
}

/// A C function pointer is used rather than the block API because Swift creates a new block on
/// every bridge, so `AudioObjectRemovePropertyListenerBlock` cannot reliably find the original.
private func handyAudioListener(
    _ objectID: AudioObjectID,
    _ count: UInt32,
    _ addresses: UnsafePointer<AudioObjectPropertyAddress>,
    _ clientData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let clientData else { return noErr }
    let relay = Unmanaged<CoreAudioRelay>.fromOpaque(clientData).takeUnretainedValue()
    Task { @MainActor in relay.handler() }
    return noErr
}

/// Follows Handy's microphone use (CoreAudio process objects, no permission needed) and reads the
/// finished transcript from Handy's history database, strictly read-only.
@MainActor
final class HandyVoiceAdapter {
    private enum Phase: Equatable {
        case idle
        case listening(startedAt: Date)
        case transcribing(startedAt: Date)
        case transcribed(text: String, at: Date)
    }

    static let itemID = "voice:handy"

    static var supportDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/\(handyBundleID)", isDirectory: true)
    }

    static var isAvailable: Bool {
        FileManager.default.fileExists(atPath: "/Applications/Handy.app")
            || FileManager.default.fileExists(atPath: supportDirectory.path)
    }

    var onChange: (@MainActor @Sendable () -> Void)?

    private var phase: Phase = .idle {
        didSet {
            if phase != oldValue { onChange?() }
        }
    }

    private var relay: CoreAudioRelay?
    private var isStarted = false
    private var processListeners: Set<AudioObjectID> = []
    private var wasRunningInput = false
    private var lastSeenRowID: Int64?
    private var fileWatchers: [DispatchSourceFileSystemObject] = []
    private var timeoutWork: DispatchWorkItem?
    private var micReleaseWork: DispatchWorkItem?

    private var databasePath: String {
        Self.supportDirectory.appendingPathComponent("history.db").path
    }

    // MARK: Lifecycle

    func start() {
        guard !isStarted else { return }
        isStarted = true
        // The relay lives as long as the adapter, so a late callback can never touch freed memory.
        if relay == nil {
            relay = CoreAudioRelay { [weak self] in self?.sync() }
        }
        addListener(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
        // Take a baseline without treating an already open microphone as a new dictation.
        wasRunningInput = updateProcessListeners()
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false
        removeListener(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
        for id in processListeners {
            removeProcessListeners(id)
        }
        processListeners.removeAll()
        wasRunningInput = false
        reset()
    }

    func dismiss() {
        reset()
    }

    // MARK: Island item

    var item: MacIslandItem? {
        switch phase {
        case .idle:
            return nil
        case .listening(let startedAt):
            return MacIslandItem(
                id: Self.itemID, source: "Handy", status: "listening", projectName: "Voice",
                title: "Listening to you…", subtitle: "Speak naturally · Handy", deepLinkURL: "",
                startedAt: startedAt, iconName: "waveform", colorKey: "coral"
            )
        case .transcribing(let startedAt):
            return MacIslandItem(
                id: Self.itemID, source: "Handy", status: "transcribing", projectName: "Voice",
                title: "Transcribing speech…", subtitle: "Turning voice into text", deepLinkURL: "",
                startedAt: startedAt, iconName: "sparkles", colorKey: "lavender"
            )
        case .transcribed(let text, let at):
            return MacIslandItem(
                id: Self.itemID, source: "Handy", status: "done", projectName: "Handy",
                title: "“\(text)”", subtitle: "Ready & pasted", deepLinkURL: "",
                startedAt: at, iconName: "text.bubble.fill", colorKey: "mint", dismissible: true
            )
        }
    }

    // MARK: State machine

    private func sync() {
        guard isStarted else { return }
        let running = updateProcessListeners()
        guard running != wasRunningInput else { return }
        wasRunningInput = running

        micReleaseWork?.cancel()
        micReleaseWork = nil
        if running {
            // The mic coming back within the debounce is the same dictation.
            if case .listening = phase { return }
            beginListening()
        } else if case .listening = phase {
            scheduleMicRelease()
        }
    }

    /// CoreAudio streams can flicker, so only treat the mic as released once it stays off.
    private func scheduleMicRelease() {
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, case .listening = self.phase, !self.wasRunningInput else { return }
                self.beginTranscribing()
            }
        }
        micReleaseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func beginListening() {
        timeoutWork?.cancel()
        lastSeenRowID = latestRowID()
        phase = .listening(startedAt: Date())
        // Watched while listening too: Handy can hold the mic open after the text is saved.
        watchHistory()
    }

    private func beginTranscribing() {
        phase = .transcribing(startedAt: Date())
        watchHistory()
        // Escape cancels a dictation without writing a row.
        schedule(after: 12) { adapter in
            adapter.checkHistory()
            if case .transcribing = adapter.phase { adapter.reset() }
        }
        checkHistory()
    }

    private func checkHistory() {
        switch phase {
        case .listening, .transcribing:
            break
        case .idle, .transcribed:
            return
        }
        guard let after = lastSeenRowID, let row = newTranscript(after: after) else { return }
        lastSeenRowID = row.id
        stopWatchingHistory()
        phase = .transcribed(text: Self.snippet(row.text), at: Date())
        schedule(after: 5) { $0.reset() }
    }

    private func schedule(
        after seconds: TimeInterval,
        _ action: @escaping @MainActor @Sendable (HandyVoiceAdapter) -> Void
    ) {
        timeoutWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                action(self)
            }
        }
        timeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func reset() {
        timeoutWork?.cancel()
        timeoutWork = nil
        micReleaseWork?.cancel()
        micReleaseWork = nil
        stopWatchingHistory()
        phase = .idle
    }

    private static func snippet(_ raw: String) -> String {
        let flat = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard flat.count > 90 else { return flat }
        return String(flat.prefix(89)).trimmingCharacters(in: .whitespaces) + "…"
    }

    // MARK: History watching

    private func watchHistory() {
        stopWatchingHistory()
        let paths = [Self.supportDirectory.path, databasePath, databasePath + "-wal"]
        for path in paths {
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .extend, .rename, .delete],
                queue: .main
            )
            let isDirectory = path == Self.supportDirectory.path
            source.setEventHandler { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    // The WAL file can appear after watching began, so re-arm on directory changes.
                    if isDirectory && self.fileWatchers.count < 3 { self.watchHistory() }
                    self.checkHistory()
                }
            }
            source.setCancelHandler { close(fd) }
            fileWatchers.append(source)
            source.resume()
        }
    }

    private func stopWatchingHistory() {
        for source in fileWatchers {
            source.cancel()
        }
        fileWatchers.removeAll()
    }

    // MARK: SQLite (read-only)

    private func withDatabase<T>(_ body: (OpaquePointer) -> T?) -> T? {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(databasePath, &db, flags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 200)
        return body(db)
    }

    /// nil means the database could not be read, in which case no transcript is shown at all,
    /// so an old one is never mistaken for new.
    private func latestRowID() -> Int64? {
        withDatabase { db in
            var stmt: OpaquePointer?
            let sql = "SELECT COALESCE(MAX(id), 0) FROM transcription_history"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            return sqlite3_column_int64(stmt, 0)
        }
    }

    private func newTranscript(after rowID: Int64) -> (id: Int64, text: String)? {
        withDatabase { db in
            var stmt: OpaquePointer?
            let sql = """
            SELECT id, COALESCE(NULLIF(post_processed_text, ''), transcription_text, '')
            FROM transcription_history
            WHERE id > ? AND COALESCE(NULLIF(post_processed_text, ''), transcription_text, '') <> ''
            ORDER BY id DESC
            LIMIT 1
            """
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, rowID)
            guard sqlite3_step(stmt) == SQLITE_ROW, let text = sqlite3_column_text(stmt, 1) else { return nil }
            return (sqlite3_column_int64(stmt, 0), String(cString: text))
        }
    }

    // MARK: CoreAudio

    private nonisolated static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private func addListener(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) {
        guard let relay else { return }
        var address = Self.address(selector)
        AudioObjectAddPropertyListener(id, &address, handyAudioListener, Unmanaged.passUnretained(relay).toOpaque())
    }

    private func removeListener(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) {
        guard let relay else { return }
        var address = Self.address(selector)
        AudioObjectRemovePropertyListener(id, &address, handyAudioListener, Unmanaged.passUnretained(relay).toOpaque())
    }

    private func removeProcessListeners(_ id: AudioObjectID) {
        removeListener(id, kAudioProcessPropertyIsRunningInput)
        removeListener(id, kAudioProcessPropertyIsRunning)
    }

    /// Keeps listeners on Handy's process objects and returns whether any of them is capturing.
    private func updateProcessListeners() -> Bool {
        let current = Set(Self.processObjects().filter(Self.isHandy))
        for id in processListeners.subtracting(current) {
            removeProcessListeners(id)
        }
        for id in current.subtracting(processListeners) {
            addListener(id, kAudioProcessPropertyIsRunningInput)
            addListener(id, kAudioProcessPropertyIsRunning)
        }
        processListeners = current
        return current.contains { Self.uint32($0, kAudioProcessPropertyIsRunningInput) != 0 }
    }

    private nonisolated static func processObjects() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.stride)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.stride))
    }

    private nonisolated static func isHandy(_ id: AudioObjectID) -> Bool {
        var address = address(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0)
        }
        if status == noErr, let bundleID = value?.takeRetainedValue() as String?, !bundleID.isEmpty {
            return bundleID == handyBundleID
        }
        let pid = pid_t(bitPattern: uint32(id, kAudioProcessPropertyPID))
        guard pid > 0 else { return false }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == handyBundleID
    }

    private nonisolated static func uint32(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
        var address = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return 0 }
        return value
    }
}
