import SwiftUI
import DevCleanerCore

struct MenuBarPopoverView: View {
    let viewModel: AppViewModel
    @Environment(\.openWindow) private var open

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Husk", systemImage: "internaldrive").font(.headline)
            Text("\(viewModel.diskSpace.formattedFree) available").font(.title2.weight(.medium)).monospacedDigit()
            Text("Checked \(viewModel.diskChecked.formatted(date: .omitted, time: .standard))").foregroundStyle(.secondary)
            Divider()
            Button("Open Husk") {
                open(id: "main-workspace")
                NSApp.activate(ignoringOtherApps: true)
            }
        }.padding(16).frame(width: 248).onAppear { viewModel.refreshDiskSpace() }
    }
}
