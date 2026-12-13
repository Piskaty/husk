import AppKit
import SwiftUI
import DevCleanerCore

public struct AuditHistoryView: View {
    @Bindable var viewModel: AppViewModel
    @ViewState private var trashSummaries: [UUID: CleanupTrashSummary] = [:]
    @ViewState private var trashRefreshID = UUID()

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                PageTitle("History")
                Spacer()
                if !viewModel.auditSessions.isEmpty {
                    Button("Refresh", systemImage: "arrow.clockwise") { trashRefreshID = UUID() }
                        .buttonStyle(.plain)
                }
                Button("Open Log Folder", systemImage: "folder") {
                    viewModel.revealInFinder(AuditLogStore().storageDirectory)
                }.buttonStyle(.plain)
            }.frame(height: 27)

            if viewModel.auditSessions.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 46, weight: .light)).foregroundStyle(Color.huskInk).padding(.bottom, 14)
                    Text("No cleanups yet")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("After a cleanup, come here to review or restore files.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text("Restore individual files or a whole cleanup while the files are still in Trash.")
                    .foregroundStyle(.secondary)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(viewModel.auditSessions) { session in
                            SessionView(model: viewModel, session: session, trash: trashSummaries[session.id],
                                        latest: viewModel.auditSessions.first?.id == session.id)
                            Divider()
                        }
                    }.padding(.bottom, 20)
                }.scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 44)
        .task(id: trashRefreshID) { await refreshTrashStatus() }
        .onChange(of: viewModel.auditSessions) { _, _ in trashRefreshID = UUID() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            trashRefreshID = UUID()
        }
    }

    private func refreshTrashStatus() async {
        let sessions = viewModel.auditSessions
        let summaries = await Task.detached(priority: .utility) {
            Dictionary(sessions.map { ($0.id, $0.remainingTrash) }, uniquingKeysWith: { first, _ in first })
        }.value
        guard !Task.isCancelled else { return }
        trashSummaries = summaries
    }
}

private struct SessionView: View {
    let model: AppViewModel
    let session: CleanupSessionRecord
    let trash: CleanupTrashSummary?
    let latest: Bool
    @ViewState private var collapsed: Bool?
    private var expanded: Bool { !(collapsed ?? !latest) }

    private var title: String {
        let names = Set(session.items.map(\.projectName)).sorted()
        let suffix = names.count > 3 ? " +\(names.count - 3)" : ""
        return names.prefix(3).joined(separator: ", ") + suffix
    }

    private var detail: String {
        let skipped = session.items.filter { $0.errorDescription != nil }.count
        let restored = session.items.filter(\.isRestored).count
        if session.wasDryRun { return "Simulation · " + session.storageSummary }
        if skipped == session.items.count { return "No changes confirmed" }
        if restored > 0 && restored + skipped == session.items.count { return "Restored" }
        let status = skipped == 0 ? "" : " · \(skipped) skipped"
        return session.storageSummary + status
    }

    var body: some View {
        let count = trash?.urls.count ?? 0
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    collapsed = expanded
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(width: 14)
                        Image(systemName: session.wasDryRun ? "doc.text" : count > 0 ? "trash" : "clock.arrow.circlepath")
                            .font(.system(size: 17)).foregroundStyle(Color.huskInk)
                            .frame(width: 36, height: 36).background(Color.huskInk.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            Text(detail).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Spacer()
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityValue(expanded ? "Expanded" : "Collapsed")
                Text(session.timestamp.formatted(date: .abbreviated, time: .shortened))
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                if count > 0 && (count > 1 || !expanded) {
                    Button(count > 1 ? "Restore All" : "Restore") { model.undoCleanupSession(session) }
                }
            }.padding(.vertical, 16)

            if expanded {
                if let trash, !trash.urls.isEmpty {
                    HStack {
                        Text("\(ByteFormatting.string(from: trash.estimatedBytes)) estimated in Trash")
                            .foregroundStyle(.secondary).monospacedDigit()
                        Spacer()
                        Button("Show in Finder") { model.revealTrashItems(session) }
                            .buttonStyle(.plain).foregroundStyle(Color.huskInk)
                    }.padding(.bottom, 9).font(.callout)
                }
                ForEach(session.items) { record in
                    recordRow(record, state: trash?.itemStatuses[record.id])
                }
                if session.rebuildShellScript != nil {
                    Button("Copy Rebuild Script") { model.copyRebuildScript(for: session) }.padding(.top, 8)
                }
                if trash?.itemStatuses.values.contains(.unverified) == true {
                    Text("Older entries without a verified file identity need to be restored in Finder.")
                        .foregroundStyle(.secondary).padding(.top, 8)
                }
                Spacer().frame(height: 16)
            }
        }
    }

    private func recordRow(_ record: CleanedItemRecord, state: CleanupTrashItemStatus?) -> some View {
        let label = record.projectName == title ? record.title : "\(record.projectName) · \(record.title)"
        let problem = record.errorDescription ?? record.restoreIssue
        return VStack(alignment: .leading, spacing: 3) {
            Divider().opacity(0.5)
            HStack(spacing: 12) {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.originalPath)
                        if let command = record.rebuildCommand { Text(command) }
                    }.font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                } label: {
                    Text(label).lineLimit(1).fontWeight(.medium)
                }
                Spacer()
                if record.sizeBytes > 0 {
                    Text(ByteFormatting.string(from: record.sizeBytes)).monospacedDigit().foregroundStyle(.secondary)
                }
                if case .verified? = state {
                    Button("Restore") { model.undoCleanupSession(session, only: record.id) }
                        .accessibilityLabel("Restore \(label)")
                } else if record.errorDescription == nil {
                    Text(recordStatus(record, session: session, trashStatus: state)).foregroundStyle(.secondary)
                }
            }.padding(.vertical, 10)
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary).textSelection(.enabled).padding(.bottom, 10)
            }
        }
    }

    private func recordStatus(_ record: CleanedItemRecord, session: CleanupSessionRecord,
                              trashStatus: CleanupTrashItemStatus?) -> String {
        if let error = record.errorDescription { return error }
        if record.isRestored { return "Restored" }
        if session.wasDryRun { return "Simulated" }
        if record.trashedPath != nil && trashStatus == nil { return "Checking Trash…" }
        if record.trashedPath != nil, let trashStatus {
            switch trashStatus {
            case .verified: return "In Trash"
            case .unverified: return "Unverified"
            case .unavailable: return "Unavailable"
            }
        }
        return "Processed"
    }

}
