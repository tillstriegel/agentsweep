import SwiftUI

enum Theme {
    static let teal = adaptive(0x087F70, 0x54D8BB)
    static let cache = adaptive(0x14A48C, 0x48CDAE)
    static let history = adaptive(0x5F56BD, 0xA29AED)
    static let other = adaptive(0xB4C0CC, 0x708092)
    static let subtle = Color.primary.opacity(0.055)
    static let surface = adaptive(0xF7F8F9, 0x252629)
    static let card = adaptive(0xFFFFFF, 0x313236)
    static let button = adaptive(0x087D6D, 0x097E70)
    static let line = Color.primary.opacity(0.09)

    static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255,
                           green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

func sizeText(_ bytes: Int64) -> String {
    if bytes == 0 { return "0 KB" }
    let factor: Double
    let unit: String
    switch bytes {
    case 1_000_000_000_000...: (factor, unit) = (1e12, "TB")
    case 1_000_000_000...: (factor, unit) = (1e9, "GB")
    case 1_000_000...: (factor, unit) = (1e6, "MB")
    case 1_000...: (factor, unit) = (1e3, "KB")
    default: return "\(bytes) B"
    }
    let scaled = Double(bytes) / factor
    return scaled.formatted(.number.precision(.fractionLength(0...(scaled < 100 ? 1 : 0)))) + " " + unit
}

func fileCount(_ count: Int) -> String {
    count == 1 ? "1 file" : "\(count.formatted()) files"
}

func signedSize(_ value: Int64) -> String {
    (value < 0 ? "−" : "+") + sizeText(abs(value))
}

func daysText(_ days: Int) -> String { days == 1 ? "1 day" : "\(days) days" }

struct PrimaryAction: View {
    let title: String
    var detail: String? = nil
    var destructive = false
    var symbol: String? = nil
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let symbol { Image(systemName: symbol) }
                Text(title)
                if let detail {
                    Circle().frame(width: 3, height: 3).opacity(0.8)
                    Text(detail).monospacedDigit()
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(enabled ? Color.white : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(enabled ? (destructive ? Theme.adaptive(0xBE3530, 0xC33732) : Theme.button) : Theme.subtle,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    var color: Color = .secondary
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hovered ? .primary : color)
                .frame(width: 26, height: 26)
                .background(hovered ? Theme.subtle : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

struct PageHeader<Trailing: View>: View {
    let title: String
    let back: () -> Void
    @ViewBuilder let trailing: () -> Trailing

    init(_ title: String, back: @escaping () -> Void, @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.title = title
        self.back = back
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 6) {
            IconButton(symbol: "chevron.left", label: "Back", action: back)
            Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 3)
            trailing()
        }
        .padding(.leading, 10)
        .padding(.trailing, 16)
        .frame(height: 48)
        Hairline()
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1) }
}

struct AgentIcon: View {
    let agent: Agent
    var size: CGFloat = 28

    private var style: (String, Color) {
        switch agent {
        case .codex: ("terminal", .blue)
        case .hermes: ("paperplane.fill", .orange)
        case .claude: ("asterisk", .orange)
        case .gemini: ("sparkle", .indigo)
        case .cursor: ("cursorarrow", .primary)
        case .antigravity: ("triangle", .pink)
        case .openCode: ("chevron.left.forwardslash.chevron.right", .indigo)
        case .browsers: ("globe", .cyan)
        case .models: ("cube", .purple)
        case .chatGPT: ("bubble.left.and.bubble.right", Theme.teal)
        case .copilot: ("eyeglasses", .blue)
        case .windsurf: ("wind", Theme.teal)
        case .pi: ("function", .pink)
        case .openClaw: ("pawprint", .red)
        case .droid: ("cpu", .orange)
        default: ("command", Theme.teal)
        }
    }

    var body: some View {
        Image(systemName: style.0)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(style.1)
            .frame(width: size, height: size)
            .background(style.1.opacity(0.1), in: RoundedRectangle(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }
}

struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
    }
}

struct AgeMenu: View {
    let model: SweepModel

    var body: some View {
        Menu {
            ForEach(Retention.options, id: \.self) { days in
                Button {
                    model.setAge(days: days)
                } label: {
                    if model.retention.days == days {
                        Label(daysText(days), systemImage: "checkmark")
                    } else { Text(daysText(days)) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text("Older than \(daysText(model.retention.days))")
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.teal)
        }
        .menuIndicator(.hidden)
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Change the minimum age. This locks logs and chats again.")
    }
}

extension View {
    func card() -> some View {
        background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.7))
    }

    func hint() -> some View {
        font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
