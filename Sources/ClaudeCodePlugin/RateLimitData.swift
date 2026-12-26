import Foundation

struct RateLimitWindow: Sendable, Equatable {
    let usedPercentage: Double
    let resetsAt: Date?

    /// The figure belongs to a window that is already over.
    func isOver(at now: Date) -> Bool {
        guard let resetsAt else { return false }
        return resetsAt <= now
    }
}

/// A weekly window scoped to one model bucket (e.g. Fable), labelled by the server.
struct ModelScopedWindow: Sendable, Equatable, Identifiable {
    let displayName: String
    let window: RateLimitWindow

    var usedPercentage: Double { window.usedPercentage }
    var resetsAt: Date? { window.resetsAt }
    var id: String { displayName }
}

/// One reading of the data file. It holds what the source reported, whatever the time is now;
/// `display(at:staleThreshold:)` turns it into what to show.
struct RateLimitData: Sendable, Equatable {
    /// nil when the source reported no such window.
    let fiveHour: RateLimitWindow?
    let sevenDay: RateLimitWindow?
    let modelScoped: [ModelScopedWindow]
    /// When the source observed these numbers: `rate_limits.fetched_at` when present,
    /// otherwise the data file's modification time.
    let fetchedAt: Date

    func display(at now: Date, staleThreshold: Double) -> UsageDisplay {
        UsageDisplay(
            hasData: true,
            isStale: now.timeIntervalSince(fetchedAt) > staleThreshold,
            fiveHour: fiveHour.flatMap { $0.isOver(at: now) ? nil : $0 },
            sevenDay: sevenDay.flatMap { $0.isOver(at: now) ? nil : $0 },
            modelScoped: modelScoped.filter { !$0.window.isOver(at: now) }
        )
    }
}

/// Everything about the usage that the bar and the popup show. Two equal values look the same, so
/// a new one is worth a redraw only when it differs.
struct UsageDisplay: Sendable, Equatable {
    /// false until the data file has been read once.
    let hasData: Bool
    let isStale: Bool
    /// nil when the source reported no such window, or its reset time has already passed —
    /// both mean "unknown", which must not read as 0%.
    let fiveHour: RateLimitWindow?
    let sevenDay: RateLimitWindow?
    /// Windows whose reset time has passed are left out.
    let modelScoped: [ModelScopedWindow]

    static let empty = UsageDisplay(
        hasData: false,
        isStale: false,
        fiveHour: nil,
        sevenDay: nil,
        modelScoped: []
    )
}

/// Reads the data file, skipping one that has not changed since the last read.
@MainActor
struct RateLimitFile {
    /// Identifies the contents of a file without reading them. The status line script moves a new
    /// file over the old one, so the file number changes even within one modification time.
    private struct Version: Equatable {
        let path: String
        let fileNumber: UInt64
        let size: Int64
        let modifiedSeconds: Int
        let modifiedNanoseconds: Int

        init?(path: String) {
            var info = stat()
            guard stat(path, &info) == 0 else { return nil }
            self.path = path
            fileNumber = info.st_ino
            size = info.st_size
            modifiedSeconds = info.st_mtimespec.tv_sec
            modifiedNanoseconds = info.st_mtimespec.tv_nsec
        }

        var modifiedAt: Date {
            Date(timeIntervalSince1970: Double(modifiedSeconds) + Double(modifiedNanoseconds) / 1e9)
        }
    }

    private var lastRead: Version?

    /// nil when there is nothing new: the file is unchanged, missing, or not valid.
    mutating func readIfChanged(at path: String) -> RateLimitData? {
        // Taken before reading: a file replaced in between is then read again next time.
        guard let version = Version(path: path), version != lastRead,
              let data = FileManager.default.contents(atPath: path)
        else {
            return nil
        }
        lastRead = version
        return RateLimitReader.parse(data, fallbackFetchedAt: version.modifiedAt)
    }
}

@MainActor
enum RateLimitReader {
    static func parse(_ data: Data, fallbackFetchedAt: Date) -> RateLimitData? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rateLimits = json["rate_limits"] as? [String: Any]
        else {
            return nil
        }

        return RateLimitData(
            fiveHour: parseWindow(rateLimits["five_hour"]),
            sevenDay: parseWindow(rateLimits["seven_day"]),
            modelScoped: parseModelScoped(rateLimits["model_scoped"]),
            fetchedAt: parseDate(rateLimits["fetched_at"] as? String) ?? fallbackFetchedAt
        )
    }

    /// nil for a missing or null window, or one without a usage figure.
    private static func parseWindow(_ value: Any?) -> RateLimitWindow? {
        guard let dict = value as? [String: Any],
              let usedPercentage = dict["used_percentage"] as? Double
        else {
            return nil
        }
        return RateLimitWindow(
            usedPercentage: usedPercentage,
            resetsAt: parseDate(dict["resets_at"] as? String)
        )
    }

    /// Per-model weekly windows. Additive — absent for accounts the server emits none for.
    /// Entries without a usage figure are dropped.
    private static func parseModelScoped(_ value: Any?) -> [ModelScopedWindow] {
        guard let entries = value as? [[String: Any]] else {
            return []
        }

        return entries.compactMap { entry in
            guard let displayName = entry["display_name"] as? String, !displayName.isEmpty,
                  let window = parseWindow(entry)
            else {
                return nil
            }
            return ModelScopedWindow(displayName: displayName, window: window)
        }
    }

    private static let fractionalSeconds = dateFormatter([.withInternetDateTime, .withFractionalSeconds])
    private static let wholeSeconds = dateFormatter([.withInternetDateTime])

    private static func dateFormatter(_ options: ISO8601DateFormatter.Options) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = options
        return formatter
    }

    private static func parseDate(_ value: String?) -> Date? {
        guard let value else { return nil }

        if let date = fractionalSeconds.date(from: value) ?? wholeSeconds.date(from: value) {
            return date
        }

        // The usage endpoint emits microsecond precision, which ISO8601DateFormatter
        // rejects; drop the fractional part and retry.
        guard let dot = value.firstIndex(of: "."),
              let fractionEnd = value[dot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" })
        else {
            return nil
        }
        return wholeSeconds.date(from: value.replacingCharacters(in: dot..<fractionEnd, with: ""))
    }
}
