import SwiftUI

// MARK: - CLIProxyAPI Usage Widget

/// Shows the rate limits of the Codex account that CLIProxyAPI uses now, from the usage API of its cpa-plugin-usage
/// plugin, as a logo, a small bar and "38% 5d" per window.
struct CLIProxyUsageWidget: View {
    /// The widget on the bar, whose config the popup follows.
    let item: TomlWidgetItem
    /// Nil while `url` or `token` is not set, which the widget says instead of hiding.
    let manager: CLIProxyUsageManager?

    @State private var rect: CGRect = .zero

    var body: some View {
        if let manager {
            CLIProxyUsageBar(item: item, manager: manager, rect: $rect)
        } else {
            Image(systemName: "gauge.with.dots.needle.33percent")
                .font(.barText)
                .cliproxyPopupButton(
                    rect: $rect, item: item,
                    value: String(
                        localized: "CLIProxyAPI is not set up",
                        comment: "VoiceOver: the CLIProxyAPI usage widget without its url or token in the config."))
        }
    }
}

/// The account in use, hidden while there is none, its usage has no window or the usage could not be read.
private struct CLIProxyUsageBar: View {
    let item: TomlWidgetItem
    @ObservedObject var manager: CLIProxyUsageManager
    @Binding var rect: CGRect

    var body: some View {
        if let account = manager.usage?.inUseAccount, !account.windows.isEmpty {
            // The time until each window resets is counted down between reads of the API.
            TimelineView(.everyMinute) { context in
                HStack(spacing: 6) {
                    Image("openai.logo")
                        .font(.barText)
                    ForEach(Array(account.windows.enumerated()), id: \.offset) { index, window in
                        if index > 0 {
                            Circle()
                                .frame(width: 3, height: 3)
                                .opacity(0.5)
                        }
                        UsageBar(fraction: window.fraction)
                            .frame(width: 28, height: 4)
                        Text(window.resetText(now: context.date).map { "\(window.percentText) \($0)" } ?? window.percentText)
                            .font(.barText)
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .cliproxyPopupButton(
                    rect: $rect, item: item, value: accessibilitySummary(account.windows, now: context.date))
            }
        }
    }

    /// Reads each window, e.g. "Codex 38% resets in 5d".
    private func accessibilitySummary(_ windows: [UsageWindow], now: Date) -> String {
        let text = windows.map { window in
            window.resetText(now: now).map {
                String(
                    localized: "\(window.percentText) resets in \($0)",
                    comment: "VoiceOver: a rate limit window's usage and the time until it resets, e.g. \"16% resets in 1h\".")
            } ?? window.percentText
        }
        return "Codex \(text.joined(separator: ", "))"
    }
}

extension View {
    /// Makes the widget's content a bar button that opens the CLIProxyAPI usage popup below it.
    fileprivate func cliproxyPopupButton(rect: Binding<CGRect>, item: TomlWidgetItem, value: String) -> some View {
        experimentalConfiguration()
            .frame(maxHeight: .infinity)
            .background(.black.opacity(0.001))
            .background(
                GeometryReader { geometry in
                    Color.clear
                        .onAppear { rect.wrappedValue = geometry.frame(in: .global) }
                        .onChange(of: geometry.frame(in: .global)) { _, newFrame in
                            rect.wrappedValue = newFrame
                        }
                }
            )
            .barWidgetButton(label: "CLIProxyAPI usage", value: value) {
                MenuBarPopup.show(rect: rect.wrappedValue, id: "usage-cliproxy", providesGlassModules: true) {
                    CLIProxyUsagePopup(item: item)
                }
            }
    }
}
