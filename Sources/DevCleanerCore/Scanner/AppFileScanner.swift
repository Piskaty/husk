import Foundation
import Darwin

/// Supplied by the macOS adapter. Absence means no registered copy was found,
/// never proof of uninstallation. Unknown, offline and conflicting results veto removal.
public enum AppPresence: String, Codable, Sendable {
    case installed, notFound, running, uncertain
}

public enum AppFileGroup: String, Codable, CaseIterable, Sendable {
    case suggested, leftovers, downloads, logs
}

public struct AppEvidence: Codable, Equatable, Sendable {
    public let bundleID: String
    public let group: AppFileGroup
    public let presence: AppPresence
    public let minimumDays: Int
    public let ruleVersion: Int
}

public struct AppFileReport: Sendable {
    public var items: [CleanupItem] = []
    public var skipped: [String] = []
    public var protectedApps: [String] = []
    public var finishedAt = Date()
    public init() {}
}

public struct AppFileScanner: Sendable {
    public typealias Lookup = @Sendable (String) -> AppPresence
    private enum Layout: String, Sendable {
        case thumbnails, http, shader, archivedLog, web
        var title: String {
            switch self {
            case .thumbnails: "Video thumbnails"
            case .http: "Network cache"
            case .shader: "Graphics cache"
            case .archivedLog: "Archived log"
            case .web: "Web cache"
            }
        }
        var effect: String {
            switch self {
            case .thumbnails: "Previews rebuild when you play the videos. Your videos stay in place."
            case .http, .web: "Cached responses may download again. The next launch may take longer."
            case .shader: "Graphics shaders rebuild automatically the next time you use the app."
            case .archivedLog: "An older diagnostic log. Keep it if you’re troubleshooting a problem."
            }
        }
        var group: AppFileGroup {
            switch self {
            case .thumbnails, .shader: .suggested
            case .http, .web: .downloads
            case .archivedLog: .logs
            }
        }
    }

    private struct Rule: Sendable {
        let owner: String
        let bundleID: String
        let relative: String
        let layout: Layout
        var id: String { "mac.v1." + bundleID + "." + layout.rawValue }
    }

    // Only named applications are eligible. No wildcard bundle IDs, vendor matches,
    // support directories, cookies, browser profiles, or installed app bundles.
    private static let owners = [
        "com.colliderli.iina": "IINA", "org.videolan.vlc": "VLC",
        "com.spotify.client": "Spotify", "com.tinyspeck.slackmacgap": "Slack",
        "com.hnc.Discord": "Discord", "us.zoom.xos": "Zoom",
        "com.figma.Desktop": "Figma", "notion.id": "Notion",
        "com.linear": "Linear", "md.obsidian": "Obsidian",
        "com.microsoft.VSCode": "Visual Studio Code", "com.sublimetext.4": "Sublime Text",
        "com.github.GitHubClient": "GitHub Desktop", "com.postmanlabs.mac": "Postman",
        "com.openai.chat": "ChatGPT", "com.anthropic.claudefordesktop": "Claude",
        "com.raycast.macos": "Raycast", "com.runningwithcrayons.Alfred": "Alfred",
        "com.getdropbox.dropbox": "Dropbox", "com.agilebits.onepassword7": "1Password 7",
        "com.apple.dt.Xcode": "Xcode", "com.google.Chrome": "Google Chrome",
        "com.microsoft.edgemac": "Microsoft Edge", "com.brave.Browser": "Brave",
        "company.thebrowser.Browser": "Arc", "com.vivaldi.Vivaldi": "Vivaldi",
        "com.bohemiancoding.sketch3": "Sketch", "com.todesktop.230313mzl4w4u92": "Cursor",
        "com.loom.desktop": "Loom", "com.readdle.smartemail-Mac": "Spark",
        "com.culturedcode.ThingsMac": "Things", "com.flexibits.fantastical2.mac": "Fantastical"
    ]

    private static let rules: [Rule] = {
        var result: [Rule] = []
        func add(_ id: String, _ path: String, _ layout: Layout) {
            guard let name = owners[id] else { return }
            result.append(.init(owner: name, bundleID: id, relative: path, layout: layout))
        }
        for id in owners.keys.sorted() {
            add(id, "Caches/" + id, .http)
            add(id, "Caches/" + id + "/com.apple.metal", .shader)
            add(id, "Logs/" + id + "/main.old.log", .archivedLog)
        }
        add("com.colliderli.iina", "Caches/com.colliderli.iina/thumb_cache", .thumbnails)
        for (id, folder) in ["com.google.Chrome": "Google/Chrome", "com.microsoft.edgemac": "Microsoft Edge",
                             "com.brave.Browser": "BraveSoftware/Brave-Browser", "com.vivaldi.Vivaldi": "Vivaldi"] {
            add(id, "Caches/\(folder)/Default/Cache/Cache_Data", .web)
        }
        return result
    }()

    public static var supportedApps: [String] { owners.values.sorted() }
    static var supportedIdentifiers: [String] { owners.keys.sorted() }

    let home: URL
    let lookup: Lookup
    let exclusions: PathExclusions
    let minimumDays: Int
    let roots: [URL]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                excludedPaths: [String] = [], protectedRoots: [URL] = [],
                minimumDays: Int = 30, lookup: @escaping Lookup) {
        self.home = home.standardizedFileURL
        self.lookup = lookup
        self.exclusions = PathExclusions(excludedPaths)
        self.roots = protectedRoots
        self.minimumDays = max(30, minimumDays)
    }

    public func scan(now: Date = Date(), includeLogs: Bool = true, leftoversOnly: Bool = false,
                     keptApps: Set<String> = [], progress: (@Sendable (String) -> Void)? = nil) -> AppFileReport {
        var report = AppFileReport()
        var presence: [String: AppPresence] = [:]
        for rule in Self.rules {
            if Task.isCancelled { break }
            guard !keptApps.contains(rule.bundleID), includeLogs || rule.layout != .archivedLog else { continue }
            let url = target(rule)
            guard !exclusions.overlaps(url) else { continue }
            do {
                guard try exists(url) else { continue }
                if presence[rule.bundleID] == nil {
                    progress?(rule.owner)
                    presence[rule.bundleID] = lookup(rule.bundleID)
                }
                guard let status = presence[rule.bundleID] else { continue }
                guard status == .installed || status == .notFound else {
                    if !report.protectedApps.contains(rule.owner) { report.protectedApps.append(rule.owner) }
                    continue
                }
                guard !leftoversOnly || status == .notFound else { continue }
                if let item = try inspect(rule, status: status, now: now) {
                    report.items.append(item)
                }
            } catch {
                report.skipped.append(rule.relative)
            }
        }
        report.items.sort { $0.allocatedSizeBytes > $1.allocatedSizeBytes }
        report.finishedAt = Date()
        return report
    }

    private func target(_ rule: Rule) -> URL {
        home.appendingPathComponent("Library/" + rule.relative, isDirectory: rule.layout != .archivedLog)
    }

    private func exists(_ url: URL) throws -> Bool {
        guard !exclusions.overlaps(url) else { return false }
        try SafetyInspector(homeDirectory: home).validatePath(url, protectedRoots: roots).get()
        var st = stat()
        if lstat(url.path, &st) == 0 { return true }
        if errno == ENOENT { return false }
        throw SafetyValidationError.targetChanged(url.path)
    }

    /// The scanner only looks at metadata. Check all descendants, including hidden ones,
    /// against a closed layout. An unexpected file disqualifies the entire target.
    private func matches(_ rule: Rule, at url: URL) throws -> Bool {
        func isType(_ path: URL, _ type: mode_t) -> Bool {
            var st = stat()
            guard lstat(path.path, &st) == 0, st.st_mode & S_IFMT == type,
                  st.st_uid == getuid() else { return false }
            return type == S_IFDIR || st.st_nlink == 1
        }
        func entries(_ dir: URL) throws -> [URL] {
            guard isType(dir, S_IFDIR) else { throw SafetyValidationError.targetChanged(dir.path) }
            return try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        }
        if rule.layout == .archivedLog { return isType(url, S_IFREG) }
        let children = try entries(url)
        let names = Set(children.map(\.lastPathComponent))
        guard !names.isEmpty else { return false }
        switch rule.layout {
        case .http:
            guard names.contains("Cache.db"), names.isSubset(of: ["Cache.db", "Cache.db-shm", "Cache.db-wal", "fsCachedData"]),
                  names.contains("fsCachedData") || names.contains("Cache.db-wal") else { return false }
        case .web:
            guard names.contains("index"), names.contains("index-dir") else { return false }
        default: break
        }
        for child in children {
            try Task.checkCancellation()
            let name = child.lastPathComponent
            switch rule.layout {
            case .thumbnails:
                guard isType(child, S_IFREG), name.utf8.count == 32, name.allSatisfy(\.isHexDigit) else { return false }
            case .shader:
                guard name.allSatisfy(\.isNumber), isType(child, S_IFDIR) else { return false }
                let files = try entries(child)
                guard Set(files.map(\.lastPathComponent)) == ["libraries.data", "libraries.list"],
                      files.allSatisfy({ isType($0, S_IFREG) }) else { return false }
            case .http where name == "fsCachedData":
                guard isType(child, S_IFDIR) else { return false }
                for file in try entries(child) {
                    try Task.checkCancellation()
                    guard UUID(uuidString: file.lastPathComponent) != nil, isType(file, S_IFREG) else { return false }
                }
            case .web where name == "index-dir":
                guard isType(child, S_IFDIR) else { return false }
                let index = try entries(child)
                guard index.count == 1, index[0].lastPathComponent == "the-real-index", isType(index[0], S_IFREG) else { return false }
            case .web where name != "index":
                guard name.utf8.count == 18, name.prefix(16).allSatisfy(\.isHexDigit),
                      ["_0", "_1", "_s"].contains(String(name.suffix(2))), isType(child, S_IFREG) else { return false }
            default:
                guard isType(child, S_IFREG) else { return false }
            }
        }
        return true
    }

    private func inspect(_ rule: Rule, status: AppPresence, now: Date) throws -> CleanupItem? {
        let path = target(rule)
        guard try exists(path), try matches(rule, at: path) else { return nil }
        let metrics = APFSBlockScanner.measureDirectory(at: path)
        guard metrics.inspection.complete else { throw SafetyValidationError.targetChanged(path.path) }
        let days = Int(now.timeIntervalSince(metrics.latestModificationDate) / 86_400)
        guard metrics.allocatedBytes > 0, days >= minimumDays else { return nil }
        let group = status == .notFound ? AppFileGroup.leftovers : rule.layout.group
        var item = CleanupItem(ruleId: rule.id, title: rule.layout.title, projectName: rule.owner,
            path: path, category: .appFiles, ecosystem: .macApp,
            baseSafetyTier: group == .suggested ? .safeRebuildable : .cautionRedownload,
            allocatedSizeBytes: metrics.allocatedBytes, fileCount: metrics.fileCount,
            lastModified: metrics.latestModificationDate, protection: .init(daysSinceLastActivity: days),
            regenerateHint: rule.layout.effect).measured(metrics)
        item.appEvidence = .init(bundleID: rule.bundleID, group: group, presence: status,
                                 minimumDays: minimumDays, ruleVersion: 1)
        return item
    }

    func revalidate(_ item: CleanupItem) throws {
        guard let evidence = item.appEvidence, item.category == .appFiles, !item.actionKind.isToolCommand,
              let rule = Self.rules.first(where: { $0.id == item.ruleId }),
              rule.bundleID == evidence.bundleID, item.path == target(rule),
              let current = try inspect(rule, status: evidence.presence, now: Date()),
              current.appEvidence == evidence, current.inspection == item.inspection,
              current.targetIdentity == item.targetIdentity, current.targetIdentity != nil else {
            throw SafetyValidationError.targetChanged(item.path.path)
        }
        let status = lookup(rule.bundleID)
        guard status == evidence.presence else {
            throw SafetyValidationError.appChanged(rule.owner, status)
        }
        try SafetyInspector(homeDirectory: home).validatePath(item.path, protectedRoots: roots).get()
        guard CleanupTargetIdentity.read(at: item.path) == item.targetIdentity else {
            throw SafetyValidationError.targetChanged(item.path.path)
        }
    }
}
