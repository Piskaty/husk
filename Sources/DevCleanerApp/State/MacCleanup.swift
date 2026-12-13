import AppKit
import DevCleanerCore
import Observation

enum InstalledApps {
    // Ask Launch Services for all available copies. Never walk /Applications.
    static func presence(_ id: String) -> AppPresence {
        let workspace = NSWorkspace.shared
        let key = id.lowercased()
        if workspace.runningApplications.contains(where: {
            let identifier = $0.bundleIdentifier?.lowercased() ?? ""
            return identifier == key || identifier.hasPrefix(key + ".")
        }) { return .running }

        let copies = workspace.urlsForApplications(withBundleIdentifier: id)
        let defaults = UserDefaults.standard
        let locationKey = "Husk.ExternalCopy." + id
        if copies.contains(where: { $0.path.hasPrefix("/Volumes/") }) {
            defaults.set(true, forKey: locationKey)
            return .uncertain
        }
        guard copies.count <= 1 else { return .uncertain }
        if let url = copies.first {
            guard !url.path.contains("/.Trash/"), url.isFileURL,
                  !url.path.contains("/AppTranslocation/"),
                  FileManager.default.fileExists(atPath: url.path),
                  Bundle(url: url)?.bundleIdentifier?.lowercased() == key else { return .uncertain }
            return .installed
        }
        return defaults.bool(forKey: locationKey) ? .uncertain : .notFound
    }

    @MainActor static func icon(_ id: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

struct AppOwner: Identifiable {
    let id: String
    let name: String
    let items: [CleanupItem]
    var bytes: Int64 { CleanupItem.total(items) }

    static func group(_ items: [CleanupItem]) -> [Self] {
        Dictionary(grouping: items, by: { $0.appEvidence?.bundleID ?? $0.id })
            .map { Self(id: $0.key, name: $0.value[0].projectName, items: $0.value) }
            .sorted { $0.bytes == $1.bytes ? $0.id < $1.id : $0.bytes > $1.bytes }
    }
}

@Observable @MainActor
final class MacCleanup {
    var report: AppFileReport?
    var group: AppFileGroup?
    var owners: Set<String>?
    private var drafts: [AppFileGroup: Set<String>] = [:]
    var selected = Set<String>()
    var stopped = false
    var limitedToLeftovers = false
    var growth: [String: Int64] = [:]
    var query = ""
    var showSearch = false

    func items(_ type: AppFileGroup) -> [CleanupItem] {
        report?.items.filter { $0.appEvidence?.group == type } ?? []
    }

    var reviewing: [CleanupItem] {
        guard let group else { return [] }
        return items(group).filter { owners?.contains($0.appEvidence?.bundleID ?? "") ?? true }
    }

    var targets: [CleanupItem] {
        reviewing.filter { selected.contains($0.id) && $0.isSelectable }
    }

    func review(_ type: AppFileGroup, owner: String? = nil, owners: Set<String>? = nil) {
        group = type
        self.owners = owner.map { Set([$0]) } ?? owners
        if drafts[type] == nil {
            drafts[type] = type == .suggested ? Set(items(type).filter { $0.isEligibleForSafeSweep() }.map(\.id)) : []
        }
        selected = (drafts[type] ?? []).intersection(reviewing.map(\.id))
    }

    func back() {
        if let group {
            var draft = drafts[group] ?? []
            draft.subtract(reviewing.map(\.id))
            drafts[group] = draft.union(selected)
        }
        group = nil
        owners = nil
        selected.removeAll()
    }

    func reset() {
        back()
        drafts.removeAll()
        query = ""
        showSearch = false
    }
}
