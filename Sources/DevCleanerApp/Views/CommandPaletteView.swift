import SwiftUI
import DevCleanerCore

public struct PaletteAction: Identifiable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let systemImage: String
    public let badgeText: String?
    public let perform: () -> Void
}

public struct CommandPaletteView: View {
    @Bindable var viewModel: AppViewModel
    @ViewState private var query: String = ""
    @ViewState private var highlightedIndex: Int = 0
    @FocusState private var isSearchFocused: Bool

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let actions = filteredActions
        let clampedIndex = min(max(0, highlightedIndex), max(0, actions.count - 1))

        ZStack {
            Color.black.opacity(0.20)
                .ignoresSafeArea()
                .onTapGesture {
                    viewModel.isShowingCommandPalette = false
                }

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)

                    TextField("Type a command or search…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .focused($isSearchFocused)
                        .onSubmit {
                            if actions.indices.contains(clampedIndex) {
                                execute(actions[clampedIndex])
                            }
                        }

                    Text("esc")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                Divider().opacity(0.45)

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(actions.enumerated()), id: \.element.id) { index, action in
                                let isHighlighted = index == clampedIndex
                                Button {
                                    execute(action)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: action.systemImage)
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 18)

                                        Text(action.title)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)

                                        Spacer()

                                        if let badge = action.badgeText {
                                            Text(badge)
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(.tertiary)
                                                .monospacedDigit()
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(isHighlighted ? Color.primary.opacity(0.09) : Color.clear)
                                    )
                                }
                                .buttonStyle(.plain)
                                .id(index)
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 320)
                    .onChange(of: clampedIndex) { _, newValue in
                        proxy.scrollTo(newValue, anchor: .center)
                    }
                }
            }
            .frame(width: 520)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .shadow(color: Color.black.opacity(0.24), radius: 22, y: 10)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            )
        }
        .onAppear {
            highlightedIndex = 0
            isSearchFocused = true
        }
        .onChange(of: query) { _, _ in
            highlightedIndex = 0
        }
        .onKeyPress(.upArrow) {
            if highlightedIndex > 0 { highlightedIndex -= 1 }
            return .handled
        }
        .onKeyPress(.downArrow) {
            if highlightedIndex < max(0, actions.count - 1) { highlightedIndex += 1 }
            return .handled
        }
        .onKeyPress(.escape) {
            viewModel.isShowingCommandPalette = false
            return .handled
        }
    }

    private func execute(_ action: PaletteAction) {
        viewModel.isShowingCommandPalette = false
        action.perform()
    }

    private var filteredActions: [PaletteAction] {
        var list = [PaletteAction]()
        func add(_ id: String, _ title: String, _ detail: String, _ image: String, action: @escaping () -> Void) {
            list.append(.init(id: id, title: title, subtitle: detail, systemImage: image, badgeText: nil, perform: action))
        }
        if viewModel.isScanning {
            add("stop", "Stop Scan", "Discard partial results", "stop", action: viewModel.stopScan)
        } else {
            add("scan", "Scan", viewModel.sidebarDestination.isDeveloper ? "Developer files" : "App files", "arrow.clockwise", action: viewModel.scanCurrent)
        }
        if viewModel.sidebarDestination.isDeveloper && !viewModel.isScanning {
            add("safe", "Review Safe Files", "At least \(viewModel.safeSweepMinimumStaleDays) days idle in this view", "sparkles") {
                viewModel.applySafeSweepSelection(andPreview: true)
            }
            add("add", "Add Workspace Folder…", "Choose a project location", "folder.badge.plus", action: viewModel.promptToAddWorkspaceRoot)
        }
        var pages: [SidebarDestination] = [.cleanup, .leftovers, .auditHistory, .settings, .changelog]
        if viewModel.developerEnabled { pages += [.allJunk, .worktrees, .toolCleaners, .dockerStorage, .scanChanges] }
        for page in pages {
            add(page.id, page.title, page.subtitle, page.systemImage) { viewModel.sidebarDestination = page }
        }
        return list.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.subtitle.localizedCaseInsensitiveContains(query) }
    }
}
