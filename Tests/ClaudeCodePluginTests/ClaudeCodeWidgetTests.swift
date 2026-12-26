@testable import ClaudeCodePlugin
import Foundation
import Observation
import StatusBarKit
import Testing

/// Drives the widget the way its timer does, with a data file on disk and a clock set by the test.
/// Serialized: the settings and the toast service are shared by the whole process.
@MainActor
@Suite(.serialized)
final class ClaudeCodeWidgetTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let directory: URL
    private let file: URL
    private let widget = ClaudeCodeWidget()
    private var toasts: [String] = []

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClaudeCodeWidgetTests-\(UUID().uuidString)")
        file = directory.appendingPathComponent("rate_limits.json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        ClaudeCodeSettings.shared.applyConfig([
            "dataFilePath": .string(file.path),
            "barDisplayMode": .string("both"),
            "staleThreshold": .double(120),
            "warningThreshold": .double(50),
            "criticalThreshold": .double(80),
            "toastOnWarning": .bool(true),
            "toastOnCritical": .bool(true),
        ])
        Theme.configure(provider: TestTheme())
        ToastService.shared.configure { [weak self] request in
            self?.toasts.append(request.title)
            return ""
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Replaces the file the way scripts/statusline.sh does: a new file moved over the old one.
    private func write(fiveHour: Double, resetsIn: TimeInterval = 3600, fetchedAt: TimeInterval = 0) throws {
        let iso = ISO8601DateFormatter()
        let json = """
        {"rate_limits": {
            "fetched_at": "\(iso.string(from: start.addingTimeInterval(fetchedAt)))",
            "five_hour": {
                "used_percentage": \(fiveHour),
                "resets_at": "\(iso.string(from: start.addingTimeInterval(resetsIn)))"
            }
        }}
        """
        try Data(json.utf8).write(to: file, options: .atomic)
    }

    /// Runs one timer tick and says whether it made the bar redraw.
    private func tick(at seconds: TimeInterval) -> Bool {
        let redraw = Flag()
        withObservationTracking {
            _ = widget.body()
        } onChange: {
            redraw.isSet = true
        }
        widget.refresh(now: start.addingTimeInterval(seconds))
        return redraw.isSet
    }

    @Test func redrawsOnlyForTheFirstOfEqualReadings() throws {
        try write(fiveHour: 10)

        #expect(tick(at: 0))
        #expect(!tick(at: 10))
        #expect(!tick(at: 20))
    }

    @Test func doesNotRedrawWhenOnlyTheFetchTimeMoves() throws {
        try write(fiveHour: 10)
        #expect(tick(at: 0))

        try write(fiveHour: 10, fetchedAt: 60)
        #expect(!tick(at: 60))
        // Fresh until 180 s: the later fetch time counts although nothing was redrawn for it.
        #expect(!tick(at: 180))
        #expect(!widget.display.isStale)
        #expect(tick(at: 190))
        #expect(widget.display.isStale)
    }

    @Test func redrawsForNewFigures() throws {
        try write(fiveHour: 10)
        #expect(tick(at: 0))

        try write(fiveHour: 11)
        #expect(tick(at: 10))
        #expect(widget.display.fiveHour?.usedPercentage == 11)
    }

    @Test func turnsStaleOnceWithoutANewFile() throws {
        try write(fiveHour: 10)
        #expect(tick(at: 0))

        #expect(!tick(at: 120))
        #expect(!widget.display.isStale)
        #expect(tick(at: 130))
        #expect(widget.display.isStale)
        #expect(!tick(at: 140))
    }

    @Test func turnsAWindowUnknownAtItsResetTimeWithoutANewFile() throws {
        try write(fiveHour: 10, resetsIn: 60)
        #expect(tick(at: 0))

        #expect(!tick(at: 50))
        #expect(widget.display.fiveHour != nil)
        #expect(tick(at: 60))
        #expect(widget.display.fiveHour == nil)
        #expect(!tick(at: 70))
    }

    @Test func keepsTheLastReadingWhenTheFileGoesAway() throws {
        try write(fiveHour: 10)
        #expect(tick(at: 0))

        try FileManager.default.removeItem(at: file)
        #expect(!tick(at: 10))
        #expect(widget.display.fiveHour?.usedPercentage == 10)
        #expect(tick(at: 130))
        #expect(widget.display.isStale)
    }

    @Test func toastsOncePerLevelAndWindow() throws {
        try write(fiveHour: 60)
        _ = tick(at: 0)
        _ = tick(at: 10)
        #expect(toasts == ["Rate Limit Warning"])

        try write(fiveHour: 40)
        _ = tick(at: 20)
        try write(fiveHour: 85)
        _ = tick(at: 30)
        _ = tick(at: 40)
        #expect(toasts == ["Rate Limit Warning", "Rate Limit Critical"])

        try write(fiveHour: 55, resetsIn: 3600 + 5 * 3600, fetchedAt: 50)
        _ = tick(at: 50)
        #expect(toasts == ["Rate Limit Warning", "Rate Limit Critical", "Rate Limit Warning"])
    }

    @Test func doesNotToastForAStaleReading() throws {
        try write(fiveHour: 90)
        _ = tick(at: 130)
        #expect(widget.display.isStale)
        #expect(toasts.isEmpty)
    }
}

/// `onChange` is a `@Sendable` closure, but here it always runs on the main actor, inside `refresh`.
private final class Flag: @unchecked Sendable {
    var isSet = false
}
