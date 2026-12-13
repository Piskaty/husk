import SwiftUI
import DevCleanerCore

public struct MainWorkspaceView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(viewModel: AppViewModel) { self.viewModel = viewModel }

    public var body: some View {
        ZStack {
            if !opaque { LiquidGlassWindowBackdrop(material: .sidebar).ignoresSafeArea() }
            HStack(spacing: 0) {
                sidebar.frame(width: 248)
                    .background(Color(nsColor: .windowBackgroundColor).opacity(opaque ? 1 : 0.53))
                Divider()
                VStack(spacing: 0) {
                    if let issue = viewModel.historyIssue {
                        Label(issue, systemImage: "exclamationmark.triangle")
                            .padding(.horizontal, 28).padding(.top, 44)
                    }
                    page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    if let banner = viewModel.statusBanner {
                        Divider()
                        notification(banner)
                    }
                }
                .background(scheme == .dark ? Color(white: 0.115) : Color(white: 0.998))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: viewModel.mac.group)
            }
            .ignoresSafeArea(.container, edges: .top)
            .disabled(viewModel.isCleaning || viewModel.updateInstallPhase.isInProgress)
            .sheet(isPresented: $viewModel.isShowingDryRunPreview, onDismiss: {
                if viewModel.selectedItems.contains(where: { $0.actionKind.isToolCommand }) {
                    viewModel.clearSelection()
                }
            }) { DryRunPreviewSheet(viewModel: viewModel) }
            .sheet(isPresented: $viewModel.isShowingWhatsNew) {
                WhatsNewSheet(releases: viewModel.whatsNew) {
                    viewModel.isShowingWhatsNew = false
                    viewModel.sidebarDestination = .changelog
                }
            }
            if viewModel.isShowingCommandPalette {
                CommandPaletteView(viewModel: viewModel)
            }
            if viewModel.isCleaning {
                ProgressView("Checking files…").padding(28)
                    .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
                    .shadow(color: .black.opacity(0.13), radius: 25, y: 8)
            }
        }
        .onAppear {
            if viewModel.autoCheckForUpdates && viewModel.updateStatus == .idle {
                viewModel.checkForUpdates()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            viewModel.refreshDiskSpace()
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 9) {
                Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 34, height: 34)
                Text("Husk").font(.system(size: 21, weight: .bold)).tracking(-0.65)
            }.padding(.leading, 7).frame(height: 27).padding(.bottom, 24)
            link(.cleanup)
            link(.leftovers)
            if viewModel.developerEnabled { link(.allJunk) }
            link(.auditHistory)
            Spacer()
            HStack(spacing: 12) {
                Image(systemName: "internaldrive").font(.system(size: 16)).frame(width: 20).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text((try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? "This Mac")
                        .font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(viewModel.diskSpace.totalBytes > 0 ? "\(viewModel.diskSpace.formattedFree) available" : "Space unavailable")
                        .font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                }
            }.padding(.horizontal, 12).padding(.bottom, 8)
            Divider().padding(.horizontal, 12).padding(.vertical, 8)
            link(.settings)
        }.padding(.horizontal, 13).padding(.top, 44).padding(.bottom, 16)
    }

    private func link(_ destination: SidebarDestination) -> some View {
        let current = viewModel.sidebarDestination
        let active = current == destination || (destination == .allJunk && current.isDeveloper)
            || (destination == .settings && current == .changelog)
        return Button {
            if current == destination {
                viewModel.mac.reset()
                viewModel.receipt = nil
            } else {
                viewModel.sidebarDestination = destination
            }
        } label: {
            HStack(spacing: 11) {
                Image(systemName: destination.systemImage).font(.system(size: 15, weight: .medium))
                    .frame(width: 20)
                    .foregroundStyle(active ? Color.huskInk : .secondary)
                Text(destination.title).font(.system(size: 14, weight: active ? .semibold : .regular))
                Spacer()
            }.padding(.horizontal, 12).frame(height: 38)
                .background(Color.huskInk.opacity(active ? 0.13 : 0), in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder private var page: some View {
        switch viewModel.sidebarDestination {
        case .cleanup, .leftovers: CleanupView(model: viewModel, mac: viewModel.mac)
        case .auditHistory: AuditHistoryView(viewModel: viewModel)
        case .settings: SettingsView(viewModel: viewModel)
        case .changelog: ChangelogView(releases: viewModel.changelog)
        case .dockerStorage: DockerStorageView()
        case .scanChanges: ScanChangesView(viewModel: viewModel)
        default: DeveloperView(viewModel: viewModel)
        }
    }

    private func notification(_ banner: StatusBannerState) -> some View {
        HStack(spacing: 12) {
            Image(systemName: banner.isSuccess ? "checkmark.circle" : "exclamationmark.triangle")
                .foregroundStyle(banner.isSuccess ? Color.huskInk : .orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(banner.title).fontWeight(.medium)
                Text(banner.subtitle).foregroundStyle(.secondary).lineLimit(2).help(banner.subtitle)
            }
            Spacer()
            if let session = banner.undoableSession, session.items.contains(where: { $0.trashedPath != nil }) {
                Button("Undo") { viewModel.undoCleanupSession(session) }
            }
            if banner.availableUpdate != nil {
                Button("View Update") {
                    viewModel.showAbout = true
                    viewModel.sidebarDestination = .settings
                }
            }
            Button("Dismiss", systemImage: "xmark.circle.fill") { viewModel.statusBanner = nil }
                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
        }.padding(.horizontal, 28).padding(.vertical, 14)
    }
}
