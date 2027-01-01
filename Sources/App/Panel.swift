import SwiftUI

struct Panel: View {
    let model: SweepModel
    var height: CGFloat = 600
    static let width: CGFloat = 404
    private var compact: Bool { height < 490 }

    var body: some View {
        content
            .font(.system(size: 13))
            .frame(width: Self.width, height: height, alignment: .top)
            .background(Theme.surface)
            .tint(Theme.teal)
    }

    @ViewBuilder private var content: some View {
        switch model.screen {
        case .overview: Overview(model: model, compact: compact)
        case .development: DevView(model: model, compact: compact)
        case .activity: ActivityView(model: model)
        case .details(let agent, let fromActivity):
            if let entry = model.inventory?.agents.first(where: { $0.agent == agent }) {
                AgentDetails(model: model, entry: entry, fromActivity: fromActivity)
            } else if fromActivity {
                ActivityView(model: model)
            } else {
                Overview(model: model, compact: compact)
            }
        case .review:
            if let review = model.review { ReviewView(model: model, review: review) }
        case .files(let id):
            if let review = model.review, let group = review.groups.first(where: { $0.id == id }) {
                FilesView(model: model, review: review, group: group)
            }
        case .confirmation:
            if let review = model.review { Confirmation(model: model, review: review) }
        case .settings(let fromDevelopment): SettingsView(model: model, fromDevelopment: fromDevelopment)
        case .onboarding: OnboardingView(model: model)
        case .limits: LimitsView(model: model)
        case .moving: MovingView(model: model)
        case .done(let outcome): Receipt(model: model, outcome: outcome)
        }
    }
}
