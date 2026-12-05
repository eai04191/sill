import SwiftUI

/// Every Codex account of CLIProxyAPI, each with its plan and windows, the one in use marked; or how to set up the
/// widget while its `url` or `token` is not set.
struct CLIProxyUsagePopup: View {
    /// The widget the popup was opened from. An open popup resolves its manager from ConfigManager on every reload,
    /// like CalendarPopup, so that it follows a change of `url` or `token` with the bar instead of keeping the manager
    /// it was shown with, which would go on reading the old URL.
    let item: TomlWidgetItem

    @ObservedObject private var configManager = ConfigManager.shared

    /// The only CLIProxyAPI usage widget on the bar, so that changes to its inline settings are followed too. With
    /// several, the popup cannot tell which one it was opened from after their inline settings change (see
    /// `CalendarPopup.followedItem`), so it keeps the inline settings it was opened with.
    private var followedItem: TomlWidgetItem {
        let widgets = configManager.config.rootToml.widgets.displayed.filter { $0.id == item.id }
        return widgets.count == 1 ? widgets[0] : item
    }

    var body: some View {
        if let manager = CLIProxyUsageManager.shared(
            for: ConfigProvider(config: configManager.resolvedWidgetConfig(for: followedItem)))
        {
            AccountModules(manager: manager)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("CLIProxyAPI is not set up")
                Text("Set `url` and `token` under `[widgets.default.usage-cliproxy]` in the config.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .module()
        }
    }
}

extension View {
    /// Like the Control Center, each account is its own glass module instead of sharing one glass panel.
    fileprivate func module() -> some View {
        frame(width: 260, alignment: .leading)
            .padding(Constants.popupPadding)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Constants.popupCornerRadius))
    }
}

private struct AccountModules: View {
    @ObservedObject var manager: CLIProxyUsageManager

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(spacing: Constants.popupModuleSpacing) {
                if let usage = manager.usage, !usage.accounts.isEmpty {
                    ForEach(Array(usage.accounts.enumerated()), id: \.element.id) { index, account in
                        AccountSection(
                            account: account, isInUse: account.email == usage.inUse, showsStatusLink: index == 0,
                            now: context.date
                        )
                        .module()
                    }
                } else {
                    Text("Usage is not available")
                        .foregroundStyle(.secondary)
                        .module()
                }
            }
        }
    }
}

private struct AccountSection: View {
    let account: CLIProxyUsage.Account
    let isInUse: Bool
    /// The status page is the same for every account, so only the first one links to it.
    let showsStatusLink: Bool
    let now: Date

    private let serviceName = "Codex"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            ForEach(Array(account.windows.enumerated()), id: \.offset) { _, window in
                WindowRow(window: window, now: now)
            }
            if let error = account.error {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Could not fetch: \(error)")
                        .fixedSize(horizontal: false, vertical: true)
                    Text(fetchedText)
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            }
        }
        // An account the proxy cannot use is dimmed, and its header says so.
        .opacity(account.available ? 1 : 0.5)
    }

    private var fetchedText: String {
        guard let fetchedAt = account.fetchedAt else {
            return String(localized: "Not fetched yet", comment: "A CLIProxyAPI account whose usage was never fetched.")
        }
        return String(
            localized: "Last fetched \(fetchedAt.formatted(.relative(presentation: .named)))",
            comment: "When the usage of a CLIProxyAPI account was last fetched, e.g. \"Last fetched 10 minutes ago\".")
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image("openai.logo")
                .font(.popupHeading)
            VStack(alignment: .leading, spacing: 0) {
                Text(account.email)
                    .font(.popupHeading)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let plan = account.plan, !plan.isEmpty {
                    Text(plan)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .layoutPriority(-1)
            Spacer(minLength: 0)
            if isInUse {
                Text("In use", comment: "The CLIProxyAPI account that the proxy uses now.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            } else if !account.available {
                Text("Unavailable", comment: "A CLIProxyAPI account that the proxy cannot use.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            if showsStatusLink {
                Link(destination: URL(string: "https://status.openai.com/")!) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.headline)
                        .minimumHitArea()
                }
                .buttonStyle(.plain)
                .help("Open the status page")
                .accessibilityLabel("Open status page for \(serviceName)")
            }
        }
    }
}

/// A window's bar, with its name, usage and reset time below.
private struct WindowRow: View {
    let window: UsageWindow
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            UsageBar(fraction: window.fraction)
                .frame(height: 6)
            HStack {
                Text(window.label)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(-1)
                Spacer(minLength: 4)
                Text(window.percentText)
                    .monospacedDigit()
                if let reset = window.resetDateText(now: now) {
                    Text("· resets \(reset)")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .font(.system(size: 11))
    }
}
