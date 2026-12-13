import SwiftUI
import DevCleanerCore

struct DryRunPreviewSheet: View {
    @Bindable var viewModel: AppViewModel
    @ViewState private var confirmed = false

    var body: some View {
        if let plan = viewModel.activeDryRunManifest {
            let tools = plan.items.contains { $0.actionKind.isToolCommand }
            VStack(alignment: .leading, spacing: 16) {
                PageTitle(tools ? "Review command" : "Review developer files")
                Text(tools ? "This command runs directly. It bypasses Trash and cannot be undone." :
                        "\(ByteFormatting.string(from: plan.totalBytes)) selected. Restore from History until you empty Trash.")
                    .foregroundStyle(.secondary)
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(plan.items) { item in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text("\(item.projectName) · \(item.title)").font(.headline)
                                    Spacer()
                                    if !tools { Text(item.formattedSize).monospacedDigit() }
                                }
                                Text(item.path.path).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
                                Text(item.regenerateHint).foregroundStyle(.secondary)
                                if let command = item.actionKind.displayCommandString ?? item.rebuildCommand {
                                    Text(command).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                }
                            }.fixedSize(horizontal: false, vertical: true)
                            Divider()
                        }
                    }
                }.frame(minHeight: 105, maxHeight: 340)
                if tools {
                    Toggle("I understand this operation cannot be undone", isOn: $confirmed)
                }
                HStack {
                    Button("Copy Details", action: viewModel.copyDryRunMarkdownToClipboard)
                    Button("Simulate") { viewModel.executeConfirmedCleanup(dryRunOnly: true) }
                    Spacer()
                    Button("Cancel") { viewModel.isShowingDryRunPreview = false }.keyboardShortcut(.cancelAction)
                    Button(tools ? "Run Command" : "Move \(plan.items.count) \(plan.items.count == 1 ? "item" : "items") to Trash") {
                        viewModel.executeConfirmedCleanup(allowIrreversibleToolTasks: confirmed)
                    }.buttonStyle(.borderedProminent).disabled((tools && !confirmed) || viewModel.historyIssue != nil)
                }
            }.padding(24).frame(width: 650)
        }
    }
}
