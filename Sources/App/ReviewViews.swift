import SwiftUI

struct ReviewView: View {
    let model: SweepModel
    let review: Review

    var body: some View {
        let caches = review.groups.filter { $0.id.kind == .cache }
        let history = review.groups.filter { $0.id.kind.needsOptIn }
        let summary = review.summary
        VStack(spacing: 0) {
            PageHeader("Review cleanup", back: model.leaveReview) {
                AgeMenu(model: model)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Caches").fontWeight(.semibold)
                        Spacer()
                        if !caches.isEmpty {
                            let all = caches.allSatisfy { summary[$0].count == $0.space.count }
                            Button(all ? "Deselect caches" : "Select all caches") {
                                model.select(caches.flatMap(\.items), !all)
                            }
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.teal).buttonStyle(.plain)
                        }
                    }
                    if caches.isEmpty {
                        Text("No matching caches older than \(daysText(review.retention.days)).")
                            .hint().padding(.vertical, 5)
                    } else {
                        groups(caches, summary: summary)
                        Text("Select a row to inspect individual files. Apps may download cached data again.").hint()
                    }
                    Hairline().padding(.vertical, 3)
                    HStack(spacing: 10) {
                        Image(systemName: review.historyEnabled ? "lock.open" : "lock")
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.history)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Include logs & chats").fontWeight(.semibold)
                            if history.isEmpty {
                                Text("None older than \(daysText(review.retention.historyDays)).").hint()
                            } else {
                                Text("This review only · Older than \(daysText(review.retention.historyDays))").hint()
                            }
                        }
                        Spacer()
                        Toggle("Include logs and chats", isOn: Binding(
                            get: { review.historyEnabled }, set: { model.setHistory($0) }
                        ))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                        .disabled(history.isEmpty)
                    }
                    if review.historyEnabled && !history.isEmpty {
                        groups(history, summary: summary)
                        Text("Choose the logs or chats to include. Moving chat files can prevent you from resuming sessions.").hint()
                    } else if !history.isEmpty {
                        let protectedBytes = history.reduce(0) { $0 + $1.space.bytes }
                        Text("\(sizeText(protectedBytes)) protected. No logs or chats are selected.").hint()
                    }
                }
                .padding(17)
            }
            Hairline()
            let chosen = summary.total
            VStack(spacing: 9) {
                if review.historyEnabled {
                    let sensitive = summary.history.count
                    HStack {
                        Label(sensitive == 0 ? "Logs & chats unlocked" : "\(fileCount(sensitive)) from logs or chats",
                              systemImage: sensitive == 0 ? "lock.open" : "exclamationmark.triangle")
                            .foregroundStyle(Theme.history)
                        Spacer()
                        Button("Lock history") { model.setHistory(false) }
                            .buttonStyle(.plain).foregroundStyle(Theme.teal)
                            .help("Clear all selected logs and chats. Keep the selected caches.")
                    }.font(.system(size: 12, weight: .medium))
                }
                HStack {
                    Text("\(fileCount(chosen.count)) selected")
                    Spacer()
                    Text(sizeText(chosen.bytes)).fontWeight(.semibold)
                }
                .font(.system(size: 12)).monospacedDigit()
                PrimaryAction(title: "Continue", symbol: "chevron.right", action: model.showConfirmation)
                    .disabled(chosen.count == 0)
            }
            .padding(16)
        }
    }

    private func groups(_ groups: [ItemGroup], summary: Review.Summary) -> some View {
        VStack(spacing: 0) {
            ForEach(groups) { group in
                let selected = summary[group]
                HStack(spacing: 5) {
                    SelectionBox(count: selected.count, total: group.items.count,
                                 label: group.id.agent.rawValue + " " + group.id.title) { checked in
                        model.select(group.items, checked)
                    }
                    Button {
                        model.screen = .files(group.id)
                    } label: {
                        HStack(spacing: 9) {
                            AgentIcon(agent: group.id.agent, size: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                let suffix = group.id.kind == .cache ? "" : " · " + group.id.title
                                Text(group.id.agent.rawValue + suffix)
                                    .font(.system(size: 13, weight: .medium)).lineLimit(1)
                                Text(selected.count > 0 && selected.count < group.items.count
                                     ? "\(selected.count.formatted()) of \(fileCount(group.space.count))"
                                     : fileCount(group.space.count))
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 2)
                            Text(sizeText(selected.count == 0 ? group.space.bytes : selected.bytes))
                                .monospacedDigit().font(.system(size: 12))
                                .help(selected.count == 0 ? "Available to review" : "Selected in this group")
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Review individual files")
                }
                .padding(.leading, 7).padding(.trailing, 12)
                if group.id != groups.last?.id { Hairline().padding(.leading, 38) }
            }
        }
        .card()
    }
}

struct SelectionBox: View {
    let count: Int
    let total: Int
    let label: String
    let toggle: (Bool) -> Void

    var body: some View {
        Button {
            toggle(count != total)
        } label: {
            Image(systemName: count == 0 ? "square" : count == total ? "checkmark.square.fill" : "minus.square.fill")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(count > 0 ? Theme.teal : .secondary)
                .frame(width: 24, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(count == 0 ? "Unchecked" : count == total ? "Checked" : "Partly selected")
    }
}

struct FileFilter: View {
    @Binding var query: String
    let matches: Int
    let checked: Int
    let caption: String
    let toggle: (Bool) -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Filter by file name or path", text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear filter")
                }
            }
            .padding(8).background(Theme.subtle, in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Button(checked == matches ? "Deselect shown" : "Select shown") {
                    toggle(checked != matches)
                }
                .buttonStyle(.plain).foregroundStyle(Theme.teal).disabled(matches == 0)
                Spacer()
                Text(caption).foregroundStyle(.secondary)
            }
            .font(.system(size: 12))
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        Hairline()
    }
}

struct FileSelectionRow: View {
    let model: SweepModel
    let path: String
    let fingerprint: Fingerprint
    let selected: Bool
    let toggle: (Bool) -> Void

    var body: some View {
        HStack(spacing: 7) {
            SelectionBox(count: selected ? 1 : 0, total: 1, label: path, toggle: toggle)
            VStack(alignment: .leading, spacing: 3) {
                Text((path as NSString).lastPathComponent)
                    .font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text("~/" + (path as NSString).deletingLastPathComponent)
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(.secondary)
                HStack {
                    Text(fingerprint.modified.formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(sizeText(fingerprint.bytes)).fontWeight(.medium)
                }
            }
            .font(.system(size: 11))
            .help("~/" + path)
            IconButton(symbol: "folder", label: "Show in Finder") { model.reveal(path) }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        Hairline().padding(.leading, 43)
    }
}

struct FilesView: View {
    let model: SweepModel
    let review: Review
    let group: ItemGroup
    @State private var query = ""

    var body: some View {
        let matching = query.isEmpty ? group.items : group.items.filter { $0.id.localizedCaseInsensitiveContains(query) }
        let chosen = review.selectedSpace(in: group.items)
        let checked = query.isEmpty ? chosen.count : review.selectedSpace(in: matching).count
        VStack(spacing: 0) {
            PageHeader(group.id.agent.rawValue + " · " + group.id.title, back: { model.screen = .review })
            FileFilter(query: $query, matches: matching.count, checked: checked,
                       caption: "\(fileCount(matching.count)) · Largest first") {
                model.select(matching, $0)
            }
            if matching.isEmpty {
                Placeholder(symbol: "magnifyingglass", title: "No matches", message: "Try a different file name or path.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(matching) { item in
                            FileSelectionRow(model: model, path: item.id, fingerprint: item.fingerprint,
                                             selected: review.selection.contains(item.id)) {
                                model.select([item], $0)
                            }
                        }
                    }
                }
                .id(query)
            }
            Hairline()
            HStack {
                Text("\(fileCount(chosen.count)) selected · \(sizeText(chosen.bytes))").hint()
                Spacer()
                Button("Done") { model.screen = .review }.buttonStyle(.borderedProminent)
            }
            .padding(16)
        }
    }
}
