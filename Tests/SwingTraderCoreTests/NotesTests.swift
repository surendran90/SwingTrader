import XCTest
@testable import SwingTraderCore

final class NotesTests: XCTestCase {
    private func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        return d
    }

    func testRoundTripAndMissingFile() throws {
        let url = try tempDir().appendingPathComponent("notes.json")
        XCTAssertEqual(NotesFile.load(from: url), [])
        let notes = [IdeaNote(text: "Line 1\nLine 2 ₹", created: Date(timeIntervalSince1970: 1_800_000_000))]
        try NotesFile.save(notes, to: url)
        XCTAssertEqual(NotesFile.load(from: url), notes)
    }

    func testUnreadableFileIsKept() throws {
        let dir = try tempDir(), url = dir.appendingPathComponent("notes.json")
        try Data("not json".utf8).write(to: url)
        XCTAssertEqual(NotesFile.load(from: url), [])
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(files.count, 1)
        XCTAssertTrue(files[0].contains("unreadable"))
    }
}
