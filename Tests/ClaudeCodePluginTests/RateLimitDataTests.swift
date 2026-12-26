@testable import ClaudeCodePlugin
import Foundation
import Testing

@MainActor
struct RateLimitDataTests {
    private let fetchedAt = Date(timeIntervalSince1970: 1_800_000_000)

    private func parse(_ json: String) -> RateLimitData? {
        RateLimitReader.parse(Data(json.utf8), fallbackFetchedAt: fetchedAt)
    }

    // MARK: - Parsing

    @Test func readsEveryWindow() throws {
        let data = try #require(parse("""
        {"rate_limits": {
            "fetched_at": "2027-01-15T08:00:10Z",
            "five_hour": {"used_percentage": 42.5, "resets_at": "2027-01-15T09:00:00Z"},
            "seven_day": {"used_percentage": 8, "resets_at": "2027-01-20T09:00:00Z"},
            "model_scoped": [
                {"display_name": "Fable", "used_percentage": 3, "resets_at": "2027-01-20T09:00:00Z"},
                {"display_name": "No figure"},
                {"display_name": "", "used_percentage": 1}
            ]
        }}
        """))

        #expect(data.fetchedAt == Date(timeIntervalSince1970: 1_800_000_010))
        #expect(data.fiveHour == RateLimitWindow(
            usedPercentage: 42.5,
            resetsAt: Date(timeIntervalSince1970: 1_800_003_600)
        ))
        #expect(data.sevenDay?.usedPercentage == 8)
        #expect(data.modelScoped.map(\.displayName) == ["Fable"])
    }

    @Test func usesTheFallbackWhenFetchedAtIsMissing() throws {
        let data = try #require(parse(#"{"rate_limits": {}}"#))
        #expect(data.fetchedAt == fetchedAt)
        #expect(data.fiveHour == nil)
        #expect(data.modelScoped.isEmpty)
    }

    @Test(arguments: ["not json", "{}", #"{"rate_limits": null}"#])
    func rejectsAFileWithoutRateLimits(json: String) {
        #expect(parse(json) == nil)
    }

    @Test(arguments: [
        ("2027-01-15T08:00:00Z", 1_800_000_000.0),
        ("2027-01-15T17:00:00+09:00", 1_800_000_000.0),
        ("2027-01-15T08:00:00.250Z", 1_800_000_000.25),
        // Microseconds, as the usage endpoint writes them.
        ("2027-01-15T08:00:00.123456+00:00", 1_800_000_000.0),
    ])
    func readsResetTimeFormats(value: String, expected: Double) throws {
        let data = try #require(parse(
            #"{"rate_limits": {"five_hour": {"used_percentage": 1, "resets_at": "\#(value)"}}}"#
        ))
        let resetsAt = try #require(data.fiveHour?.resetsAt)
        #expect(abs(resetsAt.timeIntervalSince1970 - expected) < 0.2)
    }

    // MARK: - Display

    @Test func goesStaleOnlyPastTheThreshold() {
        let data = RateLimitData(fiveHour: nil, sevenDay: nil, modelScoped: [], fetchedAt: fetchedAt)

        #expect(!data.display(at: fetchedAt.addingTimeInterval(120), staleThreshold: 120).isStale)
        #expect(data.display(at: fetchedAt.addingTimeInterval(120.1), staleThreshold: 120).isStale)
    }

    @Test func dropsAWindowFromItsResetTimeOn() {
        let reset = fetchedAt.addingTimeInterval(60)
        let window = RateLimitWindow(usedPercentage: 90, resetsAt: reset)
        let open = RateLimitWindow(usedPercentage: 5, resetsAt: nil)
        let data = RateLimitData(
            fiveHour: window,
            sevenDay: open,
            modelScoped: [
                ModelScopedWindow(displayName: "Over", window: window),
                ModelScopedWindow(displayName: "Open", window: open),
            ],
            fetchedAt: fetchedAt
        )

        let before = data.display(at: reset.addingTimeInterval(-0.1), staleThreshold: 120)
        #expect(before.fiveHour == window)
        #expect(before.modelScoped.count == 2)

        let after = data.display(at: reset, staleThreshold: 120)
        #expect(after.fiveHour == nil)
        #expect(after.sevenDay == open)
        #expect(after.modelScoped.map(\.displayName) == ["Open"])
    }
}
