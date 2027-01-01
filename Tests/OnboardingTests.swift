import Foundation

// Model tests run against isolated preferences and the DEV_PREVIEW scan adapter.
@main
@MainActor
struct OnboardingTests {
    static func main() throws {
        let suite = "AgentSweepOnboardingTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "devAutoScan")
        let model = SweepModel(defaults: defaults)
        model.startAtLaunch()
        guard case .onboarding = model.screen else { fatalError("Fresh installs must show the tour") }
        precondition(model.onboardingPending && model.onboardingStep == .preview)
        model.showOnboardingStep(.privacy)
        model.closePanel()
        guard case .onboarding = model.screen else { fatalError("Closing the menu must preserve the tour") }
        model.refresh()
        model.scanIfDue()
        precondition(model.onboardingStep == .privacy && model.scan == .idle && model.development.scanStatus == nil)
        model.showOnboardingStep(.preview)
        model.finishOnboarding() // Skip and Done both end the tour; neither starts cleanup.
        guard case .overview = model.screen, case .scanning = model.scan else { fatalError("Expected the ordinary first scan") }
        precondition(model.development.scanStatus != nil && model.review == nil)
        precondition(!model.onboardingPending && defaults.bool(forKey: SweepModel.onboardingKey))
        model.finishSampleScan?(Inventory(date: Date(), freeBytes: nil, locations: []))
        precondition(model.scan == .idle)
        for fromDevelopment in [false, true] {
            model.screen = .settings(fromDevelopment: fromDevelopment)
            model.showOnboarding()
            guard case .onboarding = model.screen else { fatalError("Settings must open the tour") }
            precondition(model.onboardingStep == .preview)
            model.showOnboardingStep(.privacy)
            model.finishOnboarding()
            guard case .settings(let origin) = model.screen, origin == fromDevelopment else {
                fatalError("Replay must return to the original Settings context")
            }
            precondition(model.scan == .idle && model.review == nil)
        }
        let relaunched = SweepModel(defaults: defaults)
        relaunched.startAtLaunch()
        guard case .overview = relaunched.screen, case .scanning = relaunched.scan else {
            fatalError("Returning users must retain ordinary launch behavior")
        }
        defaults.removeObject(forKey: SweepModel.onboardingKey)
        let upgraded = SweepModel(defaults: defaults)
        upgraded.startAtLaunch()
        guard case .overview = upgraded.screen, case .scanning = upgraded.scan else {
            fatalError("An existing installation with saved history must not be forced into the tour")
        }
        defaults.removePersistentDomain(forName: suite)
        let finish = SweepModel(defaults: defaults)
        finish.startAtLaunch()
        finish.showOnboardingStep(.privacy)
        finish.finishOnboarding()
        guard case .overview = finish.screen, case .scanning = finish.scan else {
            fatalError("Finishing the privacy step must start normal operation")
        }
        print("PASS  Fresh, skipped and completed tours, scan suppression, replay, upgrade and relaunch")
    }
}
