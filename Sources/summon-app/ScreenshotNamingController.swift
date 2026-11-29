import AppKit
import SummonAI
import SummonCore
import SummonUI

/// Names and tags each new screenshot on this Mac (decided 2026-11-29: automatic, on by
/// default; Settings › General turns it off). This main-thread part watches the folder macOS
/// saves screenshots to and shows the notice with Undo; `ScreenshotNamingWorker` does every
/// file and settings read off the main thread (Codex review of badc748).
@MainActor
final class ScreenshotNamingController {
    private let core: SummonCore
    private let worker: ScreenshotNamingWorker
    private let notice = NotchNotice()
    private let events = DispatchQueue(label: "tech.nakli.Summon.screenshot-events", qos: .utility)
    private var folder: URL
    private var source: DispatchSourceFileSystemObject?
    private var folderCheck: Timer?
    private var settingObserver: NSObjectProtocol?
    private var introShown: Bool?

    init(core: SummonCore, service: SummonAIService) {
        self.core = core
        worker = ScreenshotNamingWorker(core: core, service: service)
        folder = Self.screenshotFolder()
    }

    func start() {
        let worker = worker
        let announcer: @MainActor (ScreenshotNaming.Rename, String?) -> Void = { [weak self] rename, title in
            self?.announce(rename, title: title)
        }
        Task { await worker.setAnnouncer(announcer) }
        _ = attach(folder)
        // The screenshot folder can change in Screenshot › Options, and a failed attach is
        // retried: check every 30 s.
        folderCheck = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followFolderChange() }
        }
        settingObserver = NotificationCenter.default.addObserver(
            forName: ScreenshotNaming.settingChanged, object: nil, queue: .main
        ) { note in
            let enabled = note.userInfo?["enabled"] as? Bool ?? false
            Task { await worker.setEnabled(enabled) }
        }
    }

    /// Where macOS saves screenshots: `location-screenshot` (macOS 27), else `location`, else the Desktop.
    static func screenshotFolder() -> URL {
        let defaults = UserDefaults(suiteName: "com.apple.screencapture")
        for key in ["location-screenshot", "location"] {
            if let raw = defaults?.string(forKey: key), !raw.isEmpty {
                var isDirectory: ObjCBool = false
                let path = (raw as NSString).expandingTildeInPath
                if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
                    return URL(fileURLWithPath: path, isDirectory: true)
                }
            }
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }

    private func followFolderChange() {
        let current = Self.screenshotFolder()
        if source == nil || current.standardizedFileURL != folder.standardizedFileURL { _ = attach(current) }
    }

    /// Opens the new watcher before closing the old one, keeps the folder only once it is
    /// watched, then scans at once so a capture made during the switch is not missed.
    private func attach(_ url: URL) -> Bool {
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else {
            UsageLog.record("screenshot.watch.failed", ["errno": String(errno)])
            return false
        }
        let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: events)
        let worker = worker
        var pending: DispatchWorkItem?
        watcher.setEventHandler { [events] in
            // A save writes several times in a row; scan once they settle.
            pending?.cancel()
            let scan = DispatchWorkItem { Task { await worker.scan(folder: url) } }
            pending = scan
            events.asyncAfter(deadline: .now() + 0.5, execute: scan)
        }
        watcher.setCancelHandler { close(descriptor) }
        watcher.resume()
        source?.cancel()
        source = watcher
        folder = url
        Task { await worker.scan(folder: url) }
        return true
    }

    private func announce(_ rename: ScreenshotNaming.Rename, title: String?) {
        let firstTime = !(introShown ?? (((try? core.settings.get(ScreenshotNaming.introShownKey)) ?? nil)?.boolValue == true))
        if firstTime {
            _ = try? core.dispatch(action: .settingsSet(key: ScreenshotNaming.introShownKey, value: .bool(true)), actor: .user)
        }
        introShown = true
        let what = title.map { "Named screenshot: \($0)" } ?? "Tagged screenshot: \(rename.tags.joined(separator: ", "))"
        let message = firstTime ? what + ". Summon names screenshots on this Mac; Settings › General turns it off." : what
        let worker = worker
        notice.show(message: message, actionTitle: "Undo", action: { Task { await worker.undo(rename) } },
                    duration: firstTime ? 10 : 5)
    }
}

/// The file side of screenshot naming, off the main thread. A screenshot is followed by its
/// file identity (device and inode), not its path, and every change to it checks that identity
/// inside a coordinated file access, so another file that takes the path is never touched.
/// New captures wait in one queue that a single drain works through; turning naming off
/// empties the queue and stops the item in progress at its next step (Codex reviews of badc748
/// and fe39a1d).
actor ScreenshotNamingWorker {
    private struct Item {
        let url: URL
        let identity: ScreenshotNaming.FileIdentity
        let created: Date
    }

    private let core: SummonCore
    private let service: SummonAIService
    private var enabled: Bool
    private var baseline = Date()
    private var generation = 0
    private var queued: [Item] = []
    private var seen = Set<ScreenshotNaming.FileIdentity>()
    private var attempts: [ScreenshotNaming.FileIdentity: Int] = [:]
    private var draining = false
    private var announcer: (@MainActor (ScreenshotNaming.Rename, String?) -> Void)?
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff"]
    private static let maxAttempts = 3

    init(core: SummonCore, service: SummonAIService) {
        self.core = core
        self.service = service
        enabled = ScreenshotNaming.isEnabled { try core.settings.get(ScreenshotNaming.settingsKey) }
    }

    func setAnnouncer(_ announcer: @escaping @MainActor (ScreenshotNaming.Rename, String?) -> Void) {
        self.announcer = announcer
    }

    /// Turning naming off empties the queue and stops the item in progress; turning it on starts
    /// from now, so screenshots taken while it was off are left alone.
    func setEnabled(_ on: Bool) {
        guard on != enabled else { return } // same value: leave work in progress alone
        if on { baseline = Date() }
        enabled = on
        generation += 1
        if !on {
            for item in queued { seen.remove(item.identity) }
            queued.removeAll()
        }
    }

    /// Still on, by this session's switch and by the stored setting (a CLI change counts too).
    private func stillWanted(_ started: Int) -> Bool {
        enabled && generation == started
            && ScreenshotNaming.isEnabled { try core.settings.get(ScreenshotNaming.settingsKey) }
    }

    /// Queues the folder's new screen captures, oldest first, each once, and starts the drain.
    func scan(folder: URL) {
        guard enabled else { return }
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles]
        )) ?? []
        let fresh = files.compactMap { url -> Item? in
            guard Self.imageExtensions.contains(url.pathExtension.lowercased()),
                  let created = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate,
                  created >= baseline, Self.isScreenCapture(url),
                  let identity = ScreenshotNaming.FileIdentity.of(url), !seen.contains(identity) else { return nil }
            return Item(url: url, identity: identity, created: created)
        }
        for item in fresh.sorted(by: { $0.created < $1.created }) {
            seen.insert(item.identity)
            queued.append(item)
        }
        guard !draining, !queued.isEmpty else { return }
        draining = true
        Task { await drain() }
    }

    private func drain() async {
        while !queued.isEmpty {
            let item = queued.removeFirst()
            guard await !process(item, started: generation) else { continue }
            // Not settled or not readable yet: try again in a few seconds, up to three times,
            // without waiting for another folder event (Codex review of e5de85f).
            let count = (attempts[item.identity] ?? 0) + 1
            attempts[item.identity] = count
            if count < Self.maxAttempts {
                let scheduled = generation
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(5))
                    await self?.requeue(item, scheduledIn: scheduled)
                }
            }
        }
        draining = false
    }

    /// Brings a retry back only within the same on-period: a switch off and on again in between
    /// starts a new baseline that this older capture is not part of (Codex review of beee335).
    private func requeue(_ item: Item, scheduledIn scheduled: Int) {
        guard enabled, generation == scheduled, item.created >= baseline else { return }
        queued.append(item)
        guard !draining else { return }
        draining = true
        Task { await drain() }
    }

    /// macOS marks its own captures with this extended attribute.
    static func isScreenCapture(_ url: URL) -> Bool {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return getxattr(path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) >= 0
        }
    }

    /// Returns true when the item reached an end (named, tagged, left alone or skipped), false
    /// when it may be retried.
    private func process(_ item: Item, started: Int) async -> Bool {
        let url = item.url, identity = item.identity
        let span = UsageLog.span("screenshot.process")
        guard stillWanted(started) else { span.end(["outcome": "off"]); return true }
        guard let settled = await Self.settledSignature(url, identity: identity) else {
            span.end(["outcome": "unsettled"]); return false
        }
        var facts: ScreenshotNaming.Facts?
        for attempt in 0..<3 where facts == nil && stillWanted(started) {
            if attempt > 0 { try? await Task.sleep(for: .seconds(2)) }
            facts = try? await Task.detached(priority: .utility) { try ScreenshotReader.facts(at: url) }.value
        }
        guard stillWanted(started) else { span.end(["outcome": "off"]); return true }
        guard let facts else { span.end(["outcome": "unreadable"]); return false }
        let plan = await service.planScreenshotName(facts: facts)
        guard plan.title != nil || !plan.tags.isEmpty else { span.end(["outcome": "nothing"]); return true }
        // The name must describe what is in the file now: skip if it changed while it was read.
        guard stillWanted(started), Self.signature(url, identity: identity) == settled else {
            span.end(["outcome": "changed"]); return true
        }
        var target = url
        if let title = plan.title {
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? item.created
            let stamp = ScreenshotNaming.stamp(originalName: url.lastPathComponent, created: created)
            let name = ScreenshotNaming.fileName(title: title, stamp: stamp, pathExtension: url.pathExtension)
            let destination = Self.unique(folder: url.deletingLastPathComponent(), name: name)
            if let moved = Self.rename(url, identity: identity, signature: settled, to: destination) {
                target = moved
            }
        }
        let added = stillWanted(started) ? Self.addTags(plan.tags, to: target, identity: identity, signature: settled) : []
        let rename = ScreenshotNaming.Rename(from: url.path, to: target.path, tags: added, identity: identity, at: Date())
        guard rename.from != rename.to || !added.isEmpty else { span.end(["outcome": "unchanged"]); return true }
        appendToLog(rename)
        span.end(["outcome": target == url ? "tagged" : "renamed", "tags": String(added.count)])
        if let announcer { await announcer(rename, target == url ? nil : plan.title) }
        return true
    }

    /// The file's size and change time, read fresh with `lstat` (URL resource values can be
    /// cached), while it is still the same file (Codex review of e5de85f).
    static func signature(_ url: URL, identity: ScreenshotNaming.FileIdentity) -> String? {
        var info = stat()
        guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size > 0,
              ScreenshotNaming.FileIdentity(device: UInt64(info.st_dev), inode: UInt64(info.st_ino)) == identity
        else { return nil }
        return "\(info.st_size)-\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
    }

    /// Waits until size and change time hold still for a second (at most about 10 s), so a
    /// capture macOS is still writing is never read or moved; returns that signature.
    static func settledSignature(_ url: URL, identity: ScreenshotNaming.FileIdentity) async -> String? {
        var last = signature(url, identity: identity)
        for _ in 0..<10 {
            try? await Task.sleep(for: .seconds(1))
            let now = signature(url, identity: identity)
            if let now, now == last { return now }
            last = now
        }
        return nil
    }

    /// The first free "<name>", "<name> 2", "<name> 3" … in the folder.
    static func unique(folder: URL, name: String) -> URL {
        let first = folder.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: first.path) else { return first }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        for number in 2...99 {
            let candidate = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)")
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return folder.appendingPathComponent("\(base) \(UUID().uuidString.prefix(6)).\(ext)")
    }

    /// Moves the file only while it is still `identity` and, when `signature` is given, still
    /// holds the content that was read; both checked inside the coordinated access. Never moves
    /// onto an existing file (`RENAME_EXCL`). Returns the new URL, or nil.
    static func rename(
        _ url: URL, identity: ScreenshotNaming.FileIdentity, signature expected: String? = nil, to target: URL
    ) -> URL? {
        var moved: URL?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(
            writingItemAt: url, options: .forMoving, writingItemAt: target, options: .forReplacing, error: &coordinationError
        ) { source, destination in
            guard ScreenshotNaming.FileIdentity.of(source) == identity,
                  expected == nil || signature(source, identity: identity) == expected else { return }
            let result = source.withUnsafeFileSystemRepresentation { from in
                destination.withUnsafeFileSystemRepresentation { to -> Int32 in
                    guard let from, let to else { return -1 }
                    return renamex_np(from, to, UInt32(RENAME_EXCL))
                }
            }
            if result == 0 {
                moved = destination
            } else {
                UsageLog.record("screenshot.rename.failed", ["errno": String(errno)])
            }
        }
        return moved
    }

    /// Adds the tags the file does not have, under file coordination so another writer's tags
    /// are kept, and only while the file is still `identity`. When the current tags cannot be
    /// read, nothing is written. Returns the tags added, so Undo removes only those.
    static func addTags(
        _ tags: [String], to url: URL, identity: ScreenshotNaming.FileIdentity, signature: String? = nil
    ) -> [String] {
        guard !tags.isEmpty else { return [] }
        return changeTags(on: url, identity: identity, signature: signature) { existing in
            existing + tags.filter { !existing.contains($0) }
        }
            .map { result in result.after.filter { !result.before.contains($0) } } ?? []
    }

    private static func changeTags(
        on url: URL, identity: ScreenshotNaming.FileIdentity, signature expected: String? = nil,
        _ change: ([String]) -> [String]
    ) -> (before: [String], after: [String])? {
        var outcome: (before: [String], after: [String])?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forMerging, error: &coordinationError) { url in
            guard ScreenshotNaming.FileIdentity.of(url) == identity,
                  expected == nil || signature(url, identity: identity) == expected,
                  let values = try? url.resourceValues(forKeys: [.tagNamesKey]) else { return }
            let before = values.tagNames ?? []
            let after = change(before)
            guard after != before else { return outcome = (before, before) }
            do {
                try (url as NSURL).setResourceValue(after, forKey: .tagNamesKey)
                outcome = (before, after)
            } catch {
                UsageLog.record("screenshot.tag.failed", ["error": error.localizedDescription])
            }
        }
        return outcome
    }

    /// Puts the old name back and removes the tags Summon added, only while the file at the new
    /// path is still the one Summon renamed; every step checks that inside its file access.
    func undo(_ rename: ScreenshotNaming.Rename) {
        let current = URL(fileURLWithPath: rename.to)
        guard ScreenshotNaming.FileIdentity.of(current) == rename.identity else {
            return UsageLog.record("screenshot.undo.skipped")
        }
        if !rename.tags.isEmpty {
            _ = Self.changeTags(on: current, identity: rename.identity) { existing in existing.filter { !rename.tags.contains($0) } }
        }
        if rename.from != rename.to {
            _ = Self.rename(current, identity: rename.identity, to: URL(fileURLWithPath: rename.from))
        }
        UsageLog.record("screenshot.undo")
    }

    /// Keeps renames from the last 30 days, at most 300, in Summon's own data folder (owner-only).
    private func appendToLog(_ rename: ScreenshotNaming.Rename) {
        guard let container = core.containerURL ?? (try? SummonDatabase.defaultContainerURL()) else { return }
        let log = container.appendingPathComponent("screenshot-renames.jsonl")
        let existing = (try? Data(contentsOf: log)) ?? Data()
        let updated = ScreenshotNaming.trimmedLog(existing, adding: rename, now: Date())
        do {
            try updated.write(to: log, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: log.path)
        } catch {
            UsageLog.record("screenshot.log.failed", ["error": error.localizedDescription])
        }
    }
}
