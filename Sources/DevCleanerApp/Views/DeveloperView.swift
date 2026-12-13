import SwiftUI
import DevCleanerCore

public struct DeveloperView: View {
    @Bindable var viewModel: AppViewModel
    @ViewState private var expandedWorktreeIDs = Set<String>()
    @ViewState private var activeArtifactID: String?
    @ViewState private var keyboardRange: KeyboardRange?
    @FocusState private var isArtifactListFocused: Bool

    private struct KeyboardRange {
        let anchorID: String
        let startingSelection: Set<String>
        var appliedSelection: Set<String>
    }

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    @FocusState private var searchFocused: Bool

    private var destinations: [SidebarDestination] {
        [.allJunk, .safeSweep] + CleanupCategory.allCases.filter { $0 != .appFiles }.map(SidebarDestination.category)
            + [.worktrees, .dormantClones, .shieldedProjects, .toolCleaners, .dockerStorage, .scanChanges]
    }

    private func segmentList(_ items: [CleanupItem]) -> [StorageSegment] {
        var seen = Set<String>()
        return CleanupCategory.allCases.compactMap { cat in
            let bytes = items.filter { $0.category == cat }.reduce(Int64.zero) { total, item in
                total + item.uniqueBytes(seen: &seen)
            }
            guard bytes > 0 else { return nil }
            return StorageSegment(id: cat.id, label: cat.title, bytes: bytes) {
                viewModel.sidebarDestination = .category(cat)
            }
        }
    }

    public var body: some View {
        let filtered = viewModel.filteredItems
        let grouped = Dictionary(grouping: filtered, by: \.projectName)
        var added = Set<String>()
        let ordered = viewModel.sidebarDestination == .allJunk
            ? filtered.filter { added.insert($0.projectName).inserted }.flatMap { grouped[$0.projectName] ?? [] } : filtered
        let visible = ordered.flatMap { item in
            if viewModel.sidebarDestination == .worktrees && expandedWorktreeIDs.contains(item.id) {
                return [item] + viewModel.worktreeArtifacts(for: item)
            }
            return [item]
        }
        let tools = viewModel.sidebarDestination == .toolCleaners || viewModel.sidebarDestination == .worktrees
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                PageTitle("Developer")
                Menu(viewModel.sidebarDestination == .allJunk ? "All files" : viewModel.sidebarDestination.title) {
                    ForEach(destinations) { page in
                        Button(page == .allJunk ? "All files" : page.title) { viewModel.sidebarDestination = page }
                    }
                }.fixedSize()
                Spacer()
                Button("Add Folder…", action: viewModel.promptToAddWorkspaceRoot).disabled(viewModel.isScanning)
                if viewModel.developerScanned { Button("Scan Again", action: viewModel.startScan) }
            }
            if viewModel.isScanning {
                ScanningView(model: viewModel)
            } else if !viewModel.developerScanned {
                VStack(spacing: 14) {
                    Image(systemName: "folder.badge.gearshape").font(.system(size: 50, weight: .light)).foregroundStyle(Color.huskInk)
                    Text(viewModel.scanProgressText == "Scan stopped" ? "Scan stopped" : "Find old build files")
                        .font(.title.weight(.semibold))
                    Text(scope).foregroundStyle(.secondary)
                    Button("Scan Developer Files", action: viewModel.startScan)
                        .buttonStyle(.borderedProminent).controlSize(.large).padding(.top, 6)
                        .disabled(!viewModel.includeGlobalCaches && viewModel.workspaceRoots.isEmpty)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                minimalFilterBar
                if !viewModel.skippedFolders.isEmpty {
                    DisclosureGroup("Couldn’t check \(viewModel.skippedFolders.count) locations") {
                        ScrollView { Text(viewModel.skippedFolders.sorted().joined(separator: "\n")).textSelection(.enabled) }.frame(maxHeight: 70)
                    }.foregroundStyle(.secondary)
                }
                if !tools && CleanupItem.total(filtered) > 0 {
                    StorageHeroCard(segments: segmentList(filtered),
                        caption: "\(ByteFormatting.string(from: CleanupItem.total(filtered))) in view · Includes protected files")
                } else if tools {
                    Text(viewModel.sidebarDestination == .worktrees
                         ? "Review whole checkouts separately. Expand a worktree to see eligible build folders."
                         : "Review one operation at a time. Commands cannot be undone.").foregroundStyle(.secondary)
                }
                if ordered.isEmpty {
                    VStack(spacing: 12) {
                        Text(viewModel.sidebarDestination == .safeSweep
                             ? "No rebuildable files idle for \(viewModel.safeSweepMinimumStaleDays) days or longer."
                             : "No matching files in this view.").foregroundStyle(.secondary)
                        Button("Show All Files") {
                            viewModel.searchText = ""
                            viewModel.selectedEcosystem = nil
                            viewModel.selectedStalenessBucket = nil
                            viewModel.sidebarDestination = .allJunk
                        }
                    }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    artifactListView(ordered, visibleItems: visible)
                }
                if !tools || !viewModel.selectedIDs.isEmpty {
                    Divider()
                    HStack {
                        Text(viewModel.selectedIDs.isEmpty ? "Select files to review" : "\(viewModel.selectedIDs.count) selected · \(viewModel.formattedSelectedBytes)")
                            .monospacedDigit().foregroundStyle(.secondary)
                        Spacer()
                        if !tools {
                            Button("Select Safe (\(viewModel.safeSweepMinimumStaleDays)d+)", action: viewModel.selectVisibleSafeItems)
                        }
                        Button("Review", action: viewModel.openDryRunPreview).buttonStyle(.borderedProminent)
                            .disabled(viewModel.selectedIDs.isEmpty)
                    }.controlSize(.large).padding(.bottom, 18)
                }
            }
        }
        .padding(.horizontal, 28).padding(.top, 44)
        .onChange(of: viewModel.focusSearch) { searchFocused = true }
    }

    private var scope: String {
        var parts = viewModel.workspaceRoots.map(\.lastPathComponent)
        if viewModel.includeGlobalCaches { parts.append("Developer caches") }
        return parts.isEmpty ? "Add a folder to get started." : parts.joined(separator: " · ")
    }

    private var minimalFilterBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)

                TextField("Filter items…", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .font(.system(size: 12.5))

                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    viewModel.isShowingCommandPalette = true
                } label: {
                    Text("⌘K")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .help("Open Command Palette (⌘K)")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )

            // Ecosystem dropdown
            Menu {
                Button("All Ecosystems") {
                    viewModel.selectedEcosystem = nil
                }
                Divider()
                ForEach(Ecosystem.allCases) { eco in
                    if viewModel.items.contains(where: { $0.ecosystem == eco }) {
                        Button(eco.title) {
                            viewModel.selectedEcosystem = eco
                        }
                    }
                }
            } label: {
                Text(viewModel.selectedEcosystem?.title ?? "Ecosystem")
                    .font(.system(size: 12))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Age dropdown
            Menu {
                Button("Any Age") {
                    viewModel.selectedStalenessBucket = nil
                }
                Divider()
                ForEach(StalenessBucket.allCases) { bucket in
                    Button(bucket.title) {
                        viewModel.selectedStalenessBucket = bucket
                    }
                }
            } label: {
                Text(viewModel.selectedStalenessBucket?.shortTitle ?? "Age")
                    .font(.system(size: 12))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Sort dropdown
            Menu {
                ForEach(ArtifactSortOrder.allCases) { order in
                    Button(order.rawValue) {
                        viewModel.sortOrder = order
                    }
                }
            } label: {
                Text(viewModel.sortOrder.rawValue)
                    .font(.system(size: 12))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Spacer()

            if !viewModel.selectedIDs.isEmpty {
                Button("Clear") {
                    viewModel.clearSelection()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
        }
    }
    private func artifactListView(_ filteredItems: [CleanupItem], visibleItems: [CleanupItem]) -> some View {
        let visibleIDs = visibleItems.map(\.id)
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(Array(filteredItems.enumerated()), id: \.element.id) { index, item in
                        if viewModel.sidebarDestination == .allJunk &&
                            (index == 0 || filteredItems[index - 1].projectName != item.projectName) {
                            HStack {
                                Text(item.projectName).font(.headline)
                                if let change = viewModel.scanComparison?.growingProjects.first(where: { $0.title == item.projectName }),
                                   change.bytesAdded > 0 {
                                    Text("+\(ByteFormatting.string(from: change.bytesAdded))").font(.callout).foregroundStyle(.secondary)
                                }
                            }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 3)
                        }
                        if viewModel.sidebarDestination == .worktrees {
                            worktreeRows(item)
                        } else {
                            artifactRow(item)
                        }
                    }
                }
                .padding(.bottom, 12)
            }
            .focusable()
            .focusEffectDisabled()
            .focused($isArtifactListFocused)
            .onChange(of: isArtifactListFocused) { _, isFocused in
                keyboardRange = nil
                if isFocused {
                    updateActiveArtifact(in: visibleIDs)
                    if let activeArtifactID { scroll.scrollTo(activeArtifactID) }
                }
            }
            .onChange(of: visibleIDs) { _, ids in
                keyboardRange = nil
                updateActiveArtifact(in: ids)
            }
            .onChange(of: viewModel.sidebarDestination) { _, _ in
                keyboardRange = nil
            }
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                moveArtifactFocus(press, in: visibleItems, scroll: scroll)
            }
            .onKeyPress(.space, phases: [.down, .repeat]) { press in
                guard isArtifactListFocused, !viewModel.isShowingCommandPalette,
                      press.modifiers.isEmpty,
                      let item = visibleItems.first(where: { $0.id == activeArtifactID }) else { return .ignored }
                if press.phase == .down {
                    keyboardRange = nil
                    viewModel.toggleSelection(for: item)
                }
                return .handled
            }
        }
        .padding(.horizontal, -10)
    }

    private func updateActiveArtifact(in visibleIDs: [String]) {
        if let activeArtifactID, visibleIDs.contains(activeArtifactID) { return }
        activeArtifactID = visibleIDs.first
    }

    private func moveArtifactFocus(_ press: KeyPress, in items: [CleanupItem], scroll: ScrollViewProxy) -> KeyPress.Result {
        guard isArtifactListFocused, !viewModel.isShowingCommandPalette, !items.isEmpty,
              press.modifiers.subtracting(.shift).isEmpty else { return .ignored }
        let current = items.firstIndex { $0.id == activeArtifactID } ?? items.startIndex
        let step = press.key == .upArrow ? -1 : 1
        let next = min(max(current + step, items.startIndex), items.count - 1)

        if press.modifiers.contains(.shift) {
            let selection = viewModel.selectedIDs
            var range = keyboardRange.flatMap { $0.appliedSelection == selection ? $0 : nil } ?? KeyboardRange(
                anchorID: items[current].id, startingSelection: selection, appliedSelection: selection
            )
            let anchor = items.firstIndex { $0.id == range.anchorID } ?? current
            viewModel.selectItems(items[min(anchor, next)...max(anchor, next)], startingWith: range.startingSelection)
            range.appliedSelection = viewModel.selectedIDs
            keyboardRange = range
        } else {
            keyboardRange = nil
        }

        activeArtifactID = items[next].id
        scroll.scrollTo(items[next].id)
        return .handled
    }

    @ViewBuilder
    private func worktreeRows(_ item: CleanupItem) -> some View {
        let artifacts = viewModel.worktreeArtifacts(for: item)
        let canAddToScan = viewModel.canAddWorktreeToScan(item)
        let isExpanded = expandedWorktreeIDs.contains(item.id)
        if !artifacts.isEmpty || canAddToScan {
            artifactRow(item, worktreeDetails: (artifacts.isEmpty ? "Build folders" : "Build folders (\(artifacts.count))",
                                               isExpanded, {
                if isExpanded {
                    expandedWorktreeIDs.remove(item.id)
                    viewModel.selectedIDs.subtract(artifacts.map(\.id))
                } else {
                    expandedWorktreeIDs.insert(item.id)
                }
            }))
            if isExpanded {
                if canAddToScan && artifacts.isEmpty {
                    HStack {
                        Text("Add this worktree to your scan folders to review its build artifacts.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Button("Add Scan Folder") {
                            viewModel.addWorkspaceRoot(item.path)
                            viewModel.startScan()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 32)
                    .padding(.bottom, 8)
                }
                ForEach(artifacts) { artifact in
                    artifactRow(artifact)
                        .padding(.leading, 24)
                }
            }
        } else {
            artifactRow(item)
        }
    }

    private func artifactRow(
        _ item: CleanupItem,
        worktreeDetails: (label: String, isExpanded: Bool, toggle: () -> Void)? = nil
    ) -> some View {
        ArtifactRowCard(
            item: item,
            showOwner: viewModel.sidebarDestination != .allJunk,
            isSelected: viewModel.selectedIDs.contains(item.id),
            isFocused: isArtifactListFocused && activeArtifactID == item.id,
            onToggle: {
                activeArtifactID = item.id
                keyboardRange = nil
                isArtifactListFocused = true
                viewModel.toggleSelection(for: item)
            },
            onRevealInFinder: { viewModel.revealInFinder(item.path) },
            onOpenInTerminal: { viewModel.openInTerminal(item.projectRootPath ?? item.path) },
            onCopyRebuildCommand: { viewModel.copyRebuildCommand(for: item) },
            onExclude: { viewModel.ignoreItem(item) },
            worktreeDetails: worktreeDetails
        )
        .id(item.id)
    }

}
