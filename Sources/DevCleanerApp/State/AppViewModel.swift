import SwiftUI
import AppKit
import Observation
import ServiceManagement
import DevCleanerCore

public enum SidebarDestination: Hashable, Identifiable {
    case cleanup
    case leftovers
    case allJunk

    var isDeveloper: Bool {
        switch self {
        case .cleanup, .leftovers, .auditHistory, .settings, .changelog: false
        default: true
        }
    }

    case safeSweep
    case category(CleanupCategory)
    case worktrees
    case dormantClones
    case toolCleaners
    case shieldedProjects
    case tier(SafetyTier)
    case auditHistory
    case scanChanges
    case dockerStorage
    case changelog
    case settings

    public var id: String {
        switch self {
        case .cleanup: return "cleanup"
        case .leftovers: return "leftovers"
        case .allJunk: return "all_junk"
        case .safeSweep: return "safe_sweep"
        case .category(let cat): return "cat_\(cat.rawValue)"
        case .worktrees: return "worktrees"
        case .dormantClones: return "dormant_clones"
        case .toolCleaners: return "tool_cleaners"
        case .shieldedProjects: return "shielded_projects"
        case .tier(let tier): return "tier_\(tier.rawValue)"
        case .auditHistory: return "audit_history"
        case .scanChanges: return "scan_changes"
        case .dockerStorage: return "docker_storage"
        case .changelog: return "changelog"
        case .settings: return "settings"
        }
    }

    public var title: String {
        switch self {
        case .cleanup: return "Cleanup"
        case .leftovers: return "App Leftovers"
        case .allJunk: return "Developer"
        case .safeSweep: return "Safe Sweep"
        case .category(let cat): return cat.title
        case .worktrees: return "Worktrees"
        case .dormantClones: return "Dormant Clones"
        case .toolCleaners: return "Tool Tasks"
        case .shieldedProjects: return "Protected"
        case .tier(let tier): return tier.shortLabel
        case .auditHistory: return "History"
        case .scanChanges: return "Since Last Scan"
        case .dockerStorage: return "Docker Storage"
        case .changelog: return "Changelog"
        case .settings: return "Settings"
        }
    }

    public var subtitle: String {
        switch self {
        case .cleanup: return "App caches and archived logs"
        case .leftovers: return "Files from apps no longer found"
        case .allJunk: return "Build folders and developer caches"
        case .safeSweep: return "Rebuildable files in inactive projects"
        case .category(let cat): return cat.subtitle
        case .worktrees: return "Linked git worktrees inspected for merged status, uncommitted changes, and locks"
        case .dormantClones: return "Read-only git clones (0 local commits) and repos untouched for 120+ days"
        case .toolCleaners: return "Native CLI subcommands: git gc packfiles, simctl unavailable devices, brew cleanup"
        case .shieldedProjects: return "Protected due to recent activity, dirty git tree, or active lock"
        case .tier(let tier): return tier.explanation
        case .auditHistory: return "Past cleanup sessions with 1-click restore from Trash and rebuild scripts"
        case .scanChanges: return "Projects and folders that grew between your last two scans"
        case .dockerStorage: return "Storage usage reported by your local Docker engine"
        case .changelog: return "Changes in every Husk release"
        case .settings: return "Scan scope, exclusions, developer tools and updates"
        }
    }

    public var systemImage: String {
        switch self {
        case .cleanup: return "sparkles"
        case .leftovers: return "shippingbox"
        case .allJunk: return "chevron.left.forwardslash.chevron.right"
        case .safeSweep: return "sparkles"
        case .category(let cat): return cat.systemImage
        case .worktrees: return "arrow.triangle.branch"
        case .dormantClones: return "moon.zzz"
        case .toolCleaners: return "terminal"
        case .shieldedProjects: return "shield"
        case .tier(let tier): return tier.badgeIcon
        case .auditHistory: return "clock.arrow.circlepath"
        case .scanChanges: return "chart.line.uptrend.xyaxis"
        case .dockerStorage: return "shippingbox"
        case .changelog: return "list.bullet.rectangle"
        case .settings: return "gearshape"
        }
    }
}

public enum ArtifactSortOrder: String, CaseIterable, Identifiable {
    case sizeDescending = "Largest Size"
    case stalenessDescending = "Oldest / Stale First"
    case projectName = "Project Name"
    case safetyTier = "Safest Tier First"

    public var id: String { rawValue }
}

public struct StatusBannerState: Identifiable, Equatable {
    public let id = UUID()
    public let title: String
    public let subtitle: String
    public let isSuccess: Bool
    public let undoableSession: CleanupSessionRecord?
    public let availableUpdate: AppReleaseInfo?

    public init(
        title: String,
        subtitle: String,
        isSuccess: Bool,
        undoableSession: CleanupSessionRecord? = nil,
        availableUpdate: AppReleaseInfo? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.isSuccess = isSuccess
        self.undoableSession = undoableSession
        self.availableUpdate = availableUpdate
    }
}

@Observable
@MainActor
public final class AppViewModel {
    public var allScannedItems: [CleanupItem] = []
    public var selectedIDs: Set<String> = []
    let mac = MacCleanup()
    var receipt: CleanupSessionRecord?
    var checkingMac = false
    var developerScanned = false
    var skippedFolders = Set<String>()
    var diskChecked = Date()
    var showAbout = false
    var focusSearch = 0
    var historyIssue: String?
    var developerEnabled = false {
        didSet {
            UserDefaults.standard.set(developerEnabled, forKey: "Husk.Developer")
            if !developerEnabled {
                if sidebarDestination.isDeveloper { sidebarDestination = .cleanup }
                allScannedItems.removeAll()
                developerScanned = false
                scanComparison = nil
            }
        }
    }
    var menuBarEnabled = false {
        didSet { UserDefaults.standard.set(menuBarEnabled, forKey: "Husk.MenuBar") }
    }
    var includeLogs = true {
        didSet {
            UserDefaults.standard.set(includeLogs, forKey: "Husk.Logs")
            invalidateResults()
        }
    }
    var keptApps: [String: String] = [:] {
        didSet {
            UserDefaults.standard.set(keptApps, forKey: "Husk.KeptApps")
            mac.reset()
            mac.report?.items.removeAll { keptApps[$0.appEvidence?.bundleID ?? ""] != nil }
        }
    }
    public var sidebarDestination: SidebarDestination = .cleanup {
        didSet {
            guard oldValue != sidebarDestination else { return }
            if isScanning && (checkingMac || !sidebarDestination.isDeveloper || sidebarDestination == .dockerStorage) { stopScan() }
            mac.reset()
            selectedEcosystem = nil
            selectedStalenessBucket = nil
            searchText = ""
            clearSelection()
            statusBanner = nil
            receipt = nil
            if sidebarDestination == .leftovers { openSingleLeftover() }
        }
    }
    public var selectedEcosystem: Ecosystem? = nil { didSet { clearSelection() } }
    public var selectedStalenessBucket: StalenessBucket? = nil { didSet { clearSelection() } }
    public var searchText: String = "" { didSet { clearSelection() } }
    public var sortOrder: ArtifactSortOrder = .sizeDescending

    // Persisted Preferences
    public var workspaceRoots: [URL] = []
    public var ignoredPaths: [String] = [] {
        didSet {
            UserDefaults.standard.set(ignoredPaths, forKey: Keys.ignoredPaths)
            invalidateResults()
        }
    }
    public var includeGlobalCaches: Bool = true {
        didSet {
            UserDefaults.standard.set(includeGlobalCaches, forKey: Keys.includeGlobalCaches)
            invalidateResults()
        }
    }
    public var maxWorkspaceDepth: Int = 6 {
        didSet {
            UserDefaults.standard.set(maxWorkspaceDepth, forKey: Keys.maxWorkspaceDepth)
            invalidateResults()
        }
    }
    public var activeShieldWindowDays: Int = 7 {
        didSet {
            UserDefaults.standard.set(activeShieldWindowDays, forKey: Keys.activeShieldWindowDays)
            invalidateResults()
        }
    }
    public var safeSweepMinimumStaleDays: Int = 30 {
        didSet {
            UserDefaults.standard.set(safeSweepMinimumStaleDays, forKey: Keys.safeSweepMinimumStaleDays)
            invalidateResults()
        }
    }
    public var gitGCMinimumMB: Int = 60 {
        didSet {
            UserDefaults.standard.set(gitGCMinimumMB, forKey: Keys.gitGCMinimumMB)
            invalidateResults()
        }
    }
    public var lowDiskWarningThresholdGB: Double = 35.0 {
        didSet { UserDefaults.standard.set(lowDiskWarningThresholdGB, forKey: Keys.lowDiskWarningThresholdGB) }
    }
    public let deletionMode: DeletionMode = .moveToTrash
    public var updateSource: String = UpdateService.defaultGitHubRepo {
        didSet { UserDefaults.standard.set(updateSource, forKey: Keys.updateSource) }
    }
    public var autoCheckForUpdates: Bool = true {
        didSet { UserDefaults.standard.set(autoCheckForUpdates, forKey: Keys.autoCheckForUpdates) }
    }

    public var launchAtLoginEnabled: Bool = false
    public var updateStatus: UpdateCheckStatus = .idle
    public var updateInstallPhase: UpdateInstallPhase = .idle
    public var diskSpace: DiskSpaceSnapshot = DiskSpaceSnapshot.current()

    public var isScanning: Bool = false
    public var scanProgressText: String = "Ready to scan"
    public var discoveredDuringScanCount: Int = 0
    public var discoveredDuringScanBytes: Int64 = 0
    public var lastScanDurationSeconds: Double? = nil

    public var isShowingCommandPalette: Bool = false
    public private(set) var isCleaning = false
    public var isShowingDryRunPreview: Bool = false
    public private(set) var changelog: [ChangelogRelease] = []
    public private(set) var whatsNew: [ChangelogRelease] = []
    public var isShowingWhatsNew = false
    public var activeDryRunManifest: DryRunManifest? = nil
    public var auditSessions: [CleanupSessionRecord] = []
    public private(set) var scanComparison: ScanComparison?
    public private(set) var scanComparisonError: String?
    public var statusBanner: StatusBannerState? = nil

    private let scanner = APFSBlockScanner()
    private let auditStore = AuditLogStore()
    private let scanHistory = ScanHistoryStore(storageDirectory: AuditLogStore().storageDirectory.deletingLastPathComponent())
    private let updateService = UpdateService()
    private var scanTask: Task<Void, Never>? = nil

    private enum Keys {
        static let savedRoots = "Husk.WorkspaceRoots.v1"
        static let ignoredPaths = "Husk.IgnoredPaths.v1"
        static let includeGlobalCaches = "Husk.IncludeGlobalCaches.v1"
        static let maxWorkspaceDepth = "Husk.MaxWorkspaceDepth.v1"
        static let activeShieldWindowDays = "Husk.ActiveShieldWindowDays.v1"
        static let safeSweepMinimumStaleDays = "Husk.SafeSweepMinimumStaleDays.v1"
        static let gitGCMinimumMB = "Husk.GitGCMinimumMB.v1"
        static let lowDiskWarningThresholdGB = "Husk.LowDiskWarningThresholdGB.v1"
        static let deletionMode = "Husk.DeletionMode.v1"
        static let updateSource = "Husk.UpdateSource.v1"
        static let autoCheckForUpdates = "Husk.AutoCheckForUpdates.v1"
        static let lastLaunchedVersion = "Husk.LastLaunchedVersion.v1"
    }

    public init() {
        let defaults = UserDefaults.standard
        self.workspaceRoots = Self.loadPersistedWorkspaceRoots()
        self.ignoredPaths = defaults.stringArray(forKey: Keys.ignoredPaths) ?? []
        if defaults.object(forKey: Keys.includeGlobalCaches) != nil {
            self.includeGlobalCaches = defaults.bool(forKey: Keys.includeGlobalCaches)
        }
        if let depth = defaults.object(forKey: Keys.maxWorkspaceDepth) as? Int, depth >= 2 {
            self.maxWorkspaceDepth = depth
        }
        if let shield = defaults.object(forKey: Keys.activeShieldWindowDays) as? Int, shield >= 1 {
            self.activeShieldWindowDays = shield
        }
        if let sweep = defaults.object(forKey: Keys.safeSweepMinimumStaleDays) as? Int, sweep >= 1 {
            self.safeSweepMinimumStaleDays = sweep
        }
        if let gc = defaults.object(forKey: Keys.gitGCMinimumMB) as? Int, gc >= 10 {
            self.gitGCMinimumMB = gc
        }
        if let ld = defaults.object(forKey: Keys.lowDiskWarningThresholdGB) as? Double, ld > 0 {
            self.lowDiskWarningThresholdGB = ld
        }
        let upgrading = defaults.string(forKey: Keys.lastLaunchedVersion)?.hasPrefix("1.") == true ||
            defaults.object(forKey: Keys.savedRoots) != nil || defaults.object(forKey: Keys.deletionMode) != nil
        self.developerEnabled = defaults.object(forKey: "Husk.Developer") as? Bool ?? upgrading
        self.menuBarEnabled = defaults.object(forKey: "Husk.MenuBar") as? Bool ?? upgrading
        self.includeLogs = defaults.object(forKey: "Husk.Logs") as? Bool ?? true
        self.keptApps = defaults.dictionary(forKey: "Husk.KeptApps") as? [String: String] ?? [:]
        defaults.set(developerEnabled, forKey: "Husk.Developer")
        defaults.set(menuBarEnabled, forKey: "Husk.MenuBar")
        defaults.removeObject(forKey: Keys.deletionMode)
        if let src = defaults.string(forKey: Keys.updateSource), !src.isEmpty {
            self.updateSource = src
        }
        if defaults.object(forKey: Keys.autoCheckForUpdates) != nil {
            self.autoCheckForUpdates = defaults.bool(forKey: Keys.autoCheckForUpdates)
        }

        self.launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
        reloadHistory()
        self.diskSpace = DiskSpaceSnapshot.current()
        loadChangelog(using: defaults)
    }

    private func loadChangelog(using defaults: UserDefaults) {
        let bundleURL = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md")
        #if DEBUG
        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CHANGELOG.md")
        let changelogURL = bundleURL ?? sourceURL
        #else
        guard let changelogURL = bundleURL else { return }
        #endif

        guard let markdown = try? String(contentsOf: changelogURL, encoding: .utf8),
              let current = SemanticVersion(string: UpdateService.currentAppVersion) else { return }
        changelog = ChangelogRelease.parse(markdown)
        let previous = defaults.string(forKey: Keys.lastLaunchedVersion).flatMap(SemanticVersion.init(string:))
        whatsNew = ChangelogRelease.whatsNew(in: changelog, current: current, previous: previous)
        isShowingWhatsNew = previous != nil && !whatsNew.isEmpty
        defaults.set(current.description, forKey: Keys.lastLaunchedVersion)
    }

    // MARK: - Computed Metrics

    /// Active items after filtering out any user-excluded paths.
    public var items: [CleanupItem] {
        guard !ignoredPaths.isEmpty else { return allScannedItems }
        return allScannedItems.filter { !isExcluded($0) }
    }

    private func isExcluded(_ item: CleanupItem) -> Bool {
        let path = item.path.standardizedFileURL.path
        let projectPath = item.projectRootPath?.standardizedFileURL.path
        return ignoredPaths.contains { ignored in
            path == ignored || path.hasPrefix(ignored + "/") || projectPath == ignored
        }
    }

    private var selectableItems: [CleanupItem] {
        items.flatMap { item in
            [item] + (item.worktreeArtifacts ?? []).filter { !isExcluded($0) }
        }
    }

    public func worktreeArtifacts(for worktree: CleanupItem) -> [CleanupItem] {
        (worktree.worktreeArtifacts ?? []).filter { !isExcluded($0) && matchesItemFilters($0) }
    }

    public func canAddWorktreeToScan(_ worktree: CleanupItem) -> Bool {
        guard worktree.worktree?.isPrunable == false,
              !SafetyInspector().isForbiddenPath(worktree.path) else { return false }
        let path = worktree.path.standardizedFileURL.path
        return !workspaceRoots.contains { root in
            let rootPath = root.standardizedFileURL.path
            return path == rootPath || path.hasPrefix(rootPath == "/" ? "/" : rootPath + "/")
        }
    }

    public var worktreeItems: [CleanupItem] {
        items.filter { $0.worktree != nil }
    }

    public var toolCommandItems: [CleanupItem] {
        items.filter { $0.actionKind.isToolCommand }
    }

    public var selectedItems: [CleanupItem] {
        guard !selectedIDs.isEmpty else { return [] }
        return selectableItems.filter { selectedIDs.contains($0.id) }
    }

    public var selectedTotalBytes: Int64 {
        CleanupItem.total(selectedItems)
    }

    public var formattedSelectedBytes: String {
        ByteFormatting.string(from: selectedTotalBytes)
    }

    public var isLowDiskSpace: Bool {
        guard diskSpace.freeBytes > 0 else { return false }
        let freeGB = Double(diskSpace.freeBytes) / 1_000_000_000.0
        return freeGB < lowDiskWarningThresholdGB
    }

    public var filteredItems: [CleanupItem] {
        var result = items

        switch sidebarDestination {
        case .allJunk:
            result.removeAll { $0.actionKind.isToolCommand }
        case .cleanup, .leftovers:
            return []
        case .safeSweep:
            result = result.filter { $0.isEligibleForSafeSweep(minimumStaleDays: safeSweepMinimumStaleDays) }
        case .category(let category):
            result = result.filter { $0.category == category && !$0.actionKind.isToolCommand }
        case .worktrees:
            result = result.filter { $0.worktree != nil }
        case .dormantClones:
            result = result.filter { $0.protection.isDormantOrOrphaned && $0.category == .projectArtifacts }
        case .toolCleaners:
            result = result.filter { $0.actionKind.isToolCommand }
        case .shieldedProjects:
            result = result.filter { !$0.isSelectable }
        case .tier(let tier):
            result = result.filter { $0.effectiveSafetyTier == tier }
        case .auditHistory, .scanChanges, .dockerStorage, .changelog, .settings:
            break
        }

        if sidebarDestination != .toolCleaners && sidebarDestination != .worktrees {
            result.removeAll { $0.actionKind.isToolCommand }
        }
        result = result.filter {
            matchesItemFilters($0) || (sidebarDestination == .worktrees && !worktreeArtifacts(for: $0).isEmpty)
        }

        switch sortOrder {
        case .sizeDescending:
            result.sort { $0.allocatedSizeBytes > $1.allocatedSizeBytes }
        case .stalenessDescending:
            result.sort {
                if $0.stalenessDays != $1.stalenessDays {
                    return $0.stalenessDays > $1.stalenessDays
                }
                return $0.allocatedSizeBytes > $1.allocatedSizeBytes
            }
        case .projectName:
            result.sort {
                $0.projectName.localizedCaseInsensitiveCompare($1.projectName) == .orderedAscending
            }
        case .safetyTier:
            result.sort {
                if $0.effectiveSafetyTier != $1.effectiveSafetyTier {
                    return $0.effectiveSafetyTier < $1.effectiveSafetyTier
                }
                return $0.allocatedSizeBytes > $1.allocatedSizeBytes
            }
        }

        return result
    }

    private func matchesItemFilters(_ item: CleanupItem) -> Bool {
        if let selectedEcosystem, selectedEcosystem != item.ecosystem { return false }
        if let selectedStalenessBucket, selectedStalenessBucket != item.stalenessBucket { return false }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        return [item.projectName, item.title, item.displayPath, item.ecosystem.title, item.category.title]
            .contains { $0.localizedCaseInsensitiveContains(query) }
    }

    // MARK: - Scanning & Exclusions

    public func refreshDiskSpace() {
        diskSpace = DiskSpaceSnapshot.current()
        diskChecked = Date()
    }

    private var scanID = UUID()

    func stopScan() {
        scanTask?.cancel()
        scanID = UUID()
        isScanning = false
        if checkingMac { mac.stopped = true }
        checkingMac = false
        scanProgressText = "Scan stopped"
    }

    func invalidateResults() {
        if isScanning { stopScan() }
        clearSelection()
        mac.reset()
        mac.report = nil
        mac.stopped = false
        allScannedItems = []
        developerScanned = false
        scanComparison = nil
    }

    func openSingleLeftover() {
        let owners = AppOwner.group(mac.items(.leftovers))
        if owners.count == 1 { mac.review(.leftovers, owner: owners[0].id) }
    }

    func scanCurrent() {
        guard !isScanning, !isCleaning, !isShowingDryRunPreview, !updateInstallPhase.isInProgress else { return }
        if sidebarDestination.isDeveloper {
            if sidebarDestination == .dockerStorage { sidebarDestination = .allJunk }
            startScan()
            return
        }
        if sidebarDestination != .leftovers { sidebarDestination = .cleanup }
        let focused = sidebarDestination == .leftovers
        mac.reset()
        mac.report = nil
        mac.stopped = false
        mac.limitedToLeftovers = focused
        mac.growth = [:]
        receipt = nil
        statusBanner = nil
        checkingMac = true
        isScanning = true
        refreshDiskSpace()
        scanProgressText = "Checking supported locations…"
        let id = UUID()
        scanID = id
        let logScope = includeLogs
        let kept = Set(keptApps.keys)
        let exclusions = ignoredPaths
        let scanner = AppFileScanner(excludedPaths: exclusions, protectedRoots: workspaceRoots,
                                     lookup: { InstalledApps.presence($0) })
        let config = ScanConfiguration(workspaceRoots: workspaceRoots, includeGlobalCaches: logScope)
        let start = Date()
        scanTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { [weak self] in
                scanner.scan(includeLogs: logScope, leftoversOnly: focused, keptApps: kept) { [weak self] name in
                    Task { @MainActor [weak self] in
                        guard let self, self.scanID == id, self.isScanning else { return }
                        self.scanProgressText = name
                    }
                }
            }
            let report = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard let self, !Task.isCancelled, self.scanID == id else { return }
            if report.skipped.isEmpty {
                let snapshot = ScanSnapshot(scope: .init(configuration: config,
                    excludedPaths: exclusions + Array(kept), provider: focused ? "leftovers-v1" : "apps-v1"),
                    startedAt: start, items: report.items)
                let comparison = try? await self.scanHistory.record(snapshot)
                guard !Task.isCancelled, self.scanID == id else { return }
                self.mac.growth = Dictionary(uniqueKeysWithValues:
                    (comparison?.growingProjects ?? []).map { ($0.id, $0.bytesAdded) })
            }
            self.mac.report = report
            if self.sidebarDestination == .leftovers { self.openSingleLeftover() }
            self.checkingMac = false
            self.isScanning = false
            self.refreshDiskSpace()
        }
    }

    func keep(_ item: CleanupItem) {
        guard let id = item.appEvidence?.bundleID else { return }
        keptApps[id] = item.projectName
        statusBanner = .init(title: "Keeping \(item.projectName)", subtitle: "Manage exclusions in Settings.", isSuccess: true)
    }

    func moveReviewedFiles() {
        guard !mac.targets.isEmpty, !isScanning, !isCleaning, historyIssue == nil,
              sidebarDestination == .cleanup || sidebarDestination == .leftovers else { return }
        activeDryRunManifest = DryRunManifest(items: mac.targets, mode: .moveToTrash)
        executeConfirmedCleanup()
    }

    public func startScan() {
        guard developerEnabled, !isCleaning, !isShowingDryRunPreview, !updateInstallPhase.isInProgress else { return }
        scanTask?.cancel()
        let id = UUID()
        scanID = id
        checkingMac = false
        clearSelection()
        allScannedItems = []
        developerScanned = false
        skippedFolders.removeAll()
        isScanning = true
        refreshDiskSpace()
        scanProgressText = "Scanning workspaces & caches…"
        discoveredDuringScanCount = 0
        discoveredDuringScanBytes = 0

        let config = ScanConfiguration(
            workspaceRoots: workspaceRoots,
            includeGlobalCaches: includeGlobalCaches,
            maxWorkspaceDepth: maxWorkspaceDepth,
            activeShieldWindowDays: activeShieldWindowDays,
            gitGCMinimumBytes: Int64(gitGCMinimumMB) * 1024 * 1024,
            excludedPaths: ignoredPaths
        )
        let startedAt = Date()

        scanTask = Task { [weak self] in
            guard let self else { return }
            let scannedItems = await scanner.scan(configuration: config, onSkip: { [weak self] path in
                Task { @MainActor [weak self] in
                    if self?.scanID == id { self?.skippedFolders.insert(path) }
                }
            }, onProgress: { [weak self] progress in
                guard progress.discoveredCount < 10 || progress.discoveredCount.isMultiple(of: 10) else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.isScanning, self.scanID == id else { return }
                    self.scanProgressText = progress.currentPath
                    self.discoveredDuringScanCount = progress.discoveredCount
                    self.discoveredDuringScanBytes = progress.totalAllocatedBytes
                }
            })

            guard !Task.isCancelled else { return }
            let elapsed = Date().timeIntervalSince(startedAt)
            let snapshot = ScanSnapshot(
                scope: .init(configuration: config, excludedPaths: self.ignoredPaths),
                startedAt: startedAt,
                items: scannedItems.filter { !self.isExcluded($0) }
            )
            do {
                let comparison = self.skippedFolders.isEmpty ? try await self.scanHistory.record(snapshot) : nil
                guard !Task.isCancelled else { return }
                self.scanComparison = comparison
                self.scanComparisonError = nil
            } catch {
                guard !Task.isCancelled else { return }
                self.scanComparison = nil
                self.scanComparisonError = "The scan comparison could not be saved."
            }
            self.developerScanned = true
            self.allScannedItems = scannedItems
            let validIDs = Set(self.selectableItems.map(\.id))
            self.selectedIDs = self.selectedIDs.intersection(validIDs)
            self.isScanning = false
            self.lastScanDurationSeconds = elapsed
            self.refreshDiskSpace()
            self.scanProgressText = "\(self.items.count) items · \(self.diskSpace.formattedFree) free on Mac"
        }
    }

    public func ignoreItem(_ item: CleanupItem) {
        let targetPath = (item.projectRootPath ?? item.path).standardizedFileURL.path
        if !ignoredPaths.contains(targetPath) {
            ignoredPaths.append(targetPath)
        }
        selectedIDs.remove(item.id)
        statusBanner = StatusBannerState(
            title: "Excluded \(item.projectName)",
            subtitle: "Manage excluded paths anytime in Settings.",
            isSuccess: true,
            undoableSession: nil
        )
    }

    public func removeIgnoredPath(_ path: String) {
        ignoredPaths.removeAll { $0 == path }
    }

    public func promptToAddIgnoredPath() {
        let panel = NSOpenPanel()
        panel.title = "Exclude Project or Cache Folder"
        panel.message = "Husk will never flag or clean anything inside an excluded folder."
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Exclude Folder"

        if panel.runModal() == .OK {
            for url in panel.urls {
                let path = url.standardizedFileURL.path
                if !ignoredPaths.contains(path) {
                    ignoredPaths.append(path)
                }
            }
        }
    }

    // MARK: - Launch at Login & Updates

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
        } catch {
            launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
            statusBanner = StatusBannerState(
                title: "Login Item Setting",
                subtitle: error.localizedDescription,
                isSuccess: false,
                undoableSession: nil
            )
        }
    }

    public func checkForUpdates(navigateToSettings: Bool = false) {
        if navigateToSettings {
            showAbout = true
            sidebarDestination = .settings
        }
        updateStatus = .checking
        let source = updateSource
        Task {
            let result = await updateService.checkForUpdates(source: source)
            self.updateStatus = result
            if case .updateAvailable(let release, _) = result, self.statusBanner == nil, !self.isCleaning {
                self.statusBanner = StatusBannerState(
                    title: "Husk \(release.version) is available",
                    subtitle: release.releaseNotes.isEmpty ? "Ready to install and relaunch in-place." : release.releaseNotes,
                    isSuccess: true,
                    undoableSession: nil,
                    availableUpdate: release
                )
            }
        }
    }

    public func installUpdateAndRelaunch(_ release: AppReleaseInfo) {
        guard !isCleaning, !updateInstallPhase.isInProgress else { return }
        guard release.canInstallInApp else {
            openReleasePage(release)
            return
        }
        updateInstallPhase = .downloading
        let service = updateService
        let targetBundle = UpdateService.resolveCurrentInstallBundleURL()

        Task { [weak self] in
            guard let self else { return }
            do {
                let staged = try await service.downloadAndStageUpdate(release: release) { [weak self] phase in
                    Task { @MainActor [weak self] in
                        self?.updateInstallPhase = phase
                    }
                }

                self.updateInstallPhase = .restarting
                try service.launchSelfReplaceAndRelaunch(
                    stagedAppURL: staged.stagedAppURL,
                    stagingRootURL: staged.stagingRootURL,
                    targetAppBundleURL: targetBundle
                )

                // Short yield so the UI shows "Installing & relaunching…" before quitting
                try? await Task.sleep(for: .milliseconds(250))
                NSApplication.shared.terminate(nil)
            } catch {
                self.updateInstallPhase = .failed(error.localizedDescription)
                self.statusBanner = StatusBannerState(
                    title: "Update Failed",
                    subtitle: error.localizedDescription,
                    isSuccess: false
                )
            }
        }
    }

    public func openReleasePage(_ release: AppReleaseInfo) {
        let url = [release.releasePageURL, release.downloadURL].compactMap { $0 }
            .first { $0.scheme?.lowercased() == "https" && $0.host != nil }
        if let url { NSWorkspace.shared.open(url) }
    }

    // MARK: - Selection & Execution

    public func toggleSelection(for item: CleanupItem) {
        guard item.isSelectable, !isScanning else { return }
        if item.actionKind.isToolCommand {
            selectedIDs = [item.id]
            openDryRunPreview()
            return
        }
        if selectedIDs.contains(item.id) {
            selectedIDs.remove(item.id)
        } else {
            selectItems([item], startingWith: selectedIDs)
        }
    }

    func selectItems(_ items: some Sequence<CleanupItem>, startingWith selection: Set<String>) {
        var updatedSelection = selection.subtracting(toolCommandItems.map(\.id))
        for item in items where item.isSelectable && !item.actionKind.isToolCommand {
            if let worktreePath = item.containingWorktreePath {
                if let parent = worktreeItems.first(where: { $0.path == worktreePath }) {
                    updatedSelection.remove(parent.id)
                }
            } else if let artifacts = item.worktreeArtifacts {
                updatedSelection.subtract(artifacts.map(\.id))
            }
            updatedSelection.insert(item.id)
        }
        selectedIDs = updatedSelection
    }

    public func applySafeSweepSelection(andPreview: Bool = false) {
        guard developerEnabled, sidebarDestination.isDeveloper, !isScanning else { return }
        let eligible = filteredItems.filter { $0.isEligibleForSafeSweep(minimumStaleDays: safeSweepMinimumStaleDays) }
        selectedIDs = Set(eligible.map(\.id))
        if andPreview && !eligible.isEmpty { openDryRunPreview() }
        if eligible.isEmpty {
            statusBanner = .init(title: "Nothing to sweep", subtitle: "No eligible build folders in this view.", isSuccess: true)
        }
    }

    public func selectVisibleSafeItems() {
        applySafeSweepSelection()
    }

    public func clearSelection() {
        selectedIDs.removeAll()
        activeDryRunManifest = nil
        isShowingDryRunPreview = false
    }

    public func openDryRunPreview() {
        let targets = selectedItems
        guard sidebarDestination.isDeveloper, !targets.isEmpty, historyIssue == nil, !isScanning, !isCleaning, !updateInstallPhase.isInProgress else { return }
        let executor = makeExecutor()
        activeDryRunManifest = executor.buildDryRunManifest(items: targets, mode: deletionMode)
        isShowingDryRunPreview = true
    }

    public func executeConfirmedCleanup(dryRunOnly: Bool = false, allowIrreversibleToolTasks: Bool = false) {
        guard let manifest = activeDryRunManifest, !manifest.items.isEmpty, historyIssue == nil,
              !isScanning,
              !isCleaning, !updateInstallPhase.isInProgress else { return }

        let isMac = manifest.items.first?.appEvidence != nil
        guard manifest.items == (isMac ? mac.targets : selectedItems) else { clearSelection(); return }
        let executor = makeExecutor()
        let roots = workspaceRoots
        isShowingDryRunPreview = false
        isCleaning = true
        scanTask?.cancel()
        isScanning = false
        statusBanner = nil

        Task {
            defer {
                isCleaning = false
                if !isMac && !dryRunOnly && sidebarDestination.isDeveloper && historyIssue == nil { startScan() }
            }
            do {
                let session = try await Task.detached(priority: .userInitiated) {
                    try executor.execute(
                        items: manifest.items,
                        mode: manifest.mode,
                        dryRun: dryRunOnly,
                        allowedWorkspaceRoots: roots,
                        allowIrreversibleToolTasks: allowIrreversibleToolTasks
                    )
                }.value
                reloadHistory()
                refreshDiskSpace()

                if isMac {
                    mac.report = nil
                    mac.reset()
                    receipt = session
                }
                let failures = session.items.filter { $0.errorDescription != nil }
                let successCount = session.items.count - failures.count
                if !dryRunOnly {
                    let cleanedPaths = Set(session.items.filter { $0.errorDescription == nil }.map(\.originalPath))
                    allScannedItems.removeAll { cleanedPaths.contains($0.path.path) }
                    selectedIDs.removeAll()
                }

                let subtitle = successCount == 0
                    ? failures.first?.errorDescription ?? "No items were processed."
                    : "\(successCount) item(s) · \(session.storageSummary)" +
                        (failures.isEmpty ? "" : " · \(failures.count) skipped. See History for details.")
                if isMac { return }
                statusBanner = StatusBannerState(
                    title: dryRunOnly ? "Dry-Run Logged" : (successCount > 0 ? "Cleanup Finished" : "Cleanup Blocked"),
                    subtitle: subtitle,
                    isSuccess: successCount > 0,
                    undoableSession: dryRunOnly ? nil : session
                )
            } catch {
                invalidateResults()
                reloadHistory()
                statusBanner = StatusBannerState(title: "Cleanup Error", subtitle: error.localizedDescription, isSuccess: false)
            }
        }
    }

    public func undoCleanupSession(_ session: CleanupSessionRecord, only itemID: String? = nil) {
        guard !isCleaning, !updateInstallPhase.isInProgress else { return }
        let executor = makeExecutor()
        isCleaning = true
        scanTask?.cancel()
        isScanning = false
        statusBanner = nil

        Task {
            defer {
                isCleaning = false
                receipt = nil
                invalidateResults()
                refreshDiskSpace()
            }
            do {
                let updated = try await Task.detached(priority: .userInitiated) {
                    try executor.undoSession(session, only: itemID)
                }.value
                reloadHistory()
                let restoredCount = updated.items.filter(\.isRestored).count - session.items.filter(\.isRestored).count
                statusBanner = StatusBannerState(
                    title: "Restored \(restoredCount) item(s)",
                    subtitle: restoredCount > 0 ? "Files returned from Trash." : "Check the Trash and original paths.",
                    isSuccess: restoredCount > 0
                )
            } catch {
                statusBanner = StatusBannerState(title: "Restore Failed", subtitle: error.localizedDescription, isSuccess: false)
            }
        }
    }

    private func reloadHistory() {
        do {
            auditSessions = try auditStore.readSessions()
            historyIssue = nil
        } catch {
            historyIssue = "History could not be read. The original log has been preserved. Cleanup is paused."
        }
    }

    // MARK: - Rebuild Commands & Clipboard

    public func copyRebuildCommand(for item: CleanupItem) {
        guard let cmd = item.rebuildCommand ?? item.actionKind.displayCommandString else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        statusBanner = StatusBannerState(
            title: "Copied Command",
            subtitle: cmd,
            isSuccess: true,
            undoableSession: nil
        )
    }

    public func copyRebuildScript(for session: CleanupSessionRecord) {
        guard let script = session.rebuildShellScript else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(script, forType: .string)
        statusBanner = StatusBannerState(
            title: "Copied Rebuild Script",
            subtitle: "Paste in Terminal to re-bootstrap dependencies for cleaned projects.",
            isSuccess: true,
            undoableSession: nil
        )
    }

    // MARK: - Workspace Management & OS Integration

    public func promptToAddWorkspaceRoot() {
        let panel = NSOpenPanel()
        panel.title = "Add Developer Workspace Folder"
        panel.message = "Choose a folder containing your projects (e.g. ~/Projects, ~/Code)."
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add Folder"

        if panel.runModal() == .OK {
            let previousCount = workspaceRoots.count
            for url in panel.urls {
                addWorkspaceRoot(url)
            }
            if sidebarDestination.isDeveloper && workspaceRoots.count > previousCount { startScan() }
        }
    }

    public func addWorkspaceRoot(_ url: URL) {
        let standardized = url.standardizedFileURL
        guard !SafetyInspector().isForbiddenPath(standardized), !SafetyInspector.isSymbolicLink(at: standardized) else {
            statusBanner = .init(title: "Protected folder", subtitle: "Choose a project folder outside personal and system locations.", isSuccess: false)
            return
        }
        guard !workspaceRoots.contains(standardized) else { return }
        invalidateResults()
        workspaceRoots.append(standardized)
        persistWorkspaceRoots()
    }

    public func removeWorkspaceRoot(_ url: URL) {
        let standardized = url.standardizedFileURL
        workspaceRoots.removeAll { $0.standardizedFileURL == standardized }
        persistWorkspaceRoots()
        invalidateResults()
        if sidebarDestination.isDeveloper { startScan() }
    }

    public func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func revealTrashItems(_ session: CleanupSessionRecord) {
        let urls = session.remainingTrash.urls
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }

    public func openInTerminal(_ url: URL) {
        let dirURL = url.hasDirectoryPath ? url : url.deletingLastPathComponent()
        if let terminalURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
            let config = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([dirURL], withApplicationAt: terminalURL, configuration: config)
        }
    }

    public func copyDryRunMarkdownToClipboard() {
        guard let manifest = activeDryRunManifest else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(manifest.toMarkdown(), forType: .string)
    }

    private func makeExecutor() -> CleanupExecutor {
        let inspector = SafetyInspector(activeShieldWindowDays: activeShieldWindowDays)
        return CleanupExecutor(safetyInspector: inspector, auditStore: auditStore, excludedPaths: ignoredPaths,
                               appLookup: { InstalledApps.presence($0) })
    }

    private func persistWorkspaceRoots() {
        let paths = workspaceRoots.map(\.path)
        UserDefaults.standard.set(paths, forKey: Keys.savedRoots)
    }

    private static func loadPersistedWorkspaceRoots() -> [URL] {
        let defaults = UserDefaults.standard
        if let saved = defaults.stringArray(forKey: Keys.savedRoots) {
            return saved.map { URL(fileURLWithPath: $0).standardizedFileURL }
        }
        return []
    }
}
