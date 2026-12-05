#if os(macOS)
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import RatCore

final class OwnerRichContentTests: XCTestCase {
    func testExplicitFileModesRejectUnexpectedTypesAndPaths() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let text = root.appendingPathComponent("chosen file.md")
        try Data("# Fixture".utf8).write(to: text)
        guard case let .fileReference(uri, name, size) = try OwnerAttachmentFile.load(text, mode: .reference) else {
            return XCTFail("Missing resource link")
        }
        XCTAssertTrue(uri.hasSuffix("chosen%20file.md"))
        XCTAssertEqual(name, "chosen file.md")
        XCTAssertEqual(size, 9)
        XCTAssertEqual(try OwnerAttachmentFile.load(text, mode: .context), .embeddedText(uri: uri, text: "# Fixture"))

        let alias = root.appendingPathComponent("alias.txt")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: text)
        let fifo = root.appendingPathComponent("pipe.txt")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        for url in [root, alias, fifo, URL(string: "https://example.invalid/inbound.txt")!] {
            XCTAssertThrowsError(try OwnerAttachmentFile.load(url, mode: .context))
            XCTAssertThrowsError(try OwnerAttachmentFile.load(url, mode: .reference))
        }
        let binary = root.appendingPathComponent("binary.txt")
        try Data([0xff, 0]).write(to: binary)
        XCTAssertThrowsError(try OwnerAttachmentFile.load(binary, mode: .context))
        let oversized = root.appendingPathComponent("over-limit.txt")
        try Data(repeating: 65, count: 65_537).write(to: oversized)
        XCTAssertThrowsError(try OwnerAttachmentFile.load(oversized, mode: .context))
        let document = root.appendingPathComponent("fixture.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: document)
        XCTAssertNoThrow(try OwnerAttachmentFile.load(document, mode: .reference))
        XCTAssertThrowsError(try OwnerAttachmentFile.load(document, mode: .context))
    }

    func testOnlyBoundedPNGAndJPEGAreDecodedFromBytes() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        for (ext, type) in [("png", UTType.png), ("jpeg", UTType.jpeg)] {
            let picked = root.appendingPathComponent("image.\(ext)")
            let fixture = try image(width: 2, type: type)
            try fixture.write(to: picked)
            guard case let .image(data, mime) = try OwnerAttachmentFile.load(picked, mode: .image) else {
                return XCTFail("Missing image attachment")
            }
            XCTAssertEqual(Data(base64Encoded: data), fixture)
            XCTAssertEqual(OwnerInlineImage.decode(base64: data, mimeType: mime)?.width, 2)
            XCTAssertNil(OwnerInlineImage.decode(base64: data, mimeType: "image/svg+xml"))
            XCTAssertNil(OwnerInlineImage.decode(base64: "https://example.invalid/fetch.png", mimeType: mime))
        }
        let spoofed = root.appendingPathComponent("spoofed.png")
        try image(width: 2, type: .jpeg).write(to: spoofed)
        XCTAssertThrowsError(try OwnerAttachmentFile.load(spoofed, mode: .image))
        let oversized = try image(width: 4097, type: .png)
        XCTAssertNil(OwnerInlineImage.decode(base64: oversized.base64EncodedString(), mimeType: "image/png"))
        XCTAssertNil(OwnerInlineImage.decode(base64: String(repeating: "A", count: 1_398_108), mimeType: "image/png"))
    }

    func testMarkdownUsesNativeStylesAndNeverPassesImageURLsToTheRenderer() throws {
        let blocks = OwnerMarkdown.blocks("""
        # Heading

        **bold**, *italic*, `inline`, [site](https://example.invalid),
        [file](file:///tmp/never-open.txt), ![remote](https://example.invalid/never-fetch.png).

        ```swift
        let sample = 1
        ```
        """)
        XCTAssertEqual(blocks.count, 3)
        let paragraph = blocks[1].text
        let runs = Array(paragraph.runs)
        XCTAssertTrue(runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        XCTAssertTrue(runs.contains { $0.inlinePresentationIntent?.contains(.emphasized) == true })
        XCTAssertTrue(runs.contains { $0.inlinePresentationIntent?.contains(.code) == true })
        XCTAssertEqual(runs.compactMap(\.link), [URL(string: "https://example.invalid")!])
        XCTAssertTrue(runs.allSatisfy { $0.imageURL == nil })
        XCTAssertTrue(String(paragraph.characters).contains("remote"))
        guard case .codeBlock(let language) = blocks[2].components.first?.kind else {
            return XCTFail("Missing fenced code")
        }
        XCTAssertEqual(language, "swift")
        XCTAssertEqual(String(blocks[2].text.characters), "let sample = 1\n")
    }

    func testLiveRichChunksKeepOrderAndLegacyTextCoalescesForMarkdown() throws {
        let data = Data("""
        {"id":"test","active":true,"stopping":false,"cursor":4,"dropped":false,"permissions":[],"events":[
          {"kind":"assistant_text","text":"**bo"},
          {"kind":"assistant_text","text":"ld**"},
          {"kind":"rich_content","block":{"source":"assistant","content":{"type":"image","data":"AA==","mimeType":"image/png"}}},
          {"kind":"rich_content","block":{"source":"tool","tool_call_id":"test","content":{"type":"resource_link","name":"file","uri":"file:///tmp/never-open"}}}
        ]}
        """.utf8)
        var live = OwnerLiveTurn()
        live.apply(try JSONDecoder().decode(OwnerTurnPage.self, from: data))
        XCTAssertEqual(live.text, "**bold**")
        let entries = try XCTUnwrap(live.streamingMessage?.content)
        let groups = OwnerContentEntry.displayGroups(entries)
        XCTAssertEqual(groups.map { $0.content?.type }, ["text", "image", "resource_link"])
        XCTAssertEqual(groups[0].content?.text, "**bold**")
        XCTAssertEqual(groups[2].toolCallID, "test")
    }

    @MainActor
    func testAttachmentDraftsStayWithTheExactOwnerIdentity() async {
        let location = OwnerLocation(endpoint: "unix:///private/tmp/rex.sock", hostID: "fixture",
                                     sessionID: "session:fixture", blockID: "block:fixture")
        let first = OwnerIdentity(directory: "/private/tmp/first", location: location, acpSessionID: "first")
        let second = OwnerIdentity(directory: "/private/tmp/second", location: location, acpSessionID: "second")
        let drafts = OwnerAttachmentDrafts()
        let attachment = OwnerPickedAttachment(name: "fixture.txt", summary: "Shares path",
            value: .fileReference(uri: "file:///private/tmp/fixture.txt", name: "fixture.txt", size: 7))
        drafts[first].append(attachment)
        XCTAssertTrue(drafts[second].isEmpty)
        XCTAssertEqual(drafts[first].first?.id, attachment.id)
        drafts[first] = []
        XCTAssertTrue(drafts[first].isEmpty)
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }

    private func image(width: Int, type: UTType) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: 2, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let buffer = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(buffer, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return buffer as Data
    }
}
#endif
