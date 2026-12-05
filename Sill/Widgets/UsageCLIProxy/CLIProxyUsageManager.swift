import Combine
import Foundation
import os

// MARK: - Usage Model

/// The response of the usage API of CLIProxyAPI's cpa-plugin-usage plugin: the rate limits of the Codex accounts the
/// proxy uses, as the proxy last fetched them.
struct CLIProxyUsage: Equatable {
    struct Account: Equatable, Identifiable {
        let email: String
        /// The plan as the service names it, e.g. "self_serve_business_prolite".
        let plan: String?
        /// Whether the proxy can use the account; the one in use is the available account with the highest priority.
        let available: Bool
        let windows: [UsageWindow]
        /// When the account's usage was last fetched; kept when a later fetch fails.
        let fetchedAt: Date?
        /// Why the last fetch failed, with the usage of the fetch before it kept.
        let error: String?

        var id: String { email }
    }

    /// The email of the account the proxy uses now, or nil when no account is available or none was fetched yet.
    let inUse: String?
    let accounts: [Account]

    /// The account in use, which the bar shows.
    var inUseAccount: Account? {
        inUse.flatMap { email in accounts.first { $0.email == email } }
    }

    private struct Response: Decodable {
        struct Account: Decodable {
            struct Window: Decodable {
                let windowSeconds: Int
                let usedPercent: Double
                let resetAt: Date?
            }

            let email: String
            let plan: String?
            let available: Bool
            let windows: [Window]
            let fetchedAt: Date?
            let error: String?
        }

        let inUse: String?
        let accounts: [Account]
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = try? Date(text, strategy: .iso8601) { return date }
            if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an RFC 3339 date: \(text)")
        }
        return decoder
    }()

    /// Reads the body of a 200 response.
    init(from data: Data) throws {
        let response = try Self.decoder.decode(Response.self, from: data)
        inUse = response.inUse
        accounts = response.accounts.map { account in
            Account(
                email: account.email,
                plan: account.plan,
                available: account.available,
                // Named by its length like CodexBar's windows, e.g. "Weekly" for 604800 seconds.
                windows: account.windows.map {
                    UsageWindow(usedPercent: $0.usedPercent, windowMinutes: $0.windowSeconds / 60, resetsAt: $0.resetAt)
                },
                fetchedAt: account.fetchedAt,
                error: account.error)
        }
    }
}

// MARK: - Usage Manager

/// Reads the usage from CLIProxyAPI's usage API once a minute, and publishes it.
final class CLIProxyUsageManager: ObservableObject {
    private static let inUse = SharedWhileInUse<CLIProxyUsageManager>()

    /// One manager for the widgets and popup with the same `url` and `token`, or nil when either is not set. Changing
    /// them in the config makes a new manager, which reads with the new ones.
    static func shared(for configProvider: ConfigProvider) -> CLIProxyUsageManager? {
        guard let text = configProvider.config["url"]?.stringValue,
            let url = URL(string: text), url.scheme == "https" || url.scheme == "http", url.host() != nil,
            let token = configProvider.config["token"]?.stringValue, !token.isEmpty
        else { return nil }
        return inUse.instance(for: "\(url.absoluteString)\n\(token)") { CLIProxyUsageManager(url: url, token: token) }
    }

    /// The last usage read, or nil while none was read or once a read failed.
    @Published private(set) var usage: CLIProxyUsage?

    private let request: URLRequest
    private var task: URLSessionDataTask?
    private var timer: AnyCancellable?

    /// The proxy fetches the usage from the service every 5 minutes and answers with the last one fetched, so reading
    /// it more often only bounds how late a new value shows and costs the service nothing.
    private static let pollInterval: TimeInterval = 60
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    private init(url: URL, token: String) {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        self.request = request
        timer = Timer.publish(every: Self.pollInterval, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.refresh() }
        refresh()
    }

    deinit {
        task?.cancel()
    }

    private func refresh() {
        guard task == nil else { return }
        let task = Self.session.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.task = nil
                self.receive(data: data, response: response, error: error)
            }
        }
        self.task = task
        task.resume()
    }

    /// The URL is logged without the token, which goes only in the header.
    private func receive(data: Data?, response: URLResponse?, error: Error?) {
        let host = request.url?.host() ?? "unknown"
        let usage: CLIProxyUsage?
        if let error {
            Logger.cliproxyUsage.error("Could not read the usage from \(host, privacy: .public): \(String(describing: error), privacy: .public)")
            usage = nil
        } else if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
            Logger.cliproxyUsage.error("\(host, privacy: .public) answered the usage request with status \(status, privacy: .public)")
            usage = nil
        } else {
            do {
                usage = try CLIProxyUsage(from: data ?? Data())
            } catch {
                Logger.cliproxyUsage.error(
                    "\(host, privacy: .public) sent usage that could not be read (\(data?.count ?? 0, privacy: .public) bytes): \(String(describing: error), privacy: .public)"
                )
                usage = nil
            }
        }
        if self.usage != usage {
            self.usage = usage
        }
    }
}
