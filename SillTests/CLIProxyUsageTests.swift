import Foundation
import Testing

@testable import Sill

/// Reading the usage API of CLIProxyAPI's cpa-plugin-usage plugin, from a response it sent with the emails replaced.
struct CLIProxyUsageTests {
    private static let response = #"""
        {
          "updated_at": "2026-12-05T05:47:24Z",
          "in_use": "work@example.com",
          "accounts": [
            {
              "email": "work@example.com", "plan": "self_serve_business_prolite", "priority": 10, "available": true,
              "windows": [{"label": "7d", "window_seconds": 604800, "used_percent": 38, "reset_at": "2026-12-10T07:37:49Z"}],
              "fetched_at": "2026-12-05T05:47:24Z", "error": null
            },
            {
              "email": "personal@example.com", "plan": "free", "priority": 0, "available": true,
              "windows": [{"label": "30d", "window_seconds": 2592000, "used_percent": 21, "reset_at": "2027-01-01T16:57:15Z"}],
              "fetched_at": "2026-12-05T05:47:24Z", "error": null
            }
          ]
        }
        """#

    @Test func readsTheAccountInUseAndItsWindow() throws {
        let usage = try CLIProxyUsage(from: Data(Self.response.utf8))
        let account = try #require(usage.inUseAccount)
        #expect(account.email == "work@example.com")
        #expect(account.plan == "self_serve_business_prolite")
        #expect(account.windows.count == 1)
        #expect(account.windows[0].usedPercent == 38)
        #expect(account.windows[0].windowMinutes == 10080)
        #expect(account.windows[0].resetsAt == Date(timeIntervalSince1970: 1_796_888_269))
        #expect(account.fetchedAt == Date(timeIntervalSince1970: 1_796_449_644))
    }

    @Test func keepsEveryAccountInTheOrderOfTheResponse() throws {
        let usage = try CLIProxyUsage(from: Data(Self.response.utf8))
        #expect(usage.accounts.map(\.email) == ["work@example.com", "personal@example.com"])
        // 2592000 seconds is a 30-day window.
        #expect(usage.accounts[1].windows[0].windowMinutes == 43200)
    }

    @Test func hasNoAccountInUseWhenNoneIsAvailable() throws {
        let response = #"""
            {"updated_at": "2026-12-05T10:00:00Z", "in_use": null, "accounts": [
              {"email": "a@example.com", "plan": "free", "priority": 0, "available": false, "windows": [],
               "fetched_at": null, "error": null}
            ]}
            """#
        let usage = try CLIProxyUsage(from: Data(response.utf8))
        #expect(usage.inUseAccount == nil)
        #expect(usage.accounts[0].available == false)
        #expect(usage.accounts[0].windows.isEmpty)
    }

    @Test func readsTheResponseBeforeTheFirstFetch() throws {
        let usage = try CLIProxyUsage(from: Data(#"{"updated_at": null, "in_use": null, "accounts": []}"#.utf8))
        #expect(usage.inUseAccount == nil)
        #expect(usage.accounts.isEmpty)
    }

    @Test func readsAWindowWithoutAResetTime() throws {
        let response = #"""
            {"updated_at": "2026-12-05T10:00:00Z", "in_use": "a@example.com", "accounts": [
              {"email": "a@example.com", "plan": "plus", "priority": 0, "available": true,
               "windows": [{"label": "5h", "window_seconds": 18000, "used_percent": 4.5, "reset_at": null}],
               "fetched_at": "2026-12-05T10:00:00Z", "error": null}
            ]}
            """#
        let window = try #require(try CLIProxyUsage(from: Data(response.utf8)).inUseAccount?.windows.first)
        #expect(window.windowMinutes == 300)
        #expect(window.usedPercent == 4.5)
        #expect(window.resetsAt == nil)
    }

    @Test func keepsTheLastUsageOfAnAccountWhoseFetchFailed() throws {
        let response = #"""
            {"updated_at": "2026-12-05T10:05:00Z", "in_use": "a@example.com", "accounts": [
              {"email": "a@example.com", "plan": "plus", "priority": 0, "available": true,
               "windows": [{"label": "7d", "window_seconds": 604800, "used_percent": 12, "reset_at": "2026-12-10T00:00:00Z"}],
               "fetched_at": "2026-12-05T10:00:00Z", "error": "upstream returned 500"}
            ]}
            """#
        let account = try #require(try CLIProxyUsage(from: Data(response.utf8)).inUseAccount)
        #expect(account.error == "upstream returned 500")
        #expect(account.windows.map(\.usedPercent) == [12])
    }

    @Test func rejectsAResponseOfAnotherShape() {
        #expect(throws: DecodingError.self) {
            try CLIProxyUsage(from: Data(#"[{"provider": "codex"}]"#.utf8))
        }
    }
}
