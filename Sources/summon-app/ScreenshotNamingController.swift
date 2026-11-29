import AppKit
import SummonAI
import SummonCore
import SummonUI

/// Names and tags each new screenshot on this Mac (decided 2026-11-29: automatic, on by
/// default; Settings › General turns it off). It watches the folder macOS saves screenshots
/// to, takes only files macOS marked as screen captures after Summon started, reads them
/// with Apple Vision, asks the local model for a title the screenshot's own words support,
/// renames the file (the capture time stays in the name) and adds Finder tags, which Spotlight
/// and Summon's search read. Every rename is logged and the notice offers Undo.
@MainActor
final class ScreenshotNamingController {
    private let core: SummonCore
    private let service: SummonAIService
    private let notice = NotchNotice()
    private let launchDate = Date()
    private var folder: URL
    private var source: DispatchSourceFileSystemObject?
    private var folderCheck: Timer?
    private var handled = Set<String>()
    private var queue: Task<Void, Never>?
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff"]

    init(core: SummonCore, service: SummonAIService) {
        self.core = core
        self.service = service
        folder = Self.screenshotFolder()
    }

    func start() {
        watch(folder)
        // The screenshot folder can change in Screenshot › Options; follow it.
        folderCheck = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followFolderChange() }
        }
    }

    private var enabled: Bool {
        ScreenshotNaming.isEnabled((try? core.settings.get(ScreenshotNaming.settingsKey)) ?? nil)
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
        guard current.standardizedFileURL != folder.standardizedFileURL else { return }
        folder = current
        watch(current)
    }

    private func watch(_ url: URL) {
        source?.cancel()
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else {
            UsageLog.record("screenshot.watch.failed", ["errno": String(errno)])
            return
        }
        let events = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        events.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.scan() } }
        events.setCancelHandler { close(descriptor) }
        source = events
        events.resume()
    }

    /// New screen captures in the folder, oldest first, each handled once.
    private func scan() {
        guard enabled else { return }
        let keys: [URLResourceKey] = [.creationDateKey, .isHiddenKey]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        )) ?? []
        let fresh = files.filter { url in
            guard !handled.contains(url.path), Self.imageExtensions.contains(url.pathExtension.lowercased()),
                  let created = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate,
                  created >= launchDate else { return false }
            return Self.isScreenCapture(url)
        }
        for url in fresh.sorted(by: { $0.path < $1.path }) {
            handled.insert(url.path)
            let previous = queue
            queue = Task { [weak self] in
                await previous?.value
                await self?.name(url)
            }
        }
    }

    /// macOS marks its own captures with this extended attribute.
    static func isScreenCapture(_ url: URL) -> Bool {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return getxattr(path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) >= 0
        }
    }

    private func name(_ url: URL) async {
        let span = UsageLog.span("screenshot.process")
        guard let facts = try? await Task.detached(priority: .utility, operation: { try ScreenshotReader.facts(at: url) }).value
        else { return span.end(["outcome": "unreadable"]) }
        let plan = await service.planScreenshotName(facts: facts)
        guard plan.title != nil || !plan.tags.isEmpty, FileManager.default.fileExists(atPath: url.path) else {
            return span.end(["outcome": "nothing"])
        }
        var target = url
        if let title = plan.title {
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            let stamp = ScreenshotNaming.stamp(originalName: url.lastPathComponent, created: created)
            target = Self.unique(folder: url.deletingLastPathComponent(), name: ScreenshotNaming.fileName(
                title: title, stamp: stamp, pathExtension: url.pathExtension
            ))
            handled.insert(target.path)
            do {
                try FileManager.default.moveItem(at: url, to: target)
            } catch {
                target = url
                UsageLog.record("screenshot.rename.failed", ["error": error.localizedDescription])
            }
        }
        let added = Self.addTags(plan.tags, to: target)
        let rename = ScreenshotNaming.Rename(from: url.path, to: target.path, tags: added, at: Date())
        appendToLog(rename)
        span.end(["outcome": target == url ? "tagged" : "renamed", "tags": String(added.count)])
        announce(rename, title: plan.title)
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

    /// Adds the tags the file does not already have; returns the ones added, so Undo removes only those.
    static func addTags(_ tags: [String], to url: URL) -> [String] {
        guard !tags.isEmpty else { return [] }
        let existing = (try? url.resourceValues(forKeys: [.tagNamesKey]).tagNames) ?? []
        let added = tags.filter { !existing.contains($0) }
        guard !added.isEmpty else { return [] }
        do {
            try (url as NSURL).setResourceValue(existing + added, forKey: .tagNamesKey)
            return added
        } catch {
            UsageLog.record("screenshot.tag.failed", ["error": error.localizedDescription])
            return []
        }
    }

    private func announce(_ rename: ScreenshotNaming.Rename, title: String?) {
        let firstTime = ((try? core.settings.get(ScreenshotNaming.introShownKey)) ?? nil)?.boolValue != true
        if firstTime {
            _ = try? core.dispatch(action: .settingsSet(key: ScreenshotNaming.introShownKey, value: .bool(true)), actor: .user)
        }
        let what = title.map { "Named screenshot: \($0)" } ?? "Tagged screenshot: \(rename.tags.joined(separator: ", "))"
        let message = firstTime ? what + ". Summon names screenshots on this Mac; Settings › General turns it off." : what
        notice.show(message: message, actionTitle: "Undo", action: { [weak self] in self?.undo(rename) },
                    duration: firstTime ? 10 : 5)
    }

    /// Puts the old name back and removes the tags Summon added.
    func undo(_ rename: ScreenshotNaming.Rename) {
        let current = URL(fileURLWithPath: rename.to)
        let original = URL(fileURLWithPath: rename.from)
        if !rename.tags.isEmpty, let tags = try? current.resourceValues(forKeys: [.tagNamesKey]).tagNames {
            try? (current as NSURL).setResourceValue(tags.filter { !rename.tags.contains($0) }, forKey: .tagNamesKey)
        }
        if rename.from != rename.to, !FileManager.default.fileExists(atPath: rename.from) {
            handled.insert(rename.from)
            try? FileManager.default.moveItem(at: current, to: original)
        }
        UsageLog.record("screenshot.undo")
    }

    private func appendToLog(_ rename: ScreenshotNaming.Rename) {
        guard let container = core.containerURL ?? (try? SummonDatabase.defaultContainerURL()) else { return }
        let log = container.appendingPathComponent("screenshot-renames.jsonl")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard var line = try? encoder.encode(rename) else { return }
        line.append(0x0A)
        if let handle = try? FileHandle(forWritingTo: log) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        } else {
            FileManager.default.createFile(atPath: log.path, contents: line, attributes: [.posixPermissions: 0o600])
        }
    }
}
