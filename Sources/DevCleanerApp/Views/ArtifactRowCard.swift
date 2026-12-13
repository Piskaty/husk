import SwiftUI
import DevCleanerCore

public struct ArtifactRowCard: View {
    public let item: CleanupItem
    public let showOwner: Bool
    public let isSelected: Bool
    public let isFocused: Bool
    public let onToggle: () -> Void
    public let onRevealInFinder: () -> Void
    public let onOpenInTerminal: () -> Void
    public let onCopyRebuildCommand: () -> Void
    public let onExclude: () -> Void
    public let worktreeDetails: (label: String, isExpanded: Bool, toggle: () -> Void)?

    @ViewState private var isHovered = false

    public init(
        item: CleanupItem,
        showOwner: Bool,
        isSelected: Bool,
        isFocused: Bool,
        onToggle: @escaping () -> Void,
        onRevealInFinder: @escaping () -> Void,
        onOpenInTerminal: @escaping () -> Void,
        onCopyRebuildCommand: @escaping () -> Void,
        onExclude: @escaping () -> Void,
        worktreeDetails: (label: String, isExpanded: Bool, toggle: () -> Void)? = nil
    ) {
        self.item = item
        self.showOwner = showOwner
        self.isSelected = isSelected
        self.isFocused = isFocused
        self.onToggle = onToggle
        self.onRevealInFinder = onRevealInFinder
        self.onOpenInTerminal = onOpenInTerminal
        self.onCopyRebuildCommand = onCopyRebuildCommand
        self.onExclude = onExclude
        self.worktreeDetails = worktreeDetails
    }

    public var body: some View {
        HStack(spacing: 10) {
            if !item.isSelectable {
                Image(systemName: "lock").foregroundStyle(.secondary).frame(width: 16).accessibilityLabel("Protected")
            } else if item.actionKind.isToolCommand {
                Button("Review…", action: onToggle).controlSize(.small)
            } else {
                Toggle(item.title, isOn: Binding(get: { isSelected }, set: { _ in onToggle() }))
                    .toggleStyle(.checkbox).labelsHidden().accessibilityLabel("\(item.projectName) · \(item.title)")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(!showOwner || item.title == item.projectName ? item.title : "\(item.projectName) · \(item.title)").font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                Text(item.actionKind.displayCommandString ?? item.displayPath)
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                rowStatus
            }.frame(maxWidth: .infinity, alignment: .leading)
                .help(item.displayPath + "\n" + item.regenerateHint)
            if let worktreeDetails {
                Button(action: worktreeDetails.toggle) {
                    Label(worktreeDetails.label, systemImage: worktreeDetails.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.borderless)
                .fixedSize()
                .accessibilityValue(worktreeDetails.isExpanded ? "Expanded" : "Collapsed")
            }

            HStack(spacing: 10) {
                Text(item.stalenessDays == 0 ? "today" : "\(item.stalenessDays)d")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(width: 48, alignment: .trailing)

                Text(item.formattedSize)
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .frame(width: 78, alignment: .trailing)
            }
            .contentShape(Rectangle())


            Menu {
                rowActions
            } label: {
                Label("Actions for \(item.projectName)", systemImage: "ellipsis")
                    .labelStyle(.iconOnly)
                    .frame(width: 20)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Item actions")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 7)
                .fill(Color.primary.opacity(isSelected ? 0.075 : (isHovered ? 0.035 : 0)))
        }
        .overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .contextMenu { rowActions }
        .onHover { isHovered = $0 }
    }

    @ViewBuilder
    private var rowStatus: some View {
        let reasons = protectionReasons
        if let scope = worktreeScope {
            HStack(spacing: 6) {
                SubtleTag(text: scope)
                    .fixedSize()
                if !reasons.isEmpty {
                    protectionLabel(reasons)
                } else if item.worktree?.isMergedIntoMain == true {
                    SubtleTag(text: "Merged")
                }
            }
        } else if !reasons.isEmpty {
            protectionLabel(reasons)
        } else if !item.isSelectable {
            SubtleTag(text: "Protected", systemImage: "shield")
        } else if let dormantText = item.protection.dormantBadgeText {
            SubtleTag(text: dormantText, systemImage: "moon.zzz")
        } else if item.actionKind.isToolCommand {
            SubtleTag(text: "CLI", systemImage: "terminal")
                .help(item.regenerateHint)
        } else if item.effectiveSafetyTier == .protectedManual {
            SubtleTag(text: "Manual review", systemImage: "shield")
                .help(item.regenerateHint)
        }
    }

    private var worktreeScope: String? {
        if let worktree = item.worktree {
            return worktree.isPrunable ? "Stale registration" : "Whole worktree"
        }
        return item.containingWorktreePath == nil ? nil : "Build folder"
    }

    private var protectionReasons: [String] {
        var reasons: [String] = []
        if let worktree = item.worktree, !worktree.isPrunable {
            if worktree.isLocked {
                reasons.append("Worktree locked")
            }
            if !worktree.isMergedIntoMain {
                reasons.append("Branch not merged")
            }
        }
        return reasons + item.protection.shieldReasons
    }

    private func protectionLabel(_ reasons: [String]) -> some View {
        let explanation = reasons.joined(separator: " · ")
        return Label(explanation, systemImage: "shield.fill")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .help(explanation)
    }

    @ViewBuilder
    private var rowActions: some View {
        Button(item.actionKind.isToolCommand ? "Review…" : isSelected ? "Deselect" : "Select", action: onToggle).disabled(!item.isSelectable)
        if item.rebuildCommand != nil || item.actionKind.displayCommandString != nil {
            Button(item.rebuildCommand != nil ? "Copy Rebuild Command" : "Copy Tool Command", action: onCopyRebuildCommand)
        }
        Button("Reveal in Finder", action: onRevealInFinder)
        if item.projectRootPath != nil {
            Button("Open in Terminal", action: onOpenInTerminal)
        }
        Divider()
        Button("Exclude Project from Husk", action: onExclude)
    }
}
