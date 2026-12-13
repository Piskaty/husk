import SwiftUI
import DevCleanerCore

public struct SettingsView: View {
    @Bindable var viewModel: AppViewModel

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    private enum Pane: String, CaseIterable { case general = "General", developer = "Developer", about = "About" }
    @ViewState private var pane = Pane.general

    public var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                PageTitle("Settings")
                Spacer()
                Picker("Settings", selection: $pane) {
                    ForEach(Pane.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }.frame(height: 27)
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    switch pane {
                    case .general: general
                    case .developer: developer
                    case .about: about
                    }
                }.padding(.vertical, 9).padding(.bottom, 20)
            }.id(pane)
        }
        .padding(.horizontal, 28).padding(.top, 44)
        .onAppear { openAboutIfNeeded() }
        .onChange(of: viewModel.showAbout) { openAboutIfNeeded() }
    }

    private func openAboutIfNeeded() {
        if viewModel.showAbout { pane = .about; viewModel.showAbout = false }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Divider()
            content()
        }.toggleStyle(.switch).controlSize(.small)
    }

    private func option(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13.5, weight: .medium))
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var general: some View {
        section("Cleanup") {
            option("Include archived logs", "Check old diagnostic logs alongside supported caches. Review them separately.", $viewModel.includeLogs)
            option("Show Developer", "Add a workspace for projects, build files and developer tools.", $viewModel.developerEnabled)
        }
        section("Always Keep") {
            ForEach(viewModel.keptApps.keys.sorted(), id: \.self) { id in
                row(viewModel.keptApps[id] ?? id) { viewModel.keptApps.removeValue(forKey: id) }
            }
            ForEach(viewModel.ignoredPaths, id: \.self) { path in
                row(path) { viewModel.removeIgnoredPath(path) }
            }
            HStack {
                Text("Husk skips excluded apps and paths on every scan.").foregroundStyle(.secondary)
                Spacer()
                Button("Exclude Folder…", action: viewModel.promptToAddIgnoredPath)
            }
        }
        section("On this Mac") {
            option("Show Husk in the menu bar", "See available space and reopen Husk.", $viewModel.menuBarEnabled)
            option("Open at login", "Launch Husk without starting a scan.",
                   Binding(get: { viewModel.launchAtLoginEnabled }, set: viewModel.setLaunchAtLogin))
            Stepper("Suggest Storage Settings below \(Int(viewModel.lowDiskWarningThresholdGB)) GB free",
                    value: $viewModel.lowDiskWarningThresholdGB, in: 5...200, step: 5)
        }
    }

    private func row(_ title: String, remove: @escaping () -> Void) -> some View {
        HStack {
            Text(title).truncationMode(.middle).lineLimit(1).help(title)
            Spacer()
            Button("Remove", action: remove).accessibilityLabel("Remove \(title) from this list")
        }
    }

    @ViewBuilder private var developer: some View {
        section("Workspace folders") {
            ForEach(viewModel.workspaceRoots, id: \.self) { url in
                row(url.path) { viewModel.removeWorkspaceRoot(url) }
            }
            HStack {
                Text("Choose folders containing your projects.").foregroundStyle(.secondary)
                Spacer()
                Button("Add Folder…", action: viewModel.promptToAddWorkspaceRoot)
            }
            option("Include developer caches", "Check package managers, Xcode and other known tools.", $viewModel.includeGlobalCaches)
            Stepper("Search up to \(viewModel.maxWorkspaceDepth) folders deep", value: $viewModel.maxWorkspaceDepth, in: 2...12)
        }
        section("Project protection") {
            Stepper("Protect projects active in the last \(viewModel.activeShieldWindowDays) days",
                    value: $viewModel.activeShieldWindowDays, in: 1...90)
            Stepper("Suggest rebuildable files after \(viewModel.safeSweepMinimumStaleDays) days",
                    value: $viewModel.safeSweepMinimumStaleDays, in: 1...365)
            Stepper("Offer Git maintenance above \(viewModel.gitGCMinimumMB) MB", value: $viewModel.gitGCMinimumMB, in: 10...2000, step: 10)
            Text("These settings apply only to Developer. App cleanup always requires 30 days of inactivity.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var about: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 3) {
                PageTitle("Husk \(UpdateService.currentAppVersion)")
                Text("Technical preview · Build \(UpdateService.currentBuildNumber)").foregroundStyle(.secondary)
            }
            Spacer()
            Button("Release Notes") { viewModel.sidebarDestination = .changelog }
        }
        section("Updates") {
            HStack {
                Text(updateStatusCaption).foregroundStyle(.secondary)
                Spacer()
                Button("Check for Updates") { viewModel.checkForUpdates() }
                    .disabled(viewModel.updateStatus == .checking || viewModel.updateInstallPhase.isInProgress)
            }
            if case .updateAvailable(let release, _) = viewModel.updateStatus {
                Text(release.releaseNotes).lineLimit(6)
                HStack {
                    Button("View Release") { viewModel.openReleasePage(release) }
                    if viewModel.updateInstallPhase.isInProgress {
                        ProgressView()
                        Text(viewModel.updateInstallPhase.label)
                    } else if release.canInstallInApp {
                        Button("Update & Relaunch") { viewModel.installUpdateAndRelaunch(release) }.buttonStyle(.borderedProminent)
                    }
                }
            }
            option("Check for updates at launch", "Husk checks the release feed when it opens.", $viewModel.autoCheckForUpdates)
            DisclosureGroup("Update source") {
                TextField("GitHub repository or HTTPS feed", text: $viewModel.updateSource)
                Text("In-app installation requires a signed Husk ZIP.").foregroundStyle(.secondary)
            }
        }
    }

    private var updateStatusCaption: String {
        switch viewModel.updateStatus {
        case .idle:
            return "Ready to check GitHub Releases or website feed"
        case .checking:
            return "Checking release endpoint…"
        case .upToDate(let version, let checkedAt):
            return "Up to date (v\(version)) · Checked \(checkedAt.formatted(date: .omitted, time: .shortened))"
        case .updateAvailable(let release, _):
            return "Update available: \(release.version)"
        case .failed(let message):
            return message
        }
    }

}
