import SwiftUI

struct Confirmation: View {
    @Bindable var model: SweepModel
    let review: Review

    var body: some View {
        let chosen = review.selected
        let total = chosen.space
        let sensitive = chosen.filter { $0.kind.needsOptIn }.space
        VStack(spacing: 0) {
            PageHeader("Confirm cleanup", back: {
                model.historyAcknowledged = false
                model.screen = .review
            })
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Text("Move \(fileCount(chosen.count)) to Trash?")
                        .font(.system(size: 21, weight: .semibold))
                    Text("Close the affected agents first. Files that changed after the scan will be skipped.").hint()
                    VStack(spacing: 0) {
                        ForEach(review.groups) { group in
                            let amount = group.items.filter { review.selection.contains($0.id) }.space
                            if amount.count > 0 {
                                HStack(spacing: 7) {
                                    AgentIcon(agent: group.id.agent, size: 22)
                                    Text(group.id.agent.rawValue + " · " + group.id.title).lineLimit(1)
                                    Spacer(minLength: 1)
                                    Text(sizeText(amount.bytes)).monospacedDigit()
                                }
                                .font(.system(size: 12))
                                .padding(.horizontal, 12).padding(.vertical, 9)
                                Hairline()
                            }
                        }
                        HStack {
                            Text("Total")
                            Spacer()
                            Text(sizeText(total.bytes))
                        }
                        .fontWeight(.semibold).padding(12)
                    }
                    .card()
                    Text("Files in Trash still use disk space. AgentSweep never empties Trash.").hint()
                }
                .padding(18)
            }
            Hairline()
            if sensitive.count > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    Label("\(fileCount(sensitive.count)) from logs or chats · \(sizeText(sensitive.bytes))",
                          systemImage: "exclamationmark.triangle")
                        .font(.system(size: 13, weight: .semibold))
                    Text("You may lose access to past conversations. Copies in databases or synced accounts can remain.").hint()
                    Toggle("I want to move these logs or chats to Trash.", isOn: $model.historyAcknowledged)
                        .toggleStyle(.checkbox).font(.system(size: 12, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12).background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 16).padding(.top, 12)
            }
            HStack(spacing: 12) {
                Button("Cancel") { model.leaveReview() }.controlSize(.large).keyboardShortcut(.cancelAction)
                PrimaryAction(title: "Move to Trash", detail: sizeText(total.bytes), destructive: true,
                              symbol: "trash", action: model.confirmMove)
                    .disabled(chosen.isEmpty || (sensitive.count > 0 && !model.historyAcknowledged))
            }
            .padding(16)
        }
    }
}

struct MovingView: View {
    let model: SweepModel

    var body: some View {
        VStack(spacing: 15) {
            Spacer()
            Image(systemName: "trash").font(.system(size: 28, weight: .light)).foregroundStyle(Theme.teal)
            Text(model.stopping ? "Stopping…" : "Moving files to Trash").font(.system(size: 18, weight: .semibold))
            ProgressView(value: Double(model.completed), total: Double(max(model.movingCount, 1)))
            Text("\(model.completed.formatted()) of \(fileCount(model.movingCount)) checked").hint()
            Spacer()
            Button("Stop after this file") { model.stopMove() }.disabled(model.stopping)
        }
        .padding(24)
    }
}

struct Receipt: View {
    let model: SweepModel
    let outcome: Outcome

    var body: some View {
        VStack(spacing: 0) {
            TrashReport(outcome: outcome)
            PrimaryAction(title: "Done") { model.screen = .overview }.padding(17)
        }
    }
}

struct TrashReport: View {
    let outcome: Outcome

    var body: some View {
        GeometryReader { frame in
            ScrollView {
                let compact = frame.size.height < 340
                summary(compact: compact)
                    .padding(.horizontal, 18)
                    .padding(.vertical, compact ? 9 : 18)
                    .frame(maxWidth: .infinity, minHeight: frame.size.height)
            }
        }
    }

    private func summary(compact: Bool) -> some View {
        VStack(spacing: compact ? 8 : 13) {
            let issues = outcome.changed + outcome.failures + outcome.stopped
            Image(systemName: issues > 0 ? "exclamationmark.circle" : "checkmark.circle")
                .foregroundStyle(issues > 0 ? Color.orange : Theme.teal)
                .font(.system(size: compact ? 30 : 43, weight: .light))
            Text(outcome.moved.count == 0 ? "No files moved" : "\(sizeText(outcome.moved.bytes)) moved to Trash")
                .font(.system(size: 21, weight: .semibold))
            if outcome.moved.count > 0 {
                Text("\(fileCount(outcome.moved.count)) moved").foregroundStyle(.secondary)
            }
            if issues > 0 {
                VStack(alignment: .leading, spacing: 7) {
                    if outcome.changed > 0 { Text("\(fileCount(outcome.changed)) changed or unavailable") }
                    if outcome.failures > 0 { Text("\(fileCount(outcome.failures)) could not be moved to Trash") }
                    if outcome.stopped > 0 { Text("\(fileCount(outcome.stopped)) left unchecked when stopped") }
                }
                .font(.system(size: 12)).padding(12).card()
            }
            if outcome.moved.count > 0 {
                Text("To restore files, move them back from Trash in Finder. They still use disk space until you empty Trash.")
                    .hint().multilineTextAlignment(.center)
                Button("Show Trash") {
                    if let trash = try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask,
                                                               appropriateFor: nil, create: false) {
                        NSWorkspace.shared.open(trash)
                    }
                }
            }
        }
    }
}
