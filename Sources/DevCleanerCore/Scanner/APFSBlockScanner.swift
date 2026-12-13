import Foundation

public struct ScanProgressUpdate: Sendable {
    public let currentPath: String
    public let discoveredCount: Int
    public let totalAllocatedBytes: Int64

    public init(currentPath: String, discoveredCount: Int, totalAllocatedBytes: Int64) {
        self.currentPath = currentPath
        self.discoveredCount = discoveredCount
        self.totalAllocatedBytes = totalAllocatedBytes
    }
}

public struct ScanConfiguration: Sendable {
    public var workspaceRoots: [URL]
    public var homeDirectory: URL
    public var includeGlobalCaches: Bool
    public var maxWorkspaceDepth: Int
    public var activeShieldWindowDays: Int
    public var runGitStatusProcess: Bool
    /// Minimum `.git/objects` size in bytes to suggest `git gc --prune=now` (default: 60 MB).
    public var gitGCMinimumBytes: Int64
    public var excludedPaths: [String]
    public var now: Date

    public init(
        workspaceRoots: [URL] = CleanupRuleRegistry.defaultWorkspaceRoots(),
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        includeGlobalCaches: Bool = true,
        maxWorkspaceDepth: Int = 6,
        activeShieldWindowDays: Int = 7,
        runGitStatusProcess: Bool = true,
        gitGCMinimumBytes: Int64 = 60 * 1024 * 1024,
        excludedPaths: [String] = [],
        now: Date = Date()
    ) {
        self.workspaceRoots = workspaceRoots.map(\.standardizedFileURL)
        self.homeDirectory = homeDirectory.standardizedFileURL
        self.includeGlobalCaches = includeGlobalCaches
        self.maxWorkspaceDepth = maxWorkspaceDepth
        self.activeShieldWindowDays = activeShieldWindowDays
        self.runGitStatusProcess = runGitStatusProcess
        self.gitGCMinimumBytes = gitGCMinimumBytes
        self.excludedPaths = excludedPaths
        self.now = now
    }
}

public struct DirectoryMetrics: Sendable {
    var inspection = FileInspection()
    public let allocatedBytes: Int64
    public let fileCount: Int
    public let latestModificationDate: Date
}

public struct APFSBlockScanner: Sendable {
    private static let skippedTraversalDirectories: Set<String> = [
        ".git",
        ".hg",
        ".svn",
        ".idea",
        ".vscode",
        "Library",
        "Applications"
    ]

    public init() {}

    public func scan(
        configuration: ScanConfiguration,
        onSkip: (@Sendable (String) -> Void)? = nil,
        onProgress: (@Sendable (ScanProgressUpdate) -> Void)? = nil
    ) async -> [CleanupItem] {
        let gitCache = GitInspectionCache()
        let inspector = SafetyInspector(
            activeShieldWindowDays: configuration.activeShieldWindowDays,
            homeDirectory: configuration.homeDirectory,
            gitCache: gitCache
        )

        // 1. Discover candidate targets (workspace artifact folders + git roots + fixed global cache folders)
        var projectCandidates: [(artifactURL: URL, projectDir: URL, workspaceRoot: URL, rule: ProjectArtifactRule)] = []
        var gitRepoCandidates: [(gitObjectsURL: URL, repoDir: URL, workspaceRoot: URL)] = []

        let exclusions = PathExclusions(configuration.excludedPaths)
        for root in configuration.workspaceRoots {
            guard !Task.isCancelled else { return [] }
            guard !exclusions.contains(root) else { continue }
            guard !inspector.isForbiddenPath(root), SafetyInspector.pathComponentError(for: root) == nil else {
                onSkip?(root.path)
                continue
            }
            let discovered = discoverProjectCandidates(
                in: root,
                maxDepth: configuration.maxWorkspaceDepth, exclusions: exclusions, onSkip: onSkip
            )
            projectCandidates.append(contentsOf: discovered.artifacts)
            gitRepoCandidates.append(contentsOf: discovered.gitRepos)
        }

        var fixedCandidates: [(targetURL: URL, displayTitle: String, rule: FixedCacheRule)] = []
        if configuration.includeGlobalCaches {
            fixedCandidates = discoverFixedCacheCandidates(homeDirectory: configuration.homeDirectory, exclusions: exclusions, onSkip: onSkip)
        }

        // 2. Measure APFS disk block usage & inspect project safety concurrently
        var results: [CleanupItem] = []
        var totalBytes: Int64 = 0

        func accept(_ item: CleanupItem?) {
            guard let item else { return }
            results.append(item)
            if !item.actionKind.isToolCommand { totalBytes += item.allocatedSizeBytes }
            onProgress?(.init(currentPath: item.projectName, discoveredCount: results.count,
                              totalAllocatedBytes: totalBytes))
        }
        await withTaskGroup(of: CleanupItem?.self) { group in
            var pending = 0
            for candidate in projectCandidates {
                if Task.isCancelled { break }
                if pending >= 6 { accept(await group.next() ?? nil) } else { pending += 1 }
                group.addTask {
                    guard !Task.isCancelled, !exclusions.overlaps(candidate.artifactURL),
                          case .success = inspector.validateDeletionTarget(candidate.artifactURL, allowedWorkspaceRoots: configuration.workspaceRoots),
                          SafetyInspector.projectArtifactTreeError(for: candidate.artifactURL) == nil,
                          !configuration.runGitStatusProcess || SafetyInspector.hasNoTrackedContents(candidate.artifactURL) else { return nil }
                    let metrics = Self.measureDirectory(at: candidate.artifactURL)
                    guard metrics.inspection.complete else { onSkip?(candidate.artifactURL.path); return nil }
                    guard metrics.allocatedBytes > 0 else { return nil }

                    let protection = await inspector.inspectProjectProtection(
                        projectDirectory: candidate.projectDir,
                        artifactURL: candidate.artifactURL,
                        artifactLastModified: metrics.latestModificationDate,
                        stopAtRoot: candidate.workspaceRoot,
                        runGitProcess: configuration.runGitStatusProcess,
                        now: configuration.now
                    )

                    let projectName = Self.formatProjectName(
                        projectDir: candidate.projectDir,
                        workspaceRoot: candidate.workspaceRoot
                    )

                    let rebuildCommand = SafetyInspector.inferRebuildCommand(
                        for: candidate.projectDir,
                        ecosystem: candidate.rule.ecosystem,
                        homeDirectory: configuration.homeDirectory
                    )

                    return CleanupItem(
                        ruleId: candidate.rule.id,
                        title: candidate.rule.displayTitle,
                        projectName: projectName,
                        projectRootPath: candidate.projectDir,
                        path: candidate.artifactURL,
                        category: .projectArtifacts,
                        ecosystem: candidate.rule.ecosystem,
                        baseSafetyTier: candidate.rule.safetyTier,
                        allocatedSizeBytes: metrics.allocatedBytes,
                        fileCount: metrics.fileCount,
                        lastModified: metrics.latestModificationDate,
                        protection: protection,
                        regenerateHint: candidate.rule.regenerateHint,
                        rebuildCommand: rebuildCommand,
                        actionKind: .filesystem
                    ).measured(metrics)
                }
            }

            // Native Tool Subcommand Cleaner 1: Bloated Git Object Packfiles (`git gc --prune=now`)
            for gitCandidate in gitRepoCandidates {
                if Task.isCancelled { break }
                if pending >= 6 { accept(await group.next() ?? nil) } else { pending += 1 }
                group.addTask {
                    guard !Task.isCancelled else { return nil }
                    let metrics = Self.measureDirectory(at: gitCandidate.gitObjectsURL)
                    guard metrics.inspection.complete, metrics.allocatedBytes >= configuration.gitGCMinimumBytes else { return nil }

                    let protection = await inspector.inspectProjectProtection(
                        projectDirectory: gitCandidate.repoDir,
                        artifactURL: gitCandidate.gitObjectsURL,
                        artifactLastModified: metrics.latestModificationDate,
                        stopAtRoot: gitCandidate.workspaceRoot,
                        runGitProcess: configuration.runGitStatusProcess,
                        now: configuration.now
                    )

                    let projectName = Self.formatProjectName(
                        projectDir: gitCandidate.repoDir,
                        workspaceRoot: gitCandidate.workspaceRoot
                    )

                    return CleanupItem(
                        id: "tool.git_gc:\(gitCandidate.gitObjectsURL.path)",
                        ruleId: "git.gc",
                        title: ".git/objects (git gc)",
                        projectName: projectName,
                        projectRootPath: gitCandidate.repoDir,
                        path: gitCandidate.gitObjectsURL,
                        category: .projectArtifacts,
                        ecosystem: .git,
                        baseSafetyTier: .cautionRedownload,
                        allocatedSizeBytes: metrics.allocatedBytes,
                        fileCount: metrics.fileCount,
                        lastModified: metrics.latestModificationDate,
                        protection: protection,
                        regenerateHint: "Repacks this repository and immediately prunes unreachable objects. Close other Git clients first.",
                        rebuildCommand: nil,
                        actionKind: .toolCommand(
                            executable: "/usr/bin/git",
                            arguments: ["-C", gitCandidate.repoDir.path, "gc", "--prune=now", "--quiet"],
                            displayCommand: "git gc --prune=now"
                        )
                    ).measured(metrics)
                }
            }

            for fixed in fixedCandidates {
                if Task.isCancelled { break }
                if pending >= 6 { accept(await group.next() ?? nil) } else { pending += 1 }
                group.addTask {
                    guard !Task.isCancelled else { return nil }
                    guard !exclusions.overlaps(fixed.targetURL),
                          case .success = inspector.validateDeletionTarget(fixed.targetURL, allowedWorkspaceRoots: configuration.workspaceRoots) else { return nil }
                    let metrics = Self.measureDirectory(at: fixed.targetURL)
                    guard metrics.inspection.complete else { onSkip?(fixed.targetURL.path); return nil }
                    guard metrics.allocatedBytes > 0 else { return nil }

                    let daysOld = max(0, Int(configuration.now.timeIntervalSince(metrics.latestModificationDate) / 86_400.0))
                    let protection = ProjectProtectionState(
                        isGitRepo: false,
                        hasUncommittedChanges: false,
                        daysSinceLastActivity: daysOld,
                        hasActiveProcess: false,
                        activeShieldWindowDays: configuration.activeShieldWindowDays,
                        gitBranch: nil,
                        isReadOnlyClone: false
                    )

                    // Native Tool Subcommand Cleaner 2: Homebrew CLI cleanup when brew binary is installed
                    var actionKind: CleanupActionKind = .filesystem
                    if fixed.rule.id == "cache.homebrew",
                       let brewBin = Self.findExecutable(candidates: ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]) {
                        actionKind = .toolCommand(
                            executable: brewBin,
                            arguments: ["cleanup", "--prune=all", "-s"],
                            displayCommand: "brew cleanup --prune=all -s"
                        )
                    }

                    return CleanupItem(
                        ruleId: fixed.rule.id,
                        title: fixed.displayTitle,
                        projectName: fixed.rule.projectName,
                        projectRootPath: nil,
                        path: fixed.targetURL,
                        category: fixed.rule.category,
                        ecosystem: fixed.rule.ecosystem,
                        baseSafetyTier: fixed.rule.safetyTier,
                        allocatedSizeBytes: metrics.allocatedBytes,
                        fileCount: metrics.fileCount,
                        lastModified: metrics.latestModificationDate,
                        protection: protection,
                        regenerateHint: actionKind.isToolCommand
                            ? "Runs Homebrew cleanup across the installation, including old versions and cached downloads."
                            : fixed.rule.regenerateHint,
                        rebuildCommand: nil,
                        actionKind: actionKind
                    ).measured(metrics)
                }
            }

            // Native Tool Subcommand Cleaner 3: Unavailable iOS Simulators (`xcrun simctl delete unavailable`)
            if configuration.includeGlobalCaches && exclusions.isEmpty {
                group.addTask {
                    guard !Task.isCancelled else { return nil }
                    return Self.discoverUnavailableSimulatorsItem(
                        homeDirectory: configuration.homeDirectory,
                        activeShieldWindowDays: configuration.activeShieldWindowDays,
                        now: configuration.now
                    )
                }
            }

            for await item in group { accept(item) }
        }

        // 3. Discover Linked Git Worktrees across all discovered main repositories
        var worktreeItems: [CleanupItem] = []
        await withTaskGroup(of: [CleanupItem].self) { group in
            var pending = 0
            for gitCandidate in gitRepoCandidates {
                if Task.isCancelled { break }
                if pending >= 4 { worktreeItems += await group.next() ?? [] } else { pending += 1 }
                group.addTask {
                    guard !Task.isCancelled else { return [] }
                    return GitWorktreeInspector.discoverLinkedWorktrees(
                        forMainRepo: gitCandidate.repoDir,
                        workspaceRoot: gitCandidate.workspaceRoot,
                        homeDirectory: configuration.homeDirectory,
                        activeShieldWindowDays: configuration.activeShieldWindowDays,
                        now: configuration.now, exclusions: exclusions
                    )
                }
            }
            for await batch in group {
                worktreeItems.append(contentsOf: batch)
            }
        }

        // Deduplicate by item.id and sort descending by physical allocated bytes
        let unique = Self.uniqueBySize(results)
        var worktrees = Self.uniqueBySize(worktreeItems)
        let grouped = Self.groupWorktreeArtifacts(unique, in: &worktrees, inspector: inspector,
                                                   workspaceRoots: configuration.workspaceRoots)
            .sorted { $0.allocatedSizeBytes > $1.allocatedSizeBytes }
        if let latest = worktrees.last, !Task.isCancelled {
            onProgress?(ScanProgressUpdate(currentPath: latest.displayPath, discoveredCount: grouped.count,
                                          totalAllocatedBytes: CleanupItem.total(grouped)))
        }
        return grouped
    }

    private static func uniqueBySize(_ items: [CleanupItem]) -> [CleanupItem] {
        var seen = Set<String>()
        return items.sorted { $0.allocatedSizeBytes > $1.allocatedSizeBytes }
            .filter { seen.insert($0.id).inserted }
    }

    private static func groupWorktreeArtifacts(
        _ items: [CleanupItem], in worktrees: inout [CleanupItem],
        inspector: SafetyInspector, workspaceRoots: [URL]
    ) -> [CleanupItem] {
        var worktreeIndices: [String: Int] = [:]
        for index in worktrees.indices where worktrees[index].worktree?.isPrunable == false {
            worktreeIndices[SafetyInspector.platformPath(worktrees[index].path)] = index
        }
        guard !worktreeIndices.isEmpty else { return items + worktrees }

        var topLevel: [CleanupItem] = []
        for var item in items {
            guard !Task.isCancelled else { break }
            guard item.category == .projectArtifacts else {
                topLevel.append(item)
                continue
            }
            var ancestor = SafetyInspector.platformPath(item.path)
            while ancestor != "/", worktreeIndices[ancestor] == nil {
                ancestor = (ancestor as NSString).deletingLastPathComponent
            }
            guard let index = worktreeIndices[ancestor] else {
                topLevel.append(item)
                continue
            }
            let worktree = worktrees[index].path
            // The parent already includes these bytes. Expose eligible folders only under the worktree.
            guard !item.actionKind.isToolCommand, item.baseSafetyTier == .safeRebuildable,
                  (try? inspector.validateDeletionTarget(item.path, allowedWorkspaceRoots: workspaceRoots).get()) != nil,
                  GitWorktreeInspector.canCleanArtifact(item.path, in: worktree) else { continue }
            item.containingWorktreePath = worktree
            if worktrees[index].worktreeArtifacts == nil { worktrees[index].worktreeArtifacts = [] }
            worktrees[index].worktreeArtifacts?.append(item)
        }
        return topLevel + worktrees
    }

    // MARK: - Candidate Discovery

    private func discoverProjectCandidates(
        in workspaceRoot: URL,
        maxDepth: Int, exclusions: PathExclusions, onSkip: (@Sendable (String) -> Void)?
    ) -> (
        artifacts: [(artifactURL: URL, projectDir: URL, workspaceRoot: URL, rule: ProjectArtifactRule)],
        gitRepos: [(gitObjectsURL: URL, repoDir: URL, workspaceRoot: URL)]
    ) {
        let fm = FileManager.default
        let rootURL = workspaceRoot.standardizedFileURL
        guard !SafetyInspector.isSymbolicLink(at: rootURL) else { return ([], []) }

        var matches: [(artifactURL: URL, projectDir: URL, workspaceRoot: URL, rule: ProjectArtifactRule)] = []
        var gitRepos: [(gitObjectsURL: URL, repoDir: URL, workspaceRoot: URL)] = []
        var queue: [(url: URL, depth: Int)] = [(rootURL, 0)]

        var cursor = 0
        while cursor < queue.count && !Task.isCancelled {
            let current = queue[cursor]
            cursor += 1
            if current.depth >= maxDepth {
                continue
            }

            guard let childURLs = try? fm.contentsOfDirectory(
                at: current.url,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsPackageDescendants]
            ) else {
                onSkip?(current.url.path)
                continue
            }

            for childURL in childURLs {
                if Task.isCancelled { break }
                if exclusions.contains(childURL) { continue }
                let name = childURL.lastPathComponent
                if name == ".DS_Store" {
                    continue
                }
                if SafetyInspector.isSymbolicLink(at: childURL) {
                    continue
                }

                // Check for .git/objects packfiles before skipping .git directory traversal
                if name == ".git" {
                    let objectsURL = childURL.appendingPathComponent("objects", isDirectory: true).standardizedFileURL
                    var isDir: ObjCBool = false
                    if !exclusions.overlaps(objectsURL), SafetyInspector.pathComponentError(for: objectsURL) == nil, fm.fileExists(atPath: objectsURL.path, isDirectory: &isDir), isDir.boolValue {
                        gitRepos.append((
                            gitObjectsURL: objectsURL,
                            repoDir: current.url.standardizedFileURL,
                            workspaceRoot: rootURL
                        ))
                    }
                    continue
                }

                if Self.skippedTraversalDirectories.contains(name) {
                    continue
                }

                guard let values = try? childURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                      values.isDirectory == true,
                      values.isSymbolicLink != true else {
                    continue
                }

                // Check if this folder matches a ProjectArtifactRule with a valid parent manifest
                if let rule = SafetyInspector.matchingProjectRule(forFolderNamed: name, inParent: current.url) {
                    matches.append((
                        artifactURL: childURL.standardizedFileURL,
                        projectDir: current.url.standardizedFileURL,
                        workspaceRoot: rootURL,
                        rule: rule
                    ))
                    continue
                }

                if name == "node_modules" || name == ".venv" || name == "__pycache__" {
                    continue
                }

                if name.hasPrefix(".") && CleanupRuleRegistry.rulesByFolderName[name] == nil {
                    continue
                }

                queue.append((childURL, current.depth + 1))
            }
        }

        return (matches, gitRepos)
    }

    private func discoverFixedCacheCandidates(
        homeDirectory: URL, exclusions: PathExclusions, onSkip: (@Sendable (String) -> Void)?
    ) -> [(targetURL: URL, displayTitle: String, rule: FixedCacheRule)] {
        let fm = FileManager.default
        var results: [(targetURL: URL, displayTitle: String, rule: FixedCacheRule)] = []

        for rule in CleanupRuleRegistry.fixedCacheRules {
            let baseURL = homeDirectory.appendingPathComponent(rule.relativePathFromHome).standardizedFileURL
            guard !Task.isCancelled, !exclusions.contains(baseURL),
                  SafetyInspector.pathComponentError(for: baseURL) == nil else { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: baseURL.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            guard !SafetyInspector.isSymbolicLink(at: baseURL) else {
                continue
            }

            if rule.expandTopLevelChildren {
                guard let children = try? fm.contentsOfDirectory(
                    at: baseURL,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                    options: []
                ) else {
                    onSkip?(baseURL.path)
                    continue
                }

                for child in children {
                    if exclusions.overlaps(child) || rule.ignoredChildNames.contains(child.lastPathComponent) { continue }
                    let childName = child.lastPathComponent
                    if childName == ".DS_Store" || SafetyInspector.isSymbolicLink(at: child) {
                        continue
                    }
                    let formattedTitle = Self.formatExpandedChildTitle(childName: childName, rule: rule)
                    results.append((
                        targetURL: child.standardizedFileURL,
                        displayTitle: formattedTitle,
                        rule: rule
                    ))
                }
            } else {
                results.append((
                    targetURL: baseURL,
                    displayTitle: rule.title,
                    rule: rule
                ))
            }
        }

        return results
    }

    // MARK: - Unavailable iOS Simulators Detector

    static func unavailableDevices(in data: Data) -> [String] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let runtimes = json["devices"] as? [String: [[String: Any]]] else { return [] }
        var identifiers = Set<String>()
        for devices in runtimes.values {
            for device in devices {
                guard device["isAvailable"] as? Bool == false,
                      let raw = device["udid"] as? String, let id = UUID(uuidString: raw) else { continue }
                identifiers.insert(id.uuidString)
            }
        }
        return identifiers.sorted()
    }

    static func discoverUnavailableSimulatorsItem(
        homeDirectory: URL,
        activeShieldWindowDays: Int,
        now: Date
    ) -> CleanupItem? {
        let devicesDir = homeDirectory.appendingPathComponent("Library/Developer/CoreSimulator/Devices", isDirectory: true).standardizedFileURL
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard SafetyInspector.pathComponentError(for: devicesDir) == nil,
              fm.fileExists(atPath: devicesDir.path, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }
        guard fm.isExecutableFile(atPath: "/usr/bin/xcrun") else {
            return nil
        }

        guard let output = try? CommandRunner.run("/usr/bin/xcrun",
            arguments: ["simctl", "list", "devices", "unavailable", "-j"], timeout: 3, captureOutput: true)
        else { return nil }
        let data = Data(output.utf8)
        let unavailableUDIDs = unavailableDevices(in: data)
        guard !unavailableUDIDs.isEmpty else { return nil }

        var totalBytes: Int64 = 0
        var totalFiles: Int = 0
        var latestDate: Date = .distantPast

        for udid in unavailableUDIDs {
            let udidURL = devicesDir.appendingPathComponent(udid, isDirectory: true)
            let metrics = measureDirectory(at: udidURL)
            guard metrics.inspection.complete else { return nil }
            totalBytes += metrics.allocatedBytes
            totalFiles += metrics.fileCount
            if metrics.latestModificationDate > latestDate {
                latestDate = metrics.latestModificationDate
            }
        }

        guard totalBytes > 0 else { return nil }
        let daysOld = max(0, Int(now.timeIntervalSince(latestDate) / 86_400.0))

        return CleanupItem(
            id: "tool.simctl_unavailable:\(devicesDir.path)",
            ruleId: "xcode.unavailable_simulators",
            title: "Unavailable Simulators (\(unavailableUDIDs.count))",
            projectName: "Xcode Simulators",
            projectRootPath: nil,
            path: devicesDir,
            category: .xcodeClutter,
            ecosystem: .xcode,
            baseSafetyTier: .cautionRedownload,
            allocatedSizeBytes: totalBytes,
            fileCount: totalFiles,
            lastModified: latestDate == .distantPast ? now : latestDate,
            protection: ProjectProtectionState(
                isGitRepo: false,
                hasUncommittedChanges: false,
                daysSinceLastActivity: daysOld,
                hasActiveProcess: false,
                activeShieldWindowDays: activeShieldWindowDays
            ),
            regenerateHint: "Removes only the listed unavailable simulator devices and their local data.",
            rebuildCommand: nil,
            actionKind: .toolCommand(
                executable: "/usr/bin/xcrun",
                arguments: ["simctl", "delete"] + unavailableUDIDs,
                displayCommand: "xcrun simctl delete " + unavailableUDIDs.joined(separator: " ")
            )
        )
    }

    private static func findExecutable(candidates: [String]) -> String? {
        let fm = FileManager.default
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    // MARK: - APFS Physical Disk Block Measurement

    public static func measureDirectory(at directoryURL: URL) -> DirectoryMetrics {
        let fm = FileManager.default
        var inspection = FileInspection()
        guard SafetyInspector.pathComponentError(for: directoryURL) == nil, inspection.inspect(directoryURL) else {
            return DirectoryMetrics(inspection: .init(complete: false), allocatedBytes: 0, fileCount: 0, latestModificationDate: .distantPast)
        }

        let fallbackModDate: Date = (try? fm.attributesOfItem(atPath: directoryURL.path)[.modificationDate] as? Date) ?? Date()
        var latestModDate: Date = .distantPast

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: directoryURL.path, isDirectory: &isDir) else {
            return DirectoryMetrics(inspection: .init(complete: false), allocatedBytes: 0, fileCount: 0, latestModificationDate: fallbackModDate)
        }
        if !isDir.boolValue {
            let size = singleFileAllocatedBytes(at: directoryURL)
            return DirectoryMetrics(inspection: inspection, allocatedBytes: size, fileCount: 1, latestModificationDate: fallbackModDate)
        }

        let keys: [URLResourceKey] = [
            .isRegularFileKey,
            .isSymbolicLinkKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .fileSizeKey,
            .contentModificationDateKey,
            .linkCountKey,
            .fileResourceIdentifierKey
        ]

        var failed = false
        guard let enumerator = fm.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in failed = true; return false }
        ) else {
            return DirectoryMetrics(inspection: .init(complete: false), allocatedBytes: 0, fileCount: 0, latestModificationDate: fallbackModDate)
        }

        var totalBytes: Int64 = 0
        var fileCount: Int = 0
        let resources = Set(keys)

        for case let fileURL as URL in enumerator {
            guard !Task.isCancelled, inspection.inspect(fileURL),
                  let values = try? fileURL.resourceValues(forKeys: resources) else {
                failed = true
                break
            }

            guard values.isRegularFile == true else {
                continue
            }

            if let mtime = values.contentModificationDate, mtime > latestModDate {
                latestModDate = mtime
            }

            let allocated = values.totalFileAllocatedSize
                ?? values.fileAllocatedSize
                ?? values.fileSize
                ?? 0

            fileCount += 1
            if (values.linkCount ?? 1) > 1 {
                var info = stat()
                guard lstat(fileURL.path, &info) == 0 else { failed = true; break }
                let key = "\(info.st_dev):\(info.st_ino)"
                if inspection.linkedFiles.updateValue(Int64(allocated), forKey: key) != nil { continue }
            }
            totalBytes += Int64(allocated)
        }

        if failed { inspection.complete = false }
        return DirectoryMetrics(
            inspection: inspection, allocatedBytes: totalBytes,
            fileCount: fileCount,
            latestModificationDate: latestModDate == .distantPast ? fallbackModDate : latestModDate
        )
    }

    private static func singleFileAllocatedBytes(at fileURL: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]
        if let values = try? fileURL.resourceValues(forKeys: keys) {
            let bytes = values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0
            return Int64(bytes)
        }
        return 0
    }

    private static func formatProjectName(projectDir: URL, workspaceRoot: URL) -> String {
        let rootPath = workspaceRoot.standardizedFileURL.path
        let projPath = projectDir.standardizedFileURL.path
        guard projPath.hasPrefix(rootPath + "/") else {
            return projectDir.lastPathComponent
        }
        let relative = String(projPath.dropFirst(rootPath.count + 1))
        let components = relative.split(separator: "/").map(String.init)
        if components.count <= 1 {
            return projectDir.lastPathComponent
        }
        return "\(components.first!) / \(components.last!)"
    }

    private static func formatExpandedChildTitle(childName: String, rule: FixedCacheRule) -> String {
        if rule.id == "ai.huggingface_hub" {
            if childName.hasPrefix("models--") {
                let trimmed = childName.dropFirst("models--".count)
                return trimmed.replacingOccurrences(of: "--", with: "/")
            } else if childName.hasPrefix("datasets--") {
                let trimmed = childName.dropFirst("datasets--".count)
                return "dataset: " + trimmed.replacingOccurrences(of: "--", with: "/")
            }
        } else if rule.id == "xcode.derived_data" {
            let parts = childName.split(separator: "-")
            if parts.count >= 2, let last = parts.last, last.count >= 12 {
                let prefix = parts.dropLast().joined(separator: "-")
                return "\(prefix) (DerivedData)"
            }
        }
        return childName
    }
}
