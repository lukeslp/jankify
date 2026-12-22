import XCTest
@testable import Jankify

@MainActor
final class BridgeControllerTests: XCTestCase {
    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        return directory
    }

    func testShareMessageCreatesExportFileWithExactContents() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let controller = BridgeController(temporaryDirectory: temporaryDirectory)
        let expected = Data("<svg/>".utf8)

        try controller.process([
            "action": "share",
            "payload": [
                "filename": "render.svg",
                "mimeType": "image/svg+xml",
                "base64": expected.base64EncodedString()
            ]
        ])

        let url = try XCTUnwrap(controller.pendingShare?.url)
        XCTAssertEqual(url.lastPathComponent, "render.svg")
        XCTAssertEqual(try Data(contentsOf: url), expected)
    }

    func testCopyMessagePublishesExactText() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let controller = BridgeController(temporaryDirectory: temporaryDirectory)

        try controller.process([
            "action": "copyText",
            "payload": ["text": "ABC 123"]
        ])

        XCTAssertEqual(controller.pendingClipboardText, "ABC 123")
    }

    func testPickImageMessageRequestsPicker() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let controller = BridgeController(temporaryDirectory: temporaryDirectory)

        try controller.process(["action": "pickImage"])

        XCTAssertTrue(controller.isPhotoPickerPresented)
    }

    func testInvalidMessageThrowsWithoutPublishingSideEffects() {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let controller = BridgeController(temporaryDirectory: temporaryDirectory)

        XCTAssertThrowsError(try controller.process(["action": "deleteEverything"]))
        XCTAssertNil(controller.pendingShare)
        XCTAssertNil(controller.pendingClipboardText)
        XCTAssertFalse(controller.isPhotoPickerPresented)
    }

    func testPickedMediaKeepsFileOpenAndAllowsImportsAboveExportLimit() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("clip.mp4")
        try Data([1, 2, 3]).write(to: url)
        let media = try PickedMedia(url: url)
        defer { try? media.handle.close() }
        try FileManager.default.removeItem(at: url)
        XCTAssertEqual(try media.handle.read(upToCount: 3), Data([1, 2, 3]))

        try Data().write(to: url)
        let file = try FileHandle(forWritingTo: url)
        try file.truncate(atOffset: UInt64(ExportPayload.maximumDecodedBytes + 1))
        try file.close()
        let largeMedia = try PickedMedia(url: url)
        defer { try? largeMedia.handle.close() }
        XCTAssertEqual(largeMedia.size, ExportPayload.maximumDecodedBytes + 1)
    }

    func testSniffedMIMETypeDetectsSupportedImageMagic() {
        let gif89a = Data([0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0x00])
        let gif87a = Data([0x47, 0x49, 0x46, 0x38, 0x37, 0x61, 0x00])
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00])
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0])
        let unknown = Data([0x00, 0x01, 0x02, 0x03])

        XCTAssertEqual(BridgeController.sniffedMIMEType(for: gif89a), "image/gif")
        XCTAssertEqual(BridgeController.sniffedMIMEType(for: gif87a), "image/gif")
        XCTAssertEqual(BridgeController.sniffedMIMEType(for: png), "image/png")
        XCTAssertEqual(BridgeController.sniffedMIMEType(for: jpeg), "image/jpeg")
        XCTAssertNil(BridgeController.sniffedMIMEType(for: unknown))
    }
}
