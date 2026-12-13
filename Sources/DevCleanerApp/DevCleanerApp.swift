import SwiftUI
import AppKit
import DevCleanerCore

public final class AppDelegate: NSObject, NSApplicationDelegate {
    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}

@main
public struct DevCleanerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ViewState private var viewModel = AppViewModel()

    public init() {}

    public var body: some Scene {
        Window("Husk", id: "main-workspace") {
            MainWorkspaceView(viewModel: viewModel)
                .frame(minWidth: 980, minHeight: 640)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1080, height: 710)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    viewModel.checkForUpdates(navigateToSettings: true)
                }

                .disabled(busy)
                Button("Changelog") {
                    viewModel.sidebarDestination = .changelog
                }

                .disabled(busy)
                Button("Settings…") {
                    viewModel.sidebarDestination = .settings
                }
                .keyboardShortcut(",", modifiers: [.command]).disabled(busy)

                Divider()
            }

            CommandMenu("Cleanup") {
                Button("Command Palette…") {
                    withAnimation(.snappy(duration: 0.18)) {
                        viewModel.isShowingCommandPalette.toggle()
                    }
                }
                .keyboardShortcut("k", modifiers: [.command])

                .disabled(busy)

                Button("Scan Again") { viewModel.scanCurrent() }
                    .keyboardShortcut("r")
                    .disabled(busy || viewModel.isScanning)
                Button("Find") { viewModel.focusSearch += 1 }
                    .keyboardShortcut("f")
                    .disabled(busy)
                if viewModel.developerEnabled && viewModel.sidebarDestination.isDeveloper {
                    Divider()
                    Button("Add Workspace Folder…") { viewModel.promptToAddWorkspaceRoot() }
                        .keyboardShortcut("o", modifiers: [.command, .shift]).disabled(busy)
                    Button("Review Suggested Files (\(viewModel.safeSweepMinimumStaleDays)d+)") {
                        viewModel.applySafeSweepSelection(andPreview: true)
                    }.keyboardShortcut("s", modifiers: [.command, .shift]).disabled(busy)
                    Button("Review Selection…") { viewModel.openDryRunPreview() }
                        .keyboardShortcut("d", modifiers: [.command, .shift])
                        .disabled(busy || viewModel.selectedIDs.isEmpty)
                    Button("Select Safe Files in View") { viewModel.selectVisibleSafeItems() }
                        .keyboardShortcut("a", modifiers: [.command, .shift]).disabled(busy)
                    Button("Clear Selection") { viewModel.clearSelection() }
                        .keyboardShortcut(.escape, modifiers: []).disabled(busy)
                }
            }
        }

        MenuBarExtra("Husk", systemImage: "internaldrive", isInserted: $viewModel.menuBarEnabled) {
            MenuBarPopoverView(viewModel: viewModel)
        }
        .menuBarExtraStyle(.window)
    }

    private var busy: Bool {
        viewModel.isCleaning || viewModel.updateInstallPhase.isInProgress ||
        viewModel.isShowingDryRunPreview || viewModel.isShowingWhatsNew
    }
}
