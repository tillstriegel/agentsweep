import SwiftUI

/// A short sample-first tour for the normal, unprivileged AgentSweep workflow.
/// Neither step scans the user's files or opens a macOS permission prompt.
struct OnboardingView: View {
    let model: SweepModel
    @State private var showsHistory = false
    @AccessibilityFocusState private var headingFocused: Bool

    private var isPreview: Bool { model.onboardingStep == .preview }
    private var readableSecondary: Color { Theme.adaptive(0x50545A, 0xC2C5CA) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(nsImage: Artwork.image(size: 24)).accessibilityHidden(true)
                Text("AgentSweep setup").font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(isPreview ? "1 of 2" : "2 of 2").monospacedDigit().foregroundStyle(readableSecondary)
                    .accessibilityLabel(isPreview ? "Step 1 of 2" : "Step 2 of 2")
            }
            .padding(.horizontal, 17)
            .frame(height: 48)
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(isPreview ? "See what’s taking up space" : "You’re in control")
                        .font(.system(size: 23, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($headingFocused)
                    if isPreview { preview } else { privacy }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 17)
                .padding(.vertical, 12)
            }
            Hairline()
            HStack(spacing: 14) {
                if isPreview {
                    Button(model.onboardingPending ? "Skip tour" : "Close tour") { model.finishOnboarding() }
                        .keyboardShortcut(.cancelAction)
                        .help(model.onboardingPending ? "Skip the tutorial and start the usual scan" : "Return to Settings")
                } else {
                    Button("Back") { go(to: .preview) }
                        .keyboardShortcut(.cancelAction)
                }
                PrimaryAction(title: isPreview ? "Continue" : model.onboardingPending ? "Scan my Mac" : "Done",
                              symbol: isPreview ? "arrow.right" : "checkmark") {
                    if isPreview { go(to: .privacy) } else { model.finishOnboarding() }
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .onAppear { headingFocused = true }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Measure agent and development storage from the menu bar, then review what can go.").foregroundStyle(readableSecondary)
            VStack(alignment: .leading, spacing: 8) {
                Text("Example · No files scanned").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(readableSecondary)
                Hairline().accessibilityHidden(true)
                Label(showsHistory ? "Logs & chats stay locked" : "Older caches ready to review",
                      systemImage: showsHistory ? "lock.fill" : "externaldrive")
                    .font(.system(size: 14, weight: .semibold))
                Text(showsHistory ? "You choose whether to include old logs and chats each time."
                     : "640 MB in old Codex caches. Inspect files before choosing what to move.")
                    .foregroundStyle(readableSecondary)
                Button(showsHistory ? "Show cache example" : "Show locked history example") { showsHistory.toggle() }
            }
            .padding(12).card()
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: 10) {
            tip("hand.raised", "No Accessibility or Full Disk Access needed",
                "AgentSweep checks supported local folders it can already read. It leaves inaccessible items alone.")
            tip("lock.shield", "Local by design", "Agent scans read file names and metadata, not conversation contents. Development checks may read source and cache files to verify rebuilds.")
            tip("checkmark.circle", "Review before anything moves", "Scans don’t clean up. Review and confirm before moving files.")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func tip(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .frame(width: 21, height: 20)
                .foregroundStyle(Theme.teal)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).fontWeight(.semibold)
                Text(detail).foregroundStyle(readableSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .card()
    }

    private func go(to step: OnboardingStep) {
        model.showOnboardingStep(step)
        headingFocused = true
    }
}
