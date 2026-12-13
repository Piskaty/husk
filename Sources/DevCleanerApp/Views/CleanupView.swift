import SwiftUI
import DevCleanerCore

extension AppFileGroup {
    var name: String {
        switch self {
        case .suggested: "Suggested cleanup"
        case .leftovers: "App Leftovers"
        case .downloads: "Network caches"
        case .logs: "Archived logs"
        }
    }

    var symbol: String {
        switch self {
        case .suggested: "sparkles"
        case .leftovers: "shippingbox"
        case .downloads: "arrow.down.circle"
        case .logs: "doc.text"
        }
    }

    var effect: String {
        switch self {
        case .suggested: "These apps can rebuild their caches on your Mac."
        case .leftovers: "No available copy found. An app could still be on a disconnected drive."
        case .downloads: "These apps may need to download the data again."
        case .logs: "Older diagnostic files. Keep them if you’re troubleshooting."
        }
    }
}

struct CleanupView: View {
    @Bindable var model: AppViewModel
    @Bindable var mac: MacCleanup
    @ViewState private var showScope = false
    @FocusState private var searching: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var focused: Bool { model.sidebarDestination == .leftovers }
    private var report: AppFileReport? {
        focused || !mac.limitedToLeftovers ? mac.report : nil
    }
    private var suggestions: [CleanupItem] { mac.items(.suggested) }
    private var allOwners: [AppOwner] { AppOwner.group(mac.items(focused ? .leftovers : .suggested)) }
    private var manual: [AppFileGroup] {
        [.leftovers, .downloads, .logs].filter { !mac.items($0).isEmpty }
    }
    private var empty: Bool { focused ? mac.items(.leftovers).isEmpty : report?.items.isEmpty == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if mac.group != nil {
                    Button("Back", systemImage: "chevron.left", action: mac.back)
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("Back (Esc)")
                }
                PageTitle(mac.group?.name ?? model.sidebarDestination.title)
                Spacer()
                if report != nil && mac.group == nil && !empty {
                    Button("Search", systemImage: "magnifyingglass") { toggleSearch() }
                        .buttonStyle(.plain).labelStyle(.iconOnly).help("Search apps (⌘F)")
                }
                if report != nil && mac.group == nil {
                    Button("Scan Again", systemImage: "arrow.clockwise", action: model.scanCurrent)
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }.frame(height: 27)
            if let receipt = model.receipt {
                receiptView(receipt)
            } else if model.checkingMac {
                ScanningView(model: model)
            } else if let group = mac.group {
                AppReview(model: model, mac: mac, group: group)
            } else if let report {
                if empty {
                    finished(report)
                } else {
                    results(report)
                }
            } else {
                welcome
            }
        }
        .padding(.horizontal, 28).padding(.top, 44)
        .onChange(of: model.focusSearch) {
            if report != nil && mac.group == nil && !empty { toggleSearch(force: true) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: report?.finishedAt)
        .onExitCommand {
            if mac.group != nil { mac.back() }
            else if mac.showSearch { toggleSearch() }
            else if model.checkingMac { model.stopScan() }
        }
    }

    private func toggleSearch(force: Bool = false) {
        mac.showSearch = force || !mac.showSearch
        if !mac.showSearch { mac.query = "" }
        searching = mac.showSearch
    }

    private var welcome: some View {
        VStack(spacing: 0) {
            HuskOrbit(diameter: 206, variant: focused ? .separated : .full).padding(.bottom, 22)
            Text(mac.stopped ? "Scan stopped" : focused ? "Find traces of removed apps" : "Find files apps left behind")
                .font(.system(size: 28, weight: .semibold)).tracking(-0.65)
            Text(mac.stopped ? "Nothing was moved. Start a new scan when you’re ready." :
                focused ? "Check for old files from apps your Mac can no longer find.\nReview each app before moving anything to Trash." :
                "Check app caches\(model.includeLogs ? ", old logs and " : " and ")leftovers on this Mac.\nYou choose what goes to Trash.")
                .font(.system(size: 15)).foregroundStyle(.secondary).lineSpacing(4)
                .multilineTextAlignment(.center).padding(.top, 10)
            Button(action: model.scanCurrent) {
                Text(focused ? "Scan for Leftovers" : "Scan").font(.system(size: 15, weight: .semibold))
                    .frame(minWidth: 118, minHeight: 24)
            }.controlSize(.large).buttonStyle(.borderedProminent).tint(.huskAccent).padding(.top, 26)
            scopeButton.padding(.top, 18)
        }.padding(.bottom, 60).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var scopeButton: some View {
        Button {
            showScope.toggle()
        } label: {
            HStack(spacing: 5) { Text("What gets checked").font(.system(size: 12.5))
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium)) }
        }.buttonStyle(.plain).foregroundStyle(.secondary)
        .popover(isPresented: $showScope) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Only recognized files").font(.headline)
                Text("Husk checks specific layouts in ~/Library/Caches\(model.includeLogs ? " and archived logs in ~/Library/Logs" : ""). Files must be at least 30 days old.")
                Text("It skips personal files, app settings, running apps and anything you’ve excluded. No apps are uninstalled.")
                DisclosureGroup("\(AppFileScanner.supportedApps.count) app identifiers") {
                    Text(AppFileScanner.supportedApps.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.lineSpacing(2).frame(width: 336).padding(20)
        }
    }

    private func finished(_ report: AppFileReport) -> some View {
        ScrollView {
            VStack(spacing: 12) {
                if report.skipped.isEmpty {
                    HuskOrbit(diameter: 125, variant: .done)
                } else {
                    Image(systemName: "folder.badge.questionmark").font(.system(size: 55, weight: .light)).foregroundStyle(Color.huskInk)
                }
                Text(!report.skipped.isEmpty ? "Some locations couldn’t be checked" :
                        focused ? "No possible leftovers found" : "Nothing to clean in the areas checked")
                    .font(.system(size: 23, weight: .semibold)).tracking(-0.4)
                Text(report.skipped.isEmpty ? "Husk checks supported caches\(model.includeLogs ? " and archived logs" : "") after 30 days of inactivity." : "No files qualified in the locations Husk could check.").foregroundStyle(.secondary)
                scopeButton
                if model.isLowDiskSpace {
                    Button("Open Mac Storage Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.Storage") {
                            NSWorkspace.shared.open(url)
                        }
                    }.padding(.top, 12)
                }
            }.padding(.vertical, 70).frame(maxWidth: .infinity)
            coverage(report)
        }
    }

    @ViewBuilder private func coverage(_ report: AppFileReport) -> some View {
        let skipped = report.skipped
        let protected = report.protectedApps
        if !skipped.isEmpty || !protected.isEmpty {
            Divider()
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 8) {
                    if !skipped.isEmpty {
                        Text("Husk couldn’t verify these locations and left them out.")
                        Text(skipped.joined(separator: "\n")).textSelection(.enabled).font(.system(size: 11, design: .monospaced))
                    }
                    if !protected.isEmpty {
                        Text("Running apps or uncertain app locations")
                        Text(protected.joined(separator: ", "))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
            } label: {
                Label(skipped.isEmpty ? "Apps left untouched (\(protected.count))" : "Partial scan · \(skipped.count) \(skipped.count == 1 ? "location" : "locations") skipped",
                      systemImage: skipped.isEmpty ? "shield" : "exclamationmark.triangle")
            }.font(.callout).foregroundStyle(.secondary).padding(.vertical, 12)
        }
    }

    private func results(_ report: AppFileReport) -> some View {
        let owners = allOwners
        let matching = owners.filter { matches($0.items) }
        let other = manual.filter { matches(mac.items($0)) }
        return VStack(alignment: .leading, spacing: 0) {
            if mac.showSearch {
                TextField("Search by app or file type", text: $mac.query)
                    .textFieldStyle(.roundedBorder).focused($searching).onAppear { searching = true }.padding(.top, 20)
            }
            if mac.query.isEmpty {
                VStack(alignment: .leading, spacing: 0) { headline(owners, report) }
                    .padding(.top, 34).padding(.bottom, 10)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(matching.enumerated()), id: \.element.id) { index, owner in
                        ownerRow(owner, index)
                    }
                    if !focused && !other.isEmpty {
                        if !matching.isEmpty {
                            Text("Review separately").font(.system(size: 15, weight: .semibold))
                                .padding(.top, 28).padding(.bottom, 6)
                        }
                        ForEach(other, id: \.self) { type in
                            let items = mac.items(type)
                            let names = AppOwner.group(items).map(\.name)
                            let summary = names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " +\(names.count - 3)" : "")
                            ResultRow(name: type.name, detail: summary, bytes: CleanupItem.total(items), symbol: type.symbol) {
                                if type == .leftovers { model.sidebarDestination = .leftovers }
                                else { mac.review(type) }
                            }
                        }
                    }
                    if matching.isEmpty && (focused || other.isEmpty) {
                        Text("No matching apps").foregroundStyle(.secondary).padding(.vertical, 20)
                    }
                    coverage(report).padding(.top, 24)
                }.padding(.bottom, 24)
            }.scrollBounceBehavior(.basedOnSize)
        }
    }

    private func matches(_ items: [CleanupItem]) -> Bool {
        mac.query.isEmpty || items.contains {
            $0.projectName.localizedCaseInsensitiveContains(mac.query) || $0.title.localizedCaseInsensitiveContains(mac.query)
        }
    }

    private func ownerRow(_ owner: AppOwner, _ index: Int) -> some View {
        let growth = mac.growth[owner.id] ?? 0
        let suffix = growth > 0 ? " · +\(ByteFormatting.string(from: growth)) since last scan" : ""
        return ResultRow(name: owner.name, detail: owner.items.map(\.title).joined(separator: " · ") + suffix,
                         bytes: owner.bytes, symbol: focused ? "shippingbox" : owner.items.first?.title == "Video thumbnails" ? "play.rectangle" : "square.stack.3d.up",
                         appID: focused ? nil : owner.id, color: focused ? nil : Color.segments[min(index, 5)]) {
            mac.review(focused ? .leftovers : .suggested, owner: owner.id)
        }
    }

    @ViewBuilder private func headline(_ owners: [AppOwner], _ report: AppFileReport) -> some View {
        if !report.skipped.isEmpty && (focused || suggestions.isEmpty) {
            Label("Some locations were skipped. See details below.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary).padding(.bottom, 10)
        }
        if focused || suggestions.isEmpty {
            Text(focused ? (owners.count == 1 ? "Possible leftovers from one app" : "Possible leftovers from \(owners.count) apps") : "A few things to review")
                .font(.system(size: 24, weight: .semibold)).tracking(-0.5)
            Text(focused ? AppFileGroup.leftovers.effect : "Nothing is selected. Choose a group to see what you can remove.")
                .foregroundStyle(.secondary).padding(.top, 7).padding(.bottom, 12)
        } else {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(ByteFormatting.string(from: CleanupItem.total(suggestions)))
                            .font(.system(size: 28, weight: .semibold)).monospacedDigit().tracking(-0.7)
                        Text("suggested").font(.system(size: 22)).foregroundStyle(.secondary).tracking(-0.5)
                    }
                    Text(AppFileGroup.suggested.effect).foregroundStyle(.secondary)
                }
                Spacer()
                Button { mac.review(.suggested) } label: {
                    Text("Review").fontWeight(.semibold).frame(minWidth: 65, minHeight: 20)
                }.controlSize(.large).buttonStyle(.borderedProminent).tint(.huskAccent)
            }
            let segments = owners.prefix(5).map { owner in
                StorageSegment(id: owner.id, label: owner.name, bytes: owner.bytes) {
                    mac.review(.suggested, owner: owner.id)
                }
            }
            let others = owners.dropFirst(5)
            let rest = others.isEmpty ? [] : [StorageSegment(id: "other", label: "Other", bytes: others.reduce(0) { $0 + $1.bytes }) {
                mac.review(.suggested, owners: Set(others.map(\.id)))
            }]
            StorageHeroCard(segments: segments + rest,
                caption: "\(report.skipped.isEmpty ? "Scanned" : "Partial scan") at \(report.finishedAt.formatted(date: .omitted, time: .shortened)) · \(owners.count) \(owners.count == 1 ? "app" : "apps")")
                .padding(.top, 19)
        }
    }

    private func receiptView(_ session: CleanupSessionRecord) -> some View {
        let moved = session.totalBytesMovedToTrash > 0
        return ScrollView {
            VStack(spacing: 14) {
                Image(systemName: moved ? "checkmark.circle" : "shield")
                    .font(.system(size: 54, weight: .light)).foregroundStyle(Color.huskInk)
                Text(moved ? "\(ByteFormatting.string(from: session.totalBytesMovedToTrash)) moved to Trash" : "Nothing was moved")
                    .font(.title.weight(.semibold))
                if moved { Text("Space becomes available when you empty Trash.").foregroundStyle(.secondary) }
                HStack {
                    if moved {
                        Button("Undo") { model.undoCleanupSession(session) }.buttonStyle(.borderedProminent).tint(.huskAccent)
                        Button("Show in Finder") { model.revealTrashItems(session) }
                    }
                    Button("View in History") { model.sidebarDestination = .auditHistory }
                    Button("Scan Again", action: model.scanCurrent)
                }.controlSize(.large).padding(.vertical, 8)
                ForEach(session.items) { item in
                    if let reason = item.errorDescription {
                        Text("\(item.projectName) · \(item.title) skipped\n\(reason)").textSelection(.enabled)
                    }
                }
            }.frame(maxWidth: .infinity).padding(.vertical, 90)
        }
    }
}

private struct ResultRow: View {
    let name: String
    let detail: String
    let bytes: Int64
    let symbol: String
    var appID: String?
    var color: Color?
    let action: () -> Void
    @ViewState private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 13) {
                if let appID, let icon = InstalledApps.icon(appID) {
                    Image(nsImage: icon).resizable().frame(width: 38, height: 38)
                } else {
                    Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                        .foregroundStyle(color == nil ? Color.secondary : .white)
                        .frame(width: 36, height: 36)
                        .background((color ?? Color.primary.opacity(0.055)).gradient, in: RoundedRectangle(cornerRadius: 10))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.system(size: 14, weight: .semibold))
                    Text(detail).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(ByteFormatting.string(from: bytes)).font(.system(size: 14, weight: .medium)).monospacedDigit()
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    .padding(.trailing, 6)
            }.frame(height: 65).contentShape(Rectangle())
                .background(Color.primary.opacity(hovered ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).onHover { hovered = $0 }
        Divider().padding(.leading, 50).opacity(0.65)
    }
}
