import XCTest
@testable import Spk

final class AudioRecorderManagerTests: XCTestCase {
    var tempTapeDir: URL!
    var manager: AudioRecorderManager!

    override func setUp() {
        super.setUp()
        // Isolated temp directory: never touch the user's real tape folder or
        // delete their recorded audio.
        tempTapeDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spk-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempTapeDir, withIntermediateDirectories: true)
        manager = AudioRecorderManager(tapeDirectory: tempTapeDir)
    }

    override func tearDown() {
        manager.stopAllRecordings()
        try? FileManager.default.removeItem(at: tempTapeDir)
        super.tearDown()
    }

    func testUrlForAudioPreventsPathTraversal() {
        let maliciousFilename = "../../../etc/passwd"
        let url = manager.urlForAudio(named: maliciousFilename)
        // The lastPathComponent extraction should strip the traversal
        XCTAssertFalse(url.path.contains("../"))
        XCTAssertEqual(url.lastPathComponent, "passwd")
    }

    func testUrlForAudioReturnsCorrectPath() {
        let filename = "test_audio.m4a"
        let url = manager.urlForAudio(named: filename)
        XCTAssertEqual(url.lastPathComponent, filename)
        XCTAssertTrue(url.path.hasSuffix("/test_audio.m4a"))
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, tempTapeDir.lastPathComponent)
    }

    func testRemoveOrphanedAudioFiles() throws {
        // Create test files
        let file1 = tempTapeDir.appendingPathComponent("test_orphaned_1.m4a")
        let file2 = tempTapeDir.appendingPathComponent("test_referenced_2.m4a")
        try "audio1".write(to: file1, atomically: true, encoding: .utf8)
        try "audio2".write(to: file2, atomically: true, encoding: .utf8)

        // Only file2 is referenced
        manager.removeOrphanedAudioFiles(referencedFilenames: ["test_referenced_2.m4a"])

        XCTAssertFalse(FileManager.default.fileExists(atPath: file1.path), "Orphaned file should be removed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file2.path), "Referenced file should be kept")

        // Cleanup
        try? FileManager.default.removeItem(at: file2)
    }

    func testRemoveOrphanedIgnoresNonM4AFiles() throws {
        let m4aFile = tempTapeDir.appendingPathComponent("test_audio.m4a")
        let txtFile = tempTapeDir.appendingPathComponent("test_notes.txt")
        try "audio".write(to: m4aFile, atomically: true, encoding: .utf8)
        try "notes".write(to: txtFile, atomically: true, encoding: .utf8)

        manager.removeOrphanedAudioFiles(referencedFilenames: [])

        XCTAssertFalse(FileManager.default.fileExists(atPath: m4aFile.path), ".m4a orphaned file should be removed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: txtFile.path), ".txt file should be ignored")

        // Cleanup
        try? FileManager.default.removeItem(at: txtFile)
    }

    func testStopRecordingReturnsNilForUnknownIdentifier() {
        let result = manager.stopRecording(identifier: "nonexistent_identifier")
        XCTAssertNil(result)
    }
}
