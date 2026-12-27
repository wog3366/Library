import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Library

final class SharedTests: XCTestCase {
    func testApplicationGroupsAreReadFromTheProfilePayload() {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>Name</key><string>Example</string>
        <key>Entitlements</key><dict>
        <key>com.apple.security.application-groups</key>
        <array><string>group.io.github.wog3366.library.ABCDE12345</string></array>
        </dict></dict></plist>
        """
        var data = Data([0x30, 0x82, 0x01, 0xFF, 0x00, 0x06])
        data.append(Data(plist.utf8))
        data.append(Data([0xA0, 0x00, 0x31, 0x82]))
        XCTAssertEqual(AppGroup.applicationGroups(fromProvisioningProfile: data),
                       ["group.io.github.wog3366.library.ABCDE12345"])
        XCTAssertEqual(AppGroup.applicationGroups(fromProvisioningProfile: Data([1, 2, 3])), [])
    }

    func testTeamSuffix() {
        XCTAssertEqual(AppGroup.teamSuffix(in: "io.github.wog3366.library.ABCDE12345"), "ABCDE12345")
        XCTAssertEqual(AppGroup.teamSuffix(in: "io.github.wog3366.library.ABCDE12345.share"), "ABCDE12345")
        XCTAssertNil(AppGroup.teamSuffix(in: "io.github.wog3366.library"))
        XCTAssertNil(AppGroup.teamSuffix(in: "io.github.wog3366.library.share"))
        XCTAssertNil(AppGroup.teamSuffix(in: "io.github.wog3366.library.abcde12345"))
        XCTAssertNil(AppGroup.teamSuffix(in: "com.example.ABCDE12345"))
    }

    func testExifDateWithOffset() throws {
        let date = try XCTUnwrap(ImageFile.parseExifDate("2026:03:01 10:00:00", offset: "+09:00"))
        XCTAssertEqual(date, ISO8601DateFormatter().date(from: "2026-03-01T01:00:00Z"))
        XCTAssertNil(ImageFile.parseExifDate("not a date", offset: nil))
    }

    func testInspectAppliesOrientationAndReadsDate() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        }
        let cgImage = try XCTUnwrap(image.cgImage)
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2025:12:24 20:30:00",
                kCGImagePropertyExifOffsetTimeOriginal: "+09:00",
            ] as [CFString: Any],
        ]
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let url = URL.temporaryDirectory.appendingPathComponent("inspect-\(UUID().uuidString).jpg")
        try (data as Data).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let info = try XCTUnwrap(ImageFile.inspect(url))
        XCTAssertEqual(info.pixelWidth, Int(30 * image.scale), "orientation 6 is displayed rotated")
        XCTAssertEqual(info.pixelHeight, Int(40 * image.scale))
        XCTAssertEqual(info.typeIdentifier, UTType.jpeg.identifier)
        XCTAssertEqual(info.preferredExtension, "jpeg")
        XCTAssertEqual(info.captureDate, ISO8601DateFormatter().date(from: "2025-12-24T11:30:00Z"))
    }

    func testNonImagesAreRejected() throws {
        let url = URL.temporaryDirectory.appendingPathComponent("not-image-\(UUID().uuidString).txt")
        try Data("hello".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(ImageFile.inspect(url))
        XCTAssertThrowsError(try PhotoFiles.adopt(url, move: false))
    }

    /// A picture in Safari that is a link is shared as the page it leads to.
    func testThePictureOfAPage() throws {
        let page = try XCTUnwrap(URL(string: "https://example.com/blog/post.html"))
        func picture(_ html: String) -> String? { PagePicture.address(in: html, of: page)?.absoluteString }
        XCTAssertEqual(picture("""
            <!doctype html><html><head><meta charset="utf-8"><link rel="icon" href="/icon.png">
            <meta name="twitter:image" content="https://example.com/small.jpg">
            <meta property="og:image" content="https://cdn.example.com/a.jpg?w=1200&amp;h=630"/>
            <meta property="og:image" content="https://cdn.example.com/second.jpg"/></head>
            """), "https://cdn.example.com/a.jpg?w=1200&h=630")
        XCTAssertEqual(picture("<META content='../img/b.png' name='twitter:image'>"), "https://example.com/img/b.png")
        XCTAssertEqual(picture("<link rel=image_src href=//img.example.com/c.webp>"), "https://img.example.com/c.webp")
        XCTAssertEqual(picture("<meta property='og:image' content='/写真.jpg'>"), "https://example.com/%E5%86%99%E7%9C%9F.jpg")
        XCTAssertNil(picture("<title>og:image</title><meta property='og:title' content='x.jpg'><img src='d.jpg'>"))
        XCTAssertNil(picture("<meta property='og:image' content=''><meta property='og:image' content='data:image/png;base64,AAAA'>"))
        XCTAssertEqual(picture("""
            <meta property='og:image' content='   '>
            <meta property='og:image' content='file:///private/image.jpg'>
            <meta property='og:image' data-content='/placeholder.png'>
            <meta property='og:image' content=' /cover.jpg '>
            """), "https://example.com/cover.jpg")
        XCTAssertNil(picture("<meta property='og:image' content='#photo'>"))
        XCTAssertNil(picture("<meta property='og:image' content='https://name:pass@example.com/img'>"))
    }

    func testMovieLinksArePreferredToPosters() throws {
        let page = try XCTUnwrap(URL(string: "https://example.com/post"))
        let clips = PagePicture.candidates(in: """
            <meta property="og:image" content="/cover.jpg">
            <meta property="og:video" content="/clip.mp4?v=1&amp;s=2">
            <meta name="twitter:player:stream" content="/clip.mp4?v=1&amp;s=2">
            <video><source src="file:///a.mov"><source src="alternate.mov" type="video/quicktime"></video>
            """, of: page)
        XCTAssertEqual(clips.map(\.absoluteString), ["https://example.com/clip.mp4?v=1&s=2", "https://example.com/alternate.mov"])
        XCTAssertNil(PagePicture.address(in: "<video src='javascript:alert(0)'>", of: page))
        XCTAssertNil(PagePicture.address(in: "<video src='movie.m3u8'>", of: page))
        XCTAssertEqual(PagePicture.address(in: "<video src='/p.mp4'>", of: page)?.lastPathComponent, "p.mp4")
    }

    func testOnlyWebLinksAreDownloaded() throws {
        for link in ["https://example.com/post", "http://example.com:8080/a.gif", "HTTPS://example.com"] {
            XCTAssertTrue(PagePicture.isWebAddress(try XCTUnwrap(URL(string: link))), link)
        }
        for link in ["file:///tmp/photo", "data:image/png;base64,AAAA", "https:/relative", "https://user@example.com/a"] {
            XCTAssertFalse(PagePicture.isWebAddress(try XCTUnwrap(URL(string: link))), link)
        }
    }

    func testFileExtensionFallback() {
        XCTAssertEqual(ImageFile.fileExtension(for: "public.png"), "png")
        XCTAssertEqual(ImageFile.fileExtension(for: "invalid.type.identifier.zzz"), "img")
    }

    func testFolderNamesAreCleaned() {
        XCTAssertEqual(LibraryStore.cleanName("  旅行\n "), "旅行")
        XCTAssertEqual(LibraryStore.cleanName(String(repeating: "あ", count: 80)).count, 60)
        XCTAssertEqual(LibraryStore.cleanName("\u{0007}\t"), "")
    }
}
