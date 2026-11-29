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
/// file identity (device and inode), not its path: it is checked before the rename, before
/// tagging and before Undo, so another file that takes the path is never touched.
actor ScreenshotNamingWorker {
    private let core: SummonCore
    private let service: SummonAIService
    private var enabled: Bool
    private var baseline = Date()
    private var generation = 0
    private var handled = Set<ScreenshotNaming.FileIdentity>()
    private var announcer: (@MainActor (ScreenshotNaming.Rename, String?) -> Void)?
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff"]

    init(core: SummonCore, service: SummonAIService) {
        self.core = core
        self.service = service
        enabled = ScreenshotNaming.isEnabled { try core.settings.get(ScreenshotNaming.settingsKey) }
    }

    func setAnnouncer(_ announcer: @escaping @MainActor (ScreenshotNaming.Rename, String?) -> Void) {
        self.announcer = announcer
    }

    /// Turning naming off stops queued work at once; turning it on starts from now, so
    /// screenshots taken while it was off are left alone.
    func setEnabled(_ on: Bool) {
        if on, !enabled { baseline = Date() }
        enabled = on
        generation += 1
    }

    /// Still on, by this session's switch and by the stored setting (a CLI change counts too).
    private func stillWanted(_ started: Int) -> Bool {
        enabled && generation == started
            && ScreenshotNaming.isEnabled { try core.settings.get(ScreenshotNaming.settingsKey) }
    }

    /// New screen captures in the folder, oldest first, each handled once.
    func scan(folder: URL) async {
        guard enabled else { return }
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles]
        )) ?? []
        let fresh = files.compactMap { url -> (URL, ScreenshotNaming.FileIdentity, Date)? in
            guard Self.imageExtensions.contains(url.pathExtension.lowercased()),
                  let created = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate,
                  created >= baseline, Self.isScreenCapture(url),
                  let identity = ScreenshotNaming.FileIdentity.of(url), !handled.contains(identity) else { return nil }
            return (url, identity, created)
        }
        for (url, identity, _) in fresh.sorted(by: { $0.2 < $1.2 }) {
            handled.insert(identity)
            await process(url, identity: identity, started: generation)
        }
    }

    /// macOS marks its own captures with this extended attribute.
    static func isScreenCapture(_ url: URL) -> Bool {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return getxattr(path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) >= 0
        }
    }

    private func process(_ url: URL, identity: ScreenshotNaming.FileIdentity, started: Int) async {
        let span = UsageLog.span("screenshot.process")
        guard await Self.waitUntilSettled(url, identity: identity) else { return span.end(["outcome": "unsettled"]) }
        var facts: ScreenshotNaming.Facts?
        for attempt in 0..<3 where facts == nil {
            if attempt > 0 { try? await Task.sleep(for: .seconds(2)) }
            facts = try? await Task.detached(priority: .utility) { try ScreenshotReader.facts(at: url) }.value
        }
        guard let facts else { return span.end(["outcome": "unreadable"]) }
        let plan = await service.planScreenshotName(facts: facts)
        guard plan.title != nil || !plan.tags.isEmpty else { return span.end(["outcome": "nothing"]) }
        guard stillWanted(started), ScreenshotNaming.FileIdentity.of(url) == identity else {
            return span.end(["outcome": "skipped"])
        }
        var target = url
        if let title = plan.title {
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            let stamp = ScreenshotNaming.stamp(originalName: url.lastPathComponent, created: created)
            let name = ScreenshotNaming.fileName(title: title, stamp: stamp, pathExtension: url.pathExtension)
            let candidate = Self.unique(folder: url.deletingLastPathComponent(), name: name)
            do {
                try FileManager.default.moveItem(at: url, to: candidate)
                target = candidate
            } catch {
                UsageLog.record("screenshot.rename.failed", ["error": error.localizedDescription])
            }
        }
        guard ScreenshotNaming.FileIdentity.of(target) == identity else { return span.end(["outcome": "moved"]) }
        let added = stillWanted(started) ? Self.addTags(plan.tags, to: target) : []
        let rename = ScreenshotNaming.Rename(from: url.path, to: target.path, tags: added, identity: identity, at: Date())
        guard rename.from != rename.to || !added.isEmpty else { return span.end(["outcome": "unchanged"]) }
        appendToLog(rename)
        span.end(["outcome": target == url ? "tagged" : "renamed", "tags": String(added.count)])
        if let announcer { await announcer(rename, target == url ? nil : plan.title) }
    }

    /// Waits until the file's size and change time hold still for a second (at most about 10 s),
    /// so a capture macOS is still writing is never read or moved.
    static func waitUntilSettled(_ url: URL, identity: ScreenshotNaming.FileIdentity) async -> Bool {
        func signature() -> String? {
            guard ScreenshotNaming.FileIdentity.of(url) == identity,
                  let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = values.fileSize, size > 0 else { return nil }
            return "\(size)-\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        }
        var last = signature()
        for _ in 0..<10 {
            try? await Task.sleep(for: .seconds(1))
            let now = signature()
            if let now, now == last { return true }
            last = now
        }
        return false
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

    /// Adds the tags the file does not have, under file coordination so another writer's tags
    /// are kept. When the current tags cannot be read, nothing is written (Codex review of
    /// badc748). Returns the tags added, so Undo removes only those.
    static func addTags(_ tags: [String], to url: URL) -> [String] {
        changeTags(on: url) { existing in existing + tags.filter { !existing.contains($0) } }
            .map { result in result.after.filter { !result.before.contains($0) } } ?? []
    }

    static func removeTags(_ tags: [String], from url: URL) {
        _ = changeTags(on: url) { existing in existing.filter { !tags.contains($0) } }
    }

    private static func changeTags(on url: URL, _ change: ([String]) -> [String]) -> (before: [String], after: [String])? {
        var outcome: (before: [String], after: [String])?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forMerging, error: &coordinationError) { url in
            guard let values = try? url.resourceValues(forKeys: [.tagNamesKey]) else { return }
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

    /// Puts the old name back and removes the tags Summon added, only while the file at the
    /// new path is still the one Summon renamed.
    func undo(_ rename: ScreenshotNaming.Rename) {
        let current = URL(fileURLWithPath: rename.to)
        guard ScreenshotNaming.FileIdentity.of(current) == rename.identity else {
            return UsageLog.record("screenshot.undo.skipped")
        }
        if !rename.tags.isEmpty { Self.removeTags(rename.tags, from: current) }
        if rename.from != rename.to, !FileManager.default.fileExists(atPath: rename.from) {
            try? FileManager.default.moveItem(at: current, to: URL(fileURLWithPath: rename.from))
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
