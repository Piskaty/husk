import SwiftUI
import DevCleanerCore

struct AppReview: View {
    let model: AppViewModel
    @Bindable var mac: MacCleanup
    let group: AppFileGroup
    @ViewState private var activeID: String?
    @ViewState private var anchor: String?
    @ViewState private var original = Set<String>()
    @FocusState private var focused: Bool

    var body: some View {
        let items = mac.reviewing
        let single = mac.owners?.count == 1
        let count = mac.targets.count
        VStack(alignment: .leading, spacing: 0) {
            if let item = items.first, single {
                HStack(spacing: 12) {
                    Image(systemName: group.symbol).font(.system(size: 22)).foregroundStyle(Color.huskInk)
                        .frame(width: 44, height: 44).background(Color.huskInk.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.projectName).font(.system(size: 23, weight: .semibold)).tracking(-0.45)
                        Text(ByteFormatting.string(from: CleanupItem.total(items)) + (group == .leftovers ? " · Possible leftovers" : ""))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Always Keep") { model.keep(item) }.help("Exclude this app from future scans")
                }.padding(.bottom, 18)
            }
            Text(group.effect).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
            if let id = items.first?.appEvidence?.bundleID, group == .leftovers {
                Text("The file layout matches \(id). Choose what to remove.").foregroundStyle(.secondary).padding(.top, 5)
            }
            Divider().padding(.top, 22)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(items) { item in
                            ReviewRow(model: model, mac: mac, item: item, single: single, focused: focused && activeID == item.id) {
                                toggle(item)
                            }.id(item.id)
                            Divider().opacity(0.6)
                        }
                    }
                }
                .focusable().focusEffectDisabled().focused($focused)
                .onChange(of: focused) { if activeID == nil { activeID = items.first?.id } }
                .onKeyPress(.space) {
                    guard focused, let item = items.first(where: { $0.id == activeID }) else { return .ignored }
                    toggle(item)
                    return .handled
                }
                .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                    guard focused, let i = items.firstIndex(where: { $0.id == activeID }) else { return .ignored }
                    let next = min(max(i + (press.key == .upArrow ? -1 : 1), 0), items.count - 1)
                    if press.modifiers.contains(.shift) {
                        if anchor == nil { anchor = activeID; original = mac.selected }
                        let start = items.firstIndex(where: { $0.id == anchor }) ?? i
                        mac.selected = original.union(items[min(start, next)...max(start, next)].filter(\.isSelectable).map(\.id))
                    } else { anchor = nil }
                    activeID = items[next].id
                    proxy.scrollTo(items[next].id)
                    return .handled
                }
            }
            Divider()
            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(count == 0 ? "Nothing selected" : "\(ByteFormatting.string(from: CleanupItem.total(mac.targets))) selected")
                        .font(.system(size: 14, weight: .semibold)).monospacedDigit()
                    Text("Restore from History while files are in Trash.\nSpace becomes available when you empty Trash.")
                        .font(.callout).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(count == 0 ? "Move to Trash" : "Move \(count) \(count == 1 ? "item" : "items") to Trash",
                       action: model.moveReviewedFiles)
                    .controlSize(.large).buttonStyle(.borderedProminent).tint(.huskAccent)
                    .disabled(count == 0 || model.historyIssue != nil)
            }.padding(.vertical, 22)
        }.padding(.top, 30)
    }

    private func toggle(_ item: CleanupItem) {
        guard item.isSelectable else { return }
        activeID = item.id
        anchor = nil
        focused = true
        if !mac.selected.insert(item.id).inserted { mac.selected.remove(item.id) }
    }
}

private struct ReviewRow: View {
    let model: AppViewModel
    let mac: MacCleanup
    let item: CleanupItem
    let single: Bool
    let focused: Bool
    let toggle: () -> Void
    @ViewState private var expanded = false

    var body: some View {
        let title = single ? item.title : "\(item.projectName) · \(item.title)"
        HStack(alignment: .top, spacing: 12) {
            Toggle(title, isOn: Binding(get: { mac.selected.contains(item.id) }, set: { _ in toggle() }))
                .toggleStyle(.checkbox).labelsHidden().disabled(!item.isSelectable)
                .accessibilityLabel(title)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Text(item.formattedSize).fontWeight(.medium).monospacedDigit()
                }
                Text(item.regenerateHint).foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button {
                        expanded.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
                            Text(expanded ? "Hide location" : "Show location")
                        }
                    }.buttonStyle(.plain).foregroundStyle(Color.huskInk)
                    Text("Last changed \(item.lastModified.formatted(date: .abbreviated, time: .omitted))")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Menu {
                        Button("Show in Finder") { model.revealInFinder(item.path) }
                        if !single { Button("Always Keep \(item.projectName)") { model.keep(item) } }
                        Button("Always Keep This Path") { model.ignoredPaths.append(item.path.path) }
                    } label: {
                        Label("Actions", systemImage: "ellipsis").labelStyle(.iconOnly).frame(width: 20)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }.font(.callout).padding(.top, 3)
                if expanded {
                    HStack {
                        Text(item.path.path).font(.system(size: 11.5, design: .monospaced))
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Show in Finder") { model.revealInFinder(item.path) }.controlSize(.small)
                    }.padding(.vertical, 6)
                }
            }
        }.padding(.vertical, 19).padding(.trailing, 5)
            .overlay { if focused { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor).allowsHitTesting(false) } }
    }
}
