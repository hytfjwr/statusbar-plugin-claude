@testable import ClaudeCodePlugin
import Foundation
import Testing

@MainActor
final class RateLimitFileTests {
    private let modified = Date(timeIntervalSince1970: 1_800_000_000)
    private let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("RateLimitFileTests-\(UUID().uuidString).json")
    private var file = RateLimitFile()

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    private func write(fiveHour: Int, modifiedAt: Date) throws {
        let json = #"{"rate_limits": {"five_hour": {"used_percentage": \#(fiveHour)}}}"#
        try Data(json.utf8).write(to: url, options: .atomic)
        try setModified(modifiedAt)
    }

    private func setModified(_ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    private func read() -> RateLimitData? {
        file.readIfChanged(at: url.path)
    }

    @Test func readsAnUnchangedFileOnce() throws {
        try write(fiveHour: 10, modifiedAt: modified)
        #expect(read()?.fiveHour?.usedPercentage == 10)
        #expect(read() == nil)
    }

    @Test func readsAFileWithANewModificationTime() throws {
        try write(fiveHour: 10, modifiedAt: modified)
        #expect(read()?.fetchedAt == modified)

        // Without fetched_at the modification time says how fresh the figures are.
        try setModified(modified.addingTimeInterval(60))
        #expect(read()?.fetchedAt == modified.addingTimeInterval(60))
        #expect(read() == nil)
    }

    @Test func readsAReplacedFileWithTheSameSizeAndModificationTime() throws {
        try write(fiveHour: 10, modifiedAt: modified)
        #expect(read()?.fiveHour?.usedPercentage == 10)

        try write(fiveHour: 20, modifiedAt: modified)
        #expect(read()?.fiveHour?.usedPercentage == 20)
    }

    @Test func readsAFileThatAppearsLater() throws {
        #expect(read() == nil)
        try write(fiveHour: 10, modifiedAt: modified)
        #expect(read()?.fiveHour?.usedPercentage == 10)
    }

    @Test func readsAFileThatBecomesReadable() throws {
        try write(fiveHour: 10, modifiedAt: modified)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        #expect(read() == nil)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #expect(read()?.fiveHour?.usedPercentage == 10)
    }

    @Test func readsAnotherPath() throws {
        try write(fiveHour: 10, modifiedAt: modified)
        #expect(read() != nil)

        let link = url.appendingPathExtension("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        defer { try? FileManager.default.removeItem(at: link) }
        #expect(file.readIfChanged(at: link.path)?.fiveHour?.usedPercentage == 10)
    }
}
