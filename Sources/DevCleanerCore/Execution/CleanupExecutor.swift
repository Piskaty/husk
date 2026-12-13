import Darwin
import Foundation

public struct CleanupExecutor: Sendable {
    public let safetyInspector: SafetyInspector
    public let auditStore: AuditLogStore
    public let customTrashDirectory: URL?
    private let excludedPaths: [String]
    private let appLookup: AppFileScanner.Lookup

    public init(
        safetyInspector: SafetyInspector = SafetyInspector(),
        auditStore: AuditLogStore = AuditLogStore(),
        customTrashDirectory: URL? = nil,
        excludedPaths: [String] = [],
        appLookup: @escaping AppFileScanner.Lookup = { _ in .uncertain }
    ) {
        self.safetyInspector = safetyInspector
        self.auditStore = auditStore
        self.customTrashDirectory = customTrashDirectory
        self.excludedPaths = excludedPaths
        self.appLookup = appLookup
    }

    public func buildDryRunManifest(items: [CleanupItem], mode: DeletionMode) -> DryRunManifest {
        DryRunManifest(items: items, mode: mode)
    }

    public func execute(
        items: [CleanupItem],
        mode: DeletionMode,
        dryRun: Bool = false,
        allowedWorkspaceRoots: [URL],
        allowIrreversibleToolTasks: Bool = false
    ) throws -> CleanupSessionRecord {
        let id = UUID()
        let date = Date()
        var observed: Int64 = 0
        var seen = Set<String>()
        func record(_ item: CleanupItem, bytes: Int64 = 0, trash: URL? = nil, error: String? = nil) -> CleanedItemRecord {
            CleanedItemRecord(title: item.title, projectName: item.projectName,
                category: item.category, ecosystem: item.ecosystem,
                originalPath: item.path.path, trashedPath: trash?.path, sizeBytes: bytes,
                errorDescription: error, rebuildCommand: item.rebuildCommand, wasToolCommand: item.actionKind.isToolCommand)
        }

        // A crash leaves explicit unresolved rows, never an apparent success or an
        // automatic retry. Refuse all moves if we cannot persist the intent first.
        var records = items.map { record($0, error: "Interrupted before confirmation. Check the original location and Trash.") }
        func snapshot() -> CleanupSessionRecord {
            CleanupSessionRecord(id: id, timestamp: date, mode: mode, wasDryRun: dryRun,
                                 totalBytesReclaimed: observed, items: records, usesObservedFreeSpace: true)
        }
        try auditStore.recordSession(snapshot())
        let hasTool = items.contains { $0.actionKind.isToolCommand }
        var stop = false
        for (index, item) in items.enumerated() {
            do {
                guard !stop, !Task.isCancelled else { throw Failure.stopped }
                guard dryRun || mode == .moveToTrash else { throw Failure.permanentDisabled }
                guard !hasTool || items.count == 1 else { throw Failure.overlappingWorktreeSelection }
                if dryRun {
                    try validateCurrentTarget(item, allowedWorkspaceRoots: allowedWorkspaceRoots)
                    let size = item.uniqueBytes(seen: &seen)
                    observed += size
                    records[index] = record(item, bytes: size)
                } else {
                    switch item.actionKind {
                    case .toolCommand(let executable, let arguments, _):
                        guard allowIrreversibleToolTasks else { throw Failure.unconfirmedToolTask }
                        try validateCurrentTarget(item, allowedWorkspaceRoots: allowedWorkspaceRoots)
                        let measured = measurementPath(for: item)
                        let before = APFSBlockScanner.measureDirectory(at: measured).allocatedBytes
                        let probe = measured.deletingLastPathComponent()
                        let free = availableBytes(at: probe)
                        try validateCurrentTarget(item, allowedWorkspaceRoots: allowedWorkspaceRoots)
                        try CommandRunner.run(executable, arguments: arguments, timeout: 120)
                        let removed = max(0, before - APFSBlockScanner.measureDirectory(at: measured).allocatedBytes)
                        observed += freeSpaceGain(before: free, at: probe, upTo: removed)
                        records[index] = record(item, bytes: removed)
                    case .filesystem:
                        try validateCurrentTarget(item, allowedWorkspaceRoots: allowedWorkspaceRoots)
                        do {
                            let destination = try moveItemToTrash(at: item.path)
                            records[index] = record(item, bytes: item.uniqueBytes(seen: &seen), trash: destination)
                        } catch {
                            stop = true
                            throw error
                        }
                    }
                }
            } catch {
                records[index] = record(item, error: error.localizedDescription)
            }
            if !dryRun { try auditStore.updateSession(snapshot()) }
        }
        if dryRun { try auditStore.updateSession(snapshot()) }
        return snapshot()
    }

    private func validateCurrentTarget(_ item: CleanupItem, allowedWorkspaceRoots: [URL]) throws {
        let exclusions = PathExclusions(excludedPaths)
        guard !exclusions.overlaps(item.path) else { throw Failure.protectedItem }
        if item.category == .appFiles || item.appEvidence != nil {
            guard let evidence = item.appEvidence else { throw Failure.protectedItem }
            let scanner = AppFileScanner(home: safetyInspector.homeDirectory, excludedPaths: excludedPaths,
                                         protectedRoots: allowedWorkspaceRoots, minimumDays: evidence.minimumDays,
                                         lookup: appLookup)
            try scanner.revalidate(item)
            return
        }
        try safetyInspector.validateDeletionItem(item, allowedWorkspaceRoots: allowedWorkspaceRoots).get()
        let currentIdentity = CleanupTargetIdentity.read(at: item.path)

        if item.worktree?.isPrunable == true {
            guard exclusions.isEmpty, let main = item.worktree?.mainRepoPath,
                  GitWorktreeInspector.canPrune(item.path, from: URL(fileURLWithPath: main)),
                  item.targetIdentity == nil, currentIdentity == nil,
                  !FileManager.default.fileExists(atPath: item.path.path) else {
                throw SafetyValidationError.targetChanged(item.path.path)
            }
            return
        }

        guard let currentIdentity, currentIdentity == item.targetIdentity else {
            throw SafetyValidationError.targetChanged(item.path.path)
        }

        if item.category == .projectArtifacts && !item.actionKind.isToolCommand,
           let error = SafetyInspector.projectArtifactTreeError(for: item.path) { throw error }
        guard item.isSelectable else { throw Failure.protectedItem }
        if item.category == .projectArtifacts && !item.actionKind.isToolCommand {
            let project = item.path.deletingLastPathComponent()
            let repo = SafetyInspector.findEnclosingGitRoot(startingAt: project, stopAt: safetyInspector.homeDirectory)
            guard SafetyInspector.matchingProjectRule(forFolderNamed: item.path.lastPathComponent,
                    inParent: project)?.id == item.ruleId,
                  !SafetyInspector.detectActiveLockFiles(projectDirectory: project, artifactURL: item.path,
                                                        gitRoot: repo, now: Date()),
                  SafetyInspector.hasNoTrackedContents(item.path) else { throw Failure.unsafeWorktreeArtifact }
            if let worktree = item.containingWorktreePath {
                guard GitWorktreeInspector.canCleanArtifact(item.path, in: worktree) else { throw Failure.unsafeWorktreeArtifact }
            } else if let repo {
                try validateActivity(repo)
            } else if item.protection.isGitRepo {
                throw Failure.protectedItem
            }
        } else if item.ruleId == "git.gc", let repo = item.projectRootPath {
            try validateActivity(repo)
        }

        if item.ruleId == "xcode.unavailable_simulators" {
            guard exclusions.isEmpty,
                  let current = APFSBlockScanner.discoverUnavailableSimulatorsItem(
                    homeDirectory: safetyInspector.homeDirectory,
                    activeShieldWindowDays: safetyInspector.activeShieldWindowDays, now: Date()),
                  current.actionKind == item.actionKind, current.path == item.path else {
                throw SafetyValidationError.targetChanged(item.path.path)
            }
        }

        if !item.actionKind.isToolCommand || item.inspection != nil {
            guard let original = item.inspection, original.complete,
                  APFSBlockScanner.measureDirectory(at: item.path).inspection == original else {
                throw SafetyValidationError.targetChanged(item.path.path)
            }
            try safetyInspector.validateDeletionItem(item, allowedWorkspaceRoots: allowedWorkspaceRoots).get()
            guard CleanupTargetIdentity.read(at: item.path) == currentIdentity else {
                throw SafetyValidationError.targetChanged(item.path.path)
            }
        }

        if let worktree = item.worktree {
            let mainRepo = URL(fileURLWithPath: worktree.mainRepoPath, isDirectory: true)
            guard APFSBlockScanner.measureDirectory(at: item.path).inspection.complete,
                  GitWorktreeInspector.canRemove(item.path, from: mainRepo) else {
                throw Failure.unsafeWorktree
            }
            try safetyInspector.validateDeletionItem(item, allowedWorkspaceRoots: allowedWorkspaceRoots).get()
            guard CleanupTargetIdentity.read(at: item.path) == currentIdentity else {
                throw SafetyValidationError.targetChanged(item.path.path)
            }
        }
    }

    private func validateActivity(_ root: URL) throws {
        let state = GitInspectionCache.computeGitState(at: root, runGitProcess: true)
        guard state.isGitRepo, !state.hasUncommittedChanges,
              let last = state.latestGitTimestamp,
              Date().timeIntervalSince(last) >= Double(safetyInspector.activeShieldWindowDays) * 86_400,
              !FileManager.default.fileExists(atPath: root.appendingPathComponent(".git/index.lock").path)
        else { throw Failure.protectedItem }
    }

    private func measurementPath(for item: CleanupItem) -> URL {
        if let worktree = item.worktree, worktree.isPrunable {
            return URL(fileURLWithPath: worktree.mainRepoPath).appendingPathComponent(".git/worktrees")
        }
        return item.path
    }

    private func availableBytes(at url: URL) -> Int64? {
        var info = statfs()
        guard statfs(url.path, &info) == 0 else { return nil }
        return Int64(clamping: info.f_bavail * UInt64(info.f_bsize))
    }

    private func freeSpaceGain(before: Int64?, at url: URL, upTo removed: Int64) -> Int64 {
        guard removed > 0, let before, let after = availableBytes(at: url) else { return 0 }
        return min(removed, max(0, after - before))
    }

    private enum Failure: LocalizedError {
        case stopped, permanentDisabled, protectedItem, unknownDestination
        case unconfirmedToolTask
        case unsafeWorktree
        case unsafeWorktreeArtifact
        case overlappingWorktreeSelection

        var errorDescription: String? {
            switch self {
            case .unknownDestination: return "macOS did not report the new path. Check Trash in Finder before continuing."
            case .stopped: return "Skipped because the operation stopped."
            case .protectedItem: return "Protected or recently changed. Scan again to check its status."
            case .permanentDisabled: return "Permanent deletion is disabled. Use Trash."
            case .unconfirmedToolTask:
                return "Running irreversible tool tasks requires explicit confirmation."
            case .unsafeWorktree:
                return "The worktree must be merged, unlocked, and free of modified, untracked, or ignored files."
            case .unsafeWorktreeArtifact:
                return "The folder must match a build rule and contain no Git-tracked files. Rescan to review it."
            case .overlappingWorktreeSelection:
                return "Run one tool at a time, separately from Trash moves."
            }
        }
    }

    @discardableResult
    public func undoSession(_ session: CleanupSessionRecord, only itemID: String? = nil) throws -> CleanupSessionRecord {
        let fm = FileManager.default
        var updated = try auditStore.readSessions().first { $0.id == session.id } ?? session
        guard !updated.wasDryRun else { return updated }
        for index in updated.items.indices {
            let record = updated.items[index]
            guard !record.isRestored, record.trashedPath != nil, itemID == nil || itemID == record.id,
                  let trashed = record.existingTrashURL else { continue }
            let original = URL(fileURLWithPath: record.originalPath).standardizedFileURL
            do {
                guard !safetyInspector.isForbiddenPath(original),
                      SafetyInspector.pathComponentError(for: original) == nil,
                      SafetyInspector.pathComponentError(for: trashed) == nil,
                      !fm.fileExists(atPath: original.path) else {
                    updated.items[index].restoreIssue = "Original path occupied or protected. Both copies were kept."
                    try auditStore.updateSession(updated)
                    continue
                }
                updated.items[index].restoreIssue = "Restore interrupted. Check both locations."
                try auditStore.updateSession(updated)
                try fm.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard record.existingTrashURL == trashed, SafetyInspector.pathComponentError(for: original) == nil
                else { throw SafetyValidationError.targetChanged(original.path) }
                try fm.moveItem(at: trashed, to: original)
                updated.items[index].isRestored = true
                updated.items[index].restoreIssue = nil
            } catch {
                updated.items[index].restoreIssue = error.localizedDescription
            }
            try auditStore.updateSession(updated)
        }
        return updated
    }

    private func moveItemToTrash(at sourceURL: URL) throws -> URL {
        let fm = FileManager.default
        if let customTrashDirectory {
            try fm.createDirectory(at: customTrashDirectory, withIntermediateDirectories: true)
            let uniqueName = "\(UUID().uuidString.prefix(8))-\(sourceURL.lastPathComponent)"
            let destURL = customTrashDirectory.appendingPathComponent(uniqueName).standardizedFileURL
            try fm.moveItem(at: sourceURL, to: destURL)
            return destURL
        }

        var resultingNSURL: NSURL?
        try fm.trashItem(at: sourceURL, resultingItemURL: &resultingNSURL)
        guard let destination = (resultingNSURL as URL?)?.standardizedFileURL else {
            throw Failure.unknownDestination
        }
        return destination
    }
}
