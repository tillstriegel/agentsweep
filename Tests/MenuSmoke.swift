import SwiftUI

// This target links the preview's simulated Trash adapter and uses an in-memory sample.
@main
@MainActor
struct MenuSmoke {
    static func main() {
        let app = NSApplication.shared
        let model = SweepModel(defaults: nil)
        var updateChecks = 0
        model.checkForUpdates = { updateChecks += 1 }
        model.display(Preview.example(), finished: true)
        let controller = StatusController(model: model)
        app.delegate = controller
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            try await Task.sleep(for: .milliseconds(1200))
            guard let button = controller.item?.button, let window = controller.visibleWindow,
                  window.isVisible, window.frame.width >= Panel.width else {
                print("FAIL  The status item did not open a visible panel.")
                exit(1)
            }
            print("PASS  Status item, visible panel and panel size", window.frame)
            if let view = window.contentView, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds),
               let target = CommandLine.arguments.dropFirst().first {
                view.cacheDisplay(in: view.bounds, to: image)
                try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: target))
            }
            model.menuSize = true
            precondition(button.title.contains(sizeText(model.cacheTotal.bytes)))
            let dev = model.development
            let sample = Preview.development()
            dev.display(sample)
            let content = window.contentView!
            @MainActor func click(_ x: CGFloat, _ top: CGFloat) async throws {
                let point = NSPoint(x: x, y: content.isFlipped ? top : content.bounds.height - top)
                let location = content.convert(point, to: nil)
                for eventType in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    let event = NSEvent.mouseEvent(with: eventType, location: location, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                    app.postEvent(event, atStart: false)
                }
                try await Task.sleep(for: .milliseconds(260))
            }
            let latest = model.inventory!
            let previousSize = model.cacheTotal
            try await click(341, 24)
            guard case .scanning = model.scan, let delayed = model.finishSampleScan else {
                print("FAIL  Start agent scan"); exit(1)
            }
            try await click(341, 24)
            precondition(model.scan == .stopped && model.cacheTotal == previousSize)
            model.scanIfDue()
            precondition(model.scan == .stopped)
            model.refresh()
            delayed(nil)
            guard case .scanning = model.scan else { print("FAIL  Stale scan changed a new scan"); exit(1) }
            model.finishSampleScan?(latest)
            precondition(model.scan == .idle && model.inventory?.date == latest.date)
            let firstScan = SweepModel(defaults: nil)
            firstScan.refresh()
            firstScan.display(latest, finished: false)
            firstScan.stopScan()
            firstScan.finishSampleScan?(latest)
            precondition(firstScan.inventory == nil && firstScan.history.days.isEmpty)
            firstScan.refresh()
            firstScan.display(latest, finished: false)
            firstScan.beginReview()
            firstScan.setHistory(true)
            firstScan.finishSampleScan?(nil)
            precondition(firstScan.scan == .failed && firstScan.review == nil && firstScan.cacheTotal == Space())
            print("PASS  Cancel, restart and ignore late scans without storing incomplete data")
            var previous = latest.agents.flatMap(\.locations)
            let worktrees = previous.firstIndex { $0.source.root == ".codex/worktrees" }!
            previous[worktrees].usage.other.bytes -= 700_000_000
            let before = Inventory(date: latest.date.addingTimeInterval(-3600), freeBytes: nil, locations: previous)
            model.display(before, finished: true)
            model.display(latest, finished: true)
            try await click(310, 24)
            guard case .activity = model.screen, model.activityMatchesScan, !model.compareDays else {
                print("FAIL  Open current activity"); exit(1)
            }
            try await click(120, 270)
            guard case .details(.codex, true) = model.screen,
                  model.history.days.last?.changes(for: .codex, since: model.activityBaseline!) == [0, 0, 700_000_000]
            else { print("FAIL  Inspect the source of growth"); exit(1) }
            try await click(193, content.bounds.height - 34)
            guard case .review = model.screen, model.review?.agent == .codex, model.review?.historyEnabled == false
            else { print("FAIL  Activity opened a different review"); exit(1) }
            try await click(22, 23)
            try await click(22, 23)
            guard case .activity = model.screen, !model.compareDays else { print("FAIL  Return to activity"); exit(1) }
            try await click(22, 23)
            print("PASS  Trace growth to categories and review only the chosen source")
            try await click(256, 61)
            guard case .development = model.screen else { print("FAIL  Development tab"); exit(1) }
            try await click(375, 24)
            guard case .settings(true) = model.screen else { print("FAIL  Development settings"); exit(1) }
            precondition(updateChecks == 0)
            try await click(164, content.bounds.height - 27)
            precondition(updateChecks == 1)
            model.showOnboarding()
            try await Task.sleep(for: .milliseconds(260))
            try await click(220, content.bounds.height - 34)
            precondition(model.onboardingStep == .privacy)
            try await click(33, content.bounds.height - 34)
            precondition(model.onboardingStep == .preview)
            try await click(220, content.bounds.height - 34)
            try await click(220, content.bounds.height - 34)
            guard case .settings(true) = model.screen else { fatalError("Tour must return to Development settings") }
            print("PASS  Native setup tour Continue, Back and Done controls")
            try await click(22, 23)
            guard case .development = model.screen else { print("FAIL  Return from settings"); exit(1) }
            print("PASS  Settings uses an explicit update action and returns to Development")
            dev.scan()
            dev.toggleQueuedReview(retention: model.retention)
            dev.previewFailure()
            guard dev.inventory == nil, dev.groups.isEmpty, dev.queuedReview == nil, dev.message != nil else {
                print("FAIL  Failed scan left a stale review available"); exit(1)
            }
            try await Task.sleep(for: .milliseconds(260))
            try await click(189, content.bounds.height - 34)
            precondition(dev.scanStatus != nil)
            var partial = DevInventory(date: Date())
            partial.recordIssue("Freelance/Beacon", .addedFolder)
            dev.toggleQueuedReview(retention: model.retention)
            dev.previewScan(partial)
            precondition(dev.queuedReview == nil && dev.selected.isEmpty)
            try await Task.sleep(for: .milliseconds(260))
            try await click(189, content.bounds.height - 34)
            guard case .partial = dev.page else { print("FAIL  Review partial scan"); exit(1) }
            try await click(205, content.bounds.height - 34)
            guard case .overview = dev.page, dev.scanStatus != nil else { print("FAIL  Retry partial scan"); exit(1) }
            dev.previewScan(sample)
            try await Task.sleep(for: .milliseconds(260))
            print("PASS  Replace stale results, explain missing folders and retry a partial scan")
            try await click(66, content.bounds.height - 69)
            guard case .folders = dev.page else { print("FAIL  Missing scan folders"); exit(1) }
            dev.chooseFolder = { _ in "Development/client-work" }
            try await click(54, content.bounds.height - 34)
            guard dev.roots.skipped == ["Development/client-work"], dev.inventory == nil,
                  dev.groups.isEmpty, dev.selected.isEmpty, dev.scanStatus == nil else {
                print("FAIL  Skip invalidates old results before a new scan"); exit(1)
            }
            dev.chooseFolder = { _ in "Development/Client-Work/child" }
            dev.updateRoots()
            precondition(dev.roots.added.isEmpty && dev.message != nil)
            try await click(372, 191)
            precondition(dev.roots.skipped.isEmpty && dev.message == nil)
            dev.chooseFolder = { _ in nil }
            try await click(22, 23)
            guard case .overview = dev.page, dev.scanStatus != nil, dev.queuedReview == nil else {
                print("FAIL  Return from folder changes must start a scan without cleanup"); exit(1)
            }
            print("PASS  Skip a folder, reject nested changes, undo the skip and request one new scan")
            let mixed = Preview.mixedReview(sample)
            dev.sampleReview = mixed
            try await click(189, content.bounds.height - 34)
            precondition(dev.queuedReview == model.retention && dev.selected.isEmpty)
            try await click(189, content.bounds.height - 34)
            precondition(dev.queuedReview == nil && dev.scanStatus != nil)
            try await click(189, content.bounds.height - 34)
            dev.close()
            dev.previewScan(sample)
            guard case .batch(nil) = dev.page, dev.queuedReview == nil, dev.selected.isEmpty else {
                print("FAIL  Queued review after scan"); exit(1)
            }
            dev.leaveReview()
            try await Task.sleep(for: .milliseconds(260))
            print("PASS  Queue, cancel and open a review after scanning with no items selected")
            try await click(189, content.bounds.height - 34)
            guard case .batch(nil) = dev.page, dev.batch == mixed.plans, dev.selected.isEmpty,
                  dev.verifiedBytes == mixed.space.bytes, dev.kept.count == mixed.kept.count else {
                print("FAIL  Dashboard cleanup did not open a mixed review")
                exit(1)
            }
            try await click(189, content.bounds.height - 34)
            guard case .batch(nil) = dev.page else { print("FAIL  Continue without a selection"); exit(1) }
            try await click(145, 171)
            guard case .detail = dev.page else { print("FAIL  Inspect whole folder"); exit(1) }
            try await click(189, content.bounds.height - 34)
            guard case .batch(nil) = dev.page, dev.selectedPlans == [mixed.plans[0]] else {
                print("FAIL  Add a verified folder without leaving batch review"); exit(1)
            }
            try await click(145, 301)
            guard case .contents = dev.page else { print("FAIL  Inspect verified files"); exit(1) }
            let modules = dev.plan!
            precondition(modules.item.kind == .swift)
            try await click(24, 219)
            try await click(82, 77)
            guard let filter = window.firstResponder as? NSTextView else {
                print("FAIL  Focus verified file filter"); exit(1)
            }
            filter.insertText("Swift-2.", replacementRange: filter.selectedRange())
            try await Task.sleep(for: .milliseconds(260))
            try await click(54, 110)
            try await click(189, content.bounds.height - 34)
            guard case .batch(nil) = dev.page, dev.selected.count == 2,
                  let choice = dev.selected[modules.item.path], choice.space.count == 2,
                  choice.selectedFiles?.map({ ($0 as NSString).lastPathComponent }).sorted() == ["Swift-1.swiftmodule", "Swift-2.swiftmodule"]
            else {
                print("FAIL  Add shown files without changing hidden choices"); exit(1)
            }
            try await click(265, 80)
            let individualFiles = mixed.plans.filter { if case .files = $0.proof { true } else { false } }
            guard dev.selectedPlans == individualFiles.map({ $0 == modules ? choice : $0 }),
                  dev.selectedPlans.reduce(0, { $0 + $1.space.count }) == 494 else {
                print("FAIL  Select files only must preserve exclusions and leave whole folders out"); exit(1)
            }
            try await click(145, 301)
            try await click(189, content.bounds.height - 34)
            precondition(dev.selected[modules.item.path] == choice)
            print("PASS  Filter, pick, apply and reopen individual development files")
            try await click(355, 80)
            guard dev.selectedPlans == mixed.plans, dev.selected.count == mixed.plans.count else {
                print("FAIL  Select all must only include verified locations")
                exit(1)
            }
            try await click(189, content.bounds.height - 34)
            guard case .batchConfirm(nil) = dev.page, !dev.acknowledged else {
                print("FAIL  Missing mixed confirmation"); exit(1)
            }
            try await click(189, content.bounds.height - 34)
            guard case .batchConfirm = dev.page else { print("FAIL  Action without acknowledgment"); exit(1) }
            dev.acknowledged = true
            dev.confirmBatch(retention: Retention(days: 30))
            guard case .batchConfirm = dev.page else { print("FAIL  Stale age policy"); exit(1) }
            try await click(22, 23)
            guard case .batch(nil) = dev.page, !dev.acknowledged, dev.selectedPlans == mixed.plans else {
                print("FAIL  Back must clear consent and keep the selection"); exit(1)
            }
            try await click(190, content.bounds.height - 34)
            dev.acknowledged = true
            try await click(51, content.bounds.height - 34)
            guard case .batch(nil) = dev.page, !dev.acknowledged, dev.selectedPlans == mixed.plans else {
                print("FAIL  Cancel must return to the review and clear consent"); exit(1)
            }
            try await click(22, 23)
            guard case .overview = dev.page, dev.selected.isEmpty else { print("FAIL  Exit review"); exit(1) }
            print("PASS  Dashboard review, verified selections, consent, changed age and Back")
            try await click(135, 292)
            guard case .group(.environment) = dev.page else { print("FAIL  Group selection"); exit(1) }
            var emptyReview = DevBatchReview()
            for entry in sample.items where entry.kind == .environment {
                emptyReview.keep(entry, ReviewBlock.noCache.message)
            }
            dev.sampleReview = emptyReview
            try await click(189, content.bounds.height - 34)
            guard case .batch(.environment) = dev.page, dev.batch.isEmpty, dev.kept.count == 3 else {
                print("FAIL  Expected reasons for kept locations"); exit(1)
            }
            dev.sampleReview = mixed
            try await click(189, content.bounds.height - 34)
            guard case .batch(nil) = dev.page, dev.batch == mixed.plans, dev.selected.isEmpty else {
                print("FAIL  Empty type must offer an all-types review"); exit(1)
            }
            dev.sampleReview = nil
            dev.previewBatch(Array(mixed.plans.prefix(2)), all: true, checkingType: .bytecode)
            dev.select([mixed.plans[0]], include: true)
            dev.inspect(mixed.plans[0])
            precondition(dev.checking && dev.plan == mixed.plans[0])
            dev.leaveItem(mixed.plans[0].item)
            precondition(dev.checking && dev.selectedPlans == [mixed.plans[0]])
            dev.inspect(mixed.plans[1])
            dev.close()
            guard case .batch(nil) = dev.page, dev.checking, dev.selected.isEmpty, !dev.acknowledged, dev.plan == nil
            else { print("FAIL  Closing inspected files did not clear consent"); exit(1) }
            dev.select([mixed.plans[0]], include: true)
            dev.reviewSelection()
            guard case .batchConfirm(nil) = dev.page, !dev.checking, dev.selectedPlans == [mixed.plans[0]] else {
                print("FAIL  Continue with the checked subset only"); exit(1)
            }
            dev.sampleReview = mixed
            try await Task.sleep(for: .milliseconds(260))
            try await click(22, 23)
            try await click(55, content.bounds.height - 98)
            guard case .batch(nil) = dev.page, dev.batch == mixed.plans, dev.selectedPlans == [mixed.plans[0]],
                  !dev.acknowledged else { print("FAIL  Resume without selecting new results"); exit(1) }
            dev.sampleReview = nil
            print("PASS  Inspect during checks, pause on confirmation, resume and keep only explicit selections")
            dev.openGroup(.environment)
            try await Task.sleep(for: .milliseconds(260))
            try await click(160, 160)
            guard case .detail = dev.page, dev.plan == nil else { print("FAIL  Project details"); exit(1) }
            dev.showConfirmation()
            guard case .detail = dev.page else { print("FAIL  Unverified confirmation"); exit(1) }
            let verified = Preview.developmentPlan(sample)
            dev.sampleReview = mixed
            let noCopy = sample.items.first { $0.kind == .uv }!
            for item in [noCopy, sample.items[2], verified.item] {
                dev.openGroup(item.kind)
                dev.openItem(item)
                if item == verified.item { dev.compare(item, retention: model.retention) }
                try await Task.sleep(for: .milliseconds(260))
                try await click(188, content.bounds.height - 34)
                guard case .batch(nil) = dev.page, dev.batch == mixed.plans, dev.selected.isEmpty else {
                    print("FAIL  Missing copy, protected and failed checks must offer a new review"); exit(1)
                }
            }
            dev.select([verified], include: true)
            let copy = DevArtifact(path: verified.reference!, kind: .node, space: verified.item.space,
                                   latest: .distantPast, device: 1, inode: 99, blocked: nil)
            dev.openItem(copy)
            precondition(dev.protection(copy, retention: model.retention) == ReviewBlock.recovery.message)
            dev.compare(copy, retention: model.retention)
            dev.beginReview(retention: model.retention, allTypes: true)
            guard case .detail = dev.page, dev.message == nil, dev.plan == nil else {
                print("FAIL  Do not compare a recovery copy or replace a selection while inspecting it"); exit(1)
            }
            try await Task.sleep(for: .milliseconds(260))
            try await click(188, content.bounds.height - 34)
            guard case .batch(nil) = dev.page, dev.selectedPlans == [verified], !dev.acknowledged else {
                print("FAIL  Return to review without losing choices"); exit(1)
            }
            dev.leaveReview()
            dev.sampleReview = nil
            print("PASS  Review other locations from protected folders and keep recovery copies out of cleanup")
            dev.preview(modules)
            dev.page = .contents
            dev.applyFiles(["outside-the-proof"])
            guard case .contents = dev.page else { print("FAIL  Unverified file accepted"); exit(1) }
            dev.applyFiles(choice.selectedFiles!)
            guard case .confirm = dev.page, dev.plan == choice, !dev.acknowledged else {
                print("FAIL  A single location must confirm only the chosen files"); exit(1)
            }
            dev.acknowledged = true
            try await Task.sleep(for: .milliseconds(260))
            try await click(51, content.bounds.height - 34)
            guard case .contents = dev.page, dev.plan == choice, !dev.acknowledged else {
                print("FAIL  Cancel must reopen the individual choices and clear consent"); exit(1)
            }
            dev.close()
            dev.preview(verified)
            dev.showConfirmation()
            dev.confirm(retention: model.retention)
            guard case .confirm = dev.page else { print("FAIL  Missing project confirmation"); exit(1) }
            dev.acknowledged = true
            model.closePanel()
            precondition(!dev.acknowledged && dev.plan == nil && dev.selected.isEmpty)
            dev.previewBatch([verified])
            dev.inspect(verified)
            guard case .detail = dev.page, dev.plan == verified else { print("FAIL  Missing recovery copy"); exit(1) }
            dev.leaveItem(verified.item)
            guard case .batch(.node) = dev.page, dev.plan == nil, dev.selected.isEmpty else {
                print("FAIL  Project search should return to matches without a selection")
                exit(1)
            }
            dev.close()
            let matches = Preview.batch()
            dev.previewBatch(matches)
            precondition(dev.selected.isEmpty)
            dev.select([matches[0]], include: true)
            dev.inspect(matches[0])
            dev.leaveContents(matches[0].item)
            precondition(dev.selectedPlans == [matches[0]] && dev.plan == nil)
            dev.page = .batchConfirm(.bytecode)
            dev.confirmBatch(retention: model.retention)
            guard case .batchConfirm = dev.page else { print("FAIL  Missing batch consent"); exit(1) }
            dev.acknowledged = true
            dev.confirmBatch(retention: model.retention)
            try await Task.sleep(for: .milliseconds(300))
            guard case .result(let bulk) = dev.page, bulk.files.moved == matches[0].space else {
                print("FAIL  Simulated batch included unselected data")
                exit(1)
            }
            print("PASS  Batch starts empty, preserves selection and processes only checked files")
            try await click(48, content.bounds.height - 34)
            guard case .overview = dev.page, dev.scanStatus == nil, dev.inventory == nil else {
                print("FAIL  Done should return without another development scan"); exit(1)
            }
            model.finishSampleScan?(Preview.example())
            dev.preview(verified)
            dev.showConfirmation()
            dev.acknowledged = true
            dev.confirm(retention: model.retention)
            try await Task.sleep(for: .milliseconds(300))
            guard case .result(let receipt) = dev.page, receipt.files.moved == verified.space else {
                print("FAIL  Simulated development action")
                exit(1)
            }
            print("PASS  Development tab, group and project controls, no unverified actions, consent and simulated move")
            try await click(204, content.bounds.height - 34)
            guard case .overview = dev.page, dev.scanStatus != nil else {
                print("FAIL  Scan again should request a fresh development scan"); exit(1)
            }
            dev.previewScan(sample)
            model.finishSampleScan?(Preview.example())
            print("PASS  Development results offer Done and Scan again as separate actions")
            model.screen = .overview
            model.beginReview()
            model.setHistory(true)
            let group = model.review!.groups.first { $0.id.kind == .chats }!
            model.select(Array(group.items.prefix(3)), true)
            try await Task.sleep(for: .milliseconds(260))
            try await click(348, content.bounds.height - 93)
            guard let locked = model.review, !locked.historyEnabled,
                  locked.selected.allSatisfy({ $0.kind == .cache }), locked.selected.space == model.cacheTotal else {
                print("FAIL  Lock history must remove selected chats and keep caches"); exit(1)
            }
            model.setHistory(true)
            model.select(group.items, true)
            model.showConfirmation()
            model.confirmMove()
            guard case .confirmation = model.screen else { fatalError("Missing opt-in check") }
            try await Task.sleep(for: .milliseconds(260))
            try await click(35, content.bounds.height - 88)
            precondition(model.historyAcknowledged)
            controller.dismiss()
            try await Task.sleep(for: .milliseconds(450))
            precondition(model.review == nil && !model.historyAcknowledged && controller.visibleWindow == nil)
            button.performClick(nil)
            try await Task.sleep(for: .milliseconds(350))
            precondition(controller.visibleWindow?.isVisible == true)
            model.beginReview()
            precondition(model.review?.historyEnabled == false)
            print("PASS  Closing and reopening the menu clears the history selection and consent")
            controller.dismiss()
            try await Task.sleep(for: .milliseconds(350))

            // Exercise the anchored popover even on a Mac with no free space in the menu bar.
            let frame = NSScreen.main!.visibleFrame
            let anchor = NSPanel(contentRect: NSRect(x: frame.midX, y: frame.maxY - 28, width: 30, height: 24),
                                 styleMask: .borderless, backing: .buffered, defer: false)
            anchor.isOpaque = false
            anchor.backgroundColor = .clear
            anchor.hasShadow = false
            let view = NSView(frame: NSRect(x: 0, y: 0, width: 30, height: 24))
            anchor.contentView = view
            anchor.orderFront(nil)
            controller.present(from: view)
            try await Task.sleep(for: .milliseconds(350))
            guard let popover = controller.visibleWindow, popover.isVisible,
                  abs(popover.frame.midX - anchor.frame.midX) < 70 else {
                print("FAIL  Anchored popover did not open by its button")
                exit(1)
            }
            print("PASS  Native popover at a visible anchor")
            model.beginReview()
            model.setHistory(true)
            model.select(group.items, true)
            model.setAge(days: 14)
            precondition(model.review?.historyEnabled == false && model.review?.selected.allSatisfy { $0.kind == .cache } == true)
            model.showConfirmation()
            let expected = model.review!.selected.space
            model.confirmMove()
            for _ in 0..<120 {
                try await Task.sleep(for: .milliseconds(50))
                if case .done(let receipt) = model.screen {
                    precondition(receipt.moved == expected && receipt.failures == 0 && receipt.changed == 0)
                    print("PASS  The simulated confirmation processed \(expected.count) cache entries")
                    controller.dismiss()
                    app.terminate(nil)
                    return
                }
            }
            print("FAIL  The simulated operation did not complete.")
            exit(1)
        }
        withExtendedLifetime(controller) { app.run() }
    }
}
