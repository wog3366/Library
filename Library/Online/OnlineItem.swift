import Foundation
import UniformTypeIdentifiers

/// A picture or video found in the connected account, as `LibraryStore.applyOnline` records it.
struct OnlineItem: Sendable, Equatable {
    /// What it is in that account, and which part of the account that is.
    let key: String
    let kind: MediaKind
    /// The extension its file gets here: AVFoundation goes by it.
    let fileExtension: String
    var pixelWidth = 0
    var pixelHeight = 0
    /// Length of a video in seconds; 0 when Google does not say.
    var duration: Double = 0
    /// When it was put in the account; nil when Google does not say (Google Photos).
    var addedAt: Date?
    var takenAt: Date?
    var fileSize = 0
    /// The address of its pictures, which works for about an hour (`OnlineMedia` keeps it).
    var link: String?
}

extension OnlineItem {
    static let drivePrefix = "drive:"
    static let photosPrefix = "photos:"
    /// Not from an account, but from the Photos app (`DevicePhoto`).
    static let devicePrefix = "device:"

    /// The name of the photo in the account itself.
    static func name(in key: String) -> String {
        key.split(separator: ":", maxSplits: 1).last.map(String.init) ?? key
    }

    /// Pictures that ImageIO cannot read, among the types Google calls pictures.
    private static let unreadable: Set<String> = ["image/svg+xml", "image/vnd.dwg", "image/vnd.dxf", "image/x-xcf"]

    static func kind(of mimeType: String) -> MediaKind? {
        if unreadable.contains(mimeType) { return nil }
        if mimeType == "image/gif" { return .animation }
        if mimeType.hasPrefix("image/") { return .image }
        return mimeType.hasPrefix("video/") ? .video : nil
    }

    static func fileExtension(for mimeType: String, named name: String?) -> String {
        if let known = UTType(mimeType: mimeType)?.preferredFilenameExtension { return known.lowercased() }
        let own = ((name ?? "") as NSString).pathExtension.lowercased()
        let isPlain = !own.isEmpty && own.count <= 5 && own.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return isPlain ? own : (mimeType.hasPrefix("video/") ? "mp4" : "jpg")
    }

    /// Nil for a file that cannot be shown.
    init?(_ file: DriveFile) {
        guard let kind = Self.kind(of: file.mimeType) else { return nil }
        key = Self.drivePrefix + file.id
        self.kind = kind
        fileExtension = Self.fileExtension(for: file.mimeType, named: file.name)
        addedAt = GoogleDate.parse(file.createdTime)
        fileSize = file.size.flatMap { Int($0) } ?? 0
        link = file.thumbnailLink
        if kind == .video {
            pixelWidth = file.videoMediaMetadata?.width ?? 0
            pixelHeight = file.videoMediaMetadata?.height ?? 0
            duration = (file.videoMediaMetadata?.durationMillis).flatMap { Double($0) }.map { $0 / 1000 } ?? 0
        } else {
            let picture = file.imageMediaMetadata
            let isTurned = (picture?.rotation ?? 0) % 2 != 0
            pixelWidth = (isTurned ? picture?.height : picture?.width) ?? 0
            pixelHeight = (isTurned ? picture?.width : picture?.height) ?? 0
            takenAt = picture?.time.flatMap { ImageFile.parseExifDate($0, offset: nil) }
        }
    }

    init?(_ item: PickedItem) {
        guard let file = item.mediaFile, let link = file.baseUrl, let mimeType = file.mimeType,
              let kind = item.type == "VIDEO" ? MediaKind.video : Self.kind(of: mimeType) else { return nil }
        key = Self.photosPrefix + item.id
        self.kind = kind
        // Google Photos gives every video as an MP4.
        fileExtension = kind == .video ? "mp4" : Self.fileExtension(for: mimeType, named: file.filename)
        takenAt = GoogleDate.parse(item.createTime)
        pixelWidth = file.mediaFileMetadata?.width ?? 0
        pixelHeight = file.mediaFileMetadata?.height ?? 0
        self.link = link
    }
}

// MARK: - As Google writes them

/// A file in Google Drive, with the fields Library asks for.
struct DriveFile: Decodable, Sendable {
    struct Picture: Decodable, Sendable {
        let width: Int?
        let height: Int?
        /// Quarter turns clockwise.
        let rotation: Int?
        let time: String?
    }

    struct Video: Decodable, Sendable {
        let width: Int?
        let height: Int?
        let durationMillis: String?
    }

    static let fields = "id,name,mimeType,createdTime,size,thumbnailLink,"
        + "imageMediaMetadata(width,height,rotation,time),videoMediaMetadata(width,height,durationMillis)"

    let id: String
    let name: String?
    let mimeType: String
    let createdTime: String?
    let size: String?
    let thumbnailLink: String?
    let imageMediaMetadata: Picture?
    let videoMediaMetadata: Video?
}

/// A photo or video chosen in Google Photos.
struct PickedItem: Decodable, Sendable {
    struct File: Decodable, Sendable {
        struct Metadata: Decodable, Sendable {
            let width: Int?
            let height: Int?
        }

        let baseUrl: String?
        let mimeType: String?
        let filename: String?
        let mediaFileMetadata: Metadata?
    }

    let id: String
    let createTime: String?
    let type: String?
    let mediaFile: File?
}

/// One choice made in Google Photos: the page to make it on, and later the photos chosen.
struct PickerSession: Decodable, Sendable {
    struct Polling: Decodable, Sendable {
        let pollInterval: String?
        let timeoutIn: String?
    }

    let id: String
    let pickerUri: String?
    let pollingConfig: Polling?
    let expireTime: String?
    let mediaItemsSet: Bool?

    /// How long to wait before asking again whether the choice was made.
    var pollSeconds: Double {
        min(max(GoogleDate.seconds(pollingConfig?.pollInterval) ?? 3, 0.5), 10)
    }

    /// Google no longer waits for the choice.
    var hasTimedOut: Bool { GoogleDate.seconds(pollingConfig?.timeoutIn) == 0 }
}

enum GoogleDate {
    /// "2026-12-22T08:30:00.123456Z", with any number of decimals or none.
    static func parse(_ text: String?) -> Date? {
        guard let text else { return nil }
        guard let point = text.firstIndex(of: ".") else { return try? Date(text, strategy: .iso8601) }
        let decimals = text[point...].dropFirst().prefix { $0.isNumber }
        let zone = text[decimals.endIndex...]
        guard let whole = try? Date(String(text[..<point]) + zone, strategy: .iso8601) else { return nil }
        return whole + (Double("0." + decimals) ?? 0)
    }

    /// "3.5s"
    static func seconds(_ text: String?) -> Double? {
        guard let text, text.hasSuffix("s") else { return nil }
        return Double(text.dropLast())
    }
}
