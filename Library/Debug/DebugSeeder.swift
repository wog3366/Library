#if DEBUG
import ImageIO
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Builds a sample library for UI tests and screenshots when launched with `-uiTestSeed`.
/// Compiled into Debug builds only; release builds never contain this code.
enum DebugSeeder {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-uiTestSeed")
    }

    /// `-uiTestDark` shows the app in dark appearance for screenshots.
    static var forcedColorScheme: ColorScheme? {
        ProcessInfo.processInfo.arguments.contains("-uiTestDark") ? .dark : nil
    }

    /// `-uiTestDevicePhotos` also shows the Photos app, once the test has allowed it, and puts samples into it.
    static var showsPhotosApp: Bool {
        ProcessInfo.processInfo.arguments.contains("-uiTestDevicePhotos")
    }

    /// `-uiTestFree` shows the free version, which is full with the sample photos.
    static var freePhotos: Int? {
        ProcessInfo.processInfo.arguments.contains("-uiTestFree") ? 38 : nil
    }

    /// Erases the library and settings so every test run starts from the same state.
    static func resetIfRequested() {
        guard isRequested else { return }
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: LibraryPaths.root)
        try? fileManager.removeItem(at: LibraryPaths.thumbnails)
        try? fileManager.removeItem(at: LibraryPaths.online)
        try? GoogleAccount.keychain.write(nil)
        try? AppLock.keychain.write(nil)
        if let domain = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: domain)
        }
    }

    private enum Style {
        case landscape
        case cat
        case sky
        case building
        case abstract
    }

    private struct Theme {
        let name: String?
        let count: Int
        let style: Style
    }

    @MainActor
    static func seedIfRequested(_ store: LibraryStore) {
        guard isRequested else { return }
        seedMedia(store)
        // Created oldest first, so "新しい追加順" lists 旅行 right after 未分類.
        let themes = [
            Theme(name: "メモ", count: 0, style: .abstract),
            Theme(name: "建築", count: 6, style: .building),
            Theme(name: "空", count: 8, style: .sky),
            Theme(name: "猫", count: 9, style: .cat),
            Theme(name: "旅行", count: 12, style: .landscape),
            Theme(name: nil, count: 3, style: .abstract),
        ]
        var folderIDs: [String: UUID] = [:]
        var generator = SeededGenerator(seed: 20261221)
        for (themeIndex, theme) in themes.enumerated() {
            let folderID: UUID?
            if let name = theme.name {
                folderID = store.createFolder(named: name)
                folderIDs[name] = folderID
            } else {
                folderID = store.folders.first { $0.isInbox }?.id
            }
            guard let folderID else { continue }
            var items: [PhotoFiles.Stored] = []
            for index in 0..<theme.count {
                let size = sizes[(index + themeIndex) % sizes.count]
                let taken = Date(timeIntervalSince1970: 1_772_000_000 + Double(themeIndex) * 1_900_000 + Double(index) * 151_000)
                guard let url = makeImage(style: theme.style, size: size, index: index, taken: taken, generator: &generator),
                      var stored = try? PhotoFiles.adopt(url, move: true) else { continue }
                stored.addedAt = Date.now.addingTimeInterval(Double(themeIndex * 100 + index) - 10_000)
                items.append(stored)
            }
            store.addPhotos(items, to: folderID)
        }
        if let travel = folderIDs["旅行"], let sky = folderIDs["空"] {
            store.createPreset(name: "旅行と空", folderIDs: [travel, sky], shuffle: true)
        }
        let all = ["旅行", "猫", "空", "建築"].compactMap { folderIDs[$0] }
        store.createPreset(name: "ぜんぶ", folderIDs: all, shuffle: false)
    }

    /// `-uiTestMedia` adds a folder of GIFs, videos and pictures, the last one on the home screen. It fills
    /// a moment after the launch.
    @MainActor
    private static func seedMedia(_ store: LibraryStore) {
        guard ProcessInfo.processInfo.arguments.contains("-uiTestMedia"),
              let folderID = store.createFolder(named: "動画とGIF") else { return }
        Task {
            let making = Task.detached(priority: .userInitiated) { () -> [PhotoFiles.Stored] in
                var files: [URL] = []
                for number in [1, 2] {
                    let file = URL.temporaryDirectory.appendingPathComponent("seed-\(UUID().uuidString).jpg")
                    try? picture(number: number, size: sizes[number]).map { try SampleMedia.jpeg($0).write(to: file) }
                    files.append(file)
                }
                for hue in [0.55, 0.9] {
                    let file = URL.temporaryDirectory.appendingPathComponent("seed-\(UUID().uuidString).gif")
                    try? SampleMedia.gif(size: CGSize(width: 480, height: 480), hue: hue).write(to: file)
                    files.append(file)
                }
                let (wide, tall) = (CGSize(width: 640, height: 360), CGSize(width: 360, height: 640))
                files += [
                    try? SampleMedia.video(size: tall, seconds: 5, hue: 0.6),
                    try? SampleMedia.video(size: wide, seconds: 5, hue: 0.6, sound: false),
                    // Held upright, as an iPhone records it: wide frames, turned to be shown.
                    try? SampleMedia.video(size: wide, seconds: 5, hue: 0.35,
                                           transform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 360, ty: 0))
                ].compactMap { $0 }
                var items: [PhotoFiles.Stored] = []
                for file in files {
                    guard let item = try? await PhotoFiles.adoptMedia(file, move: true) else { continue }
                    items.append(item)
                }
                return items
            }
            store.addPhotos(await making.value, to: folderID)
        }
    }

    static let sampleAlbum = "旅のアルバム"

    /// Puts four pictures, a GIF and a video into the Photos app and there into an album, unless it is there
    /// from an earlier run: the Photos app of a simulator has only a few pictures.
    static func fillPhotosApp() async {
        let files = await Task.detached(priority: .userInitiated) { () -> [(url: URL, type: PHAssetResourceType)] in
            guard !DeviceReader.albums().contains(where: { $0.title == sampleAlbum }) else { return [] }
            var files: [(url: URL, type: PHAssetResourceType)] = []
            for number in 3...6 {
                let file = URL.temporaryDirectory.appendingPathComponent("device-\(UUID().uuidString).jpg")
                guard let image = picture(number: number, size: sizes[number % sizes.count]),
                      (try? SampleMedia.jpeg(image).write(to: file)) != nil else { continue }
                files.append((file, .photo))
            }
            let gif = URL.temporaryDirectory.appendingPathComponent("device-\(UUID().uuidString).gif")
            if (try? SampleMedia.gif(size: CGSize(width: 480, height: 480), hue: 0.75).write(to: gif)) != nil {
                files.append((gif, .photo))
            }
            if let video = try? SampleMedia.video(size: CGSize(width: 640, height: 360), seconds: 5, hue: 0.45) {
                files.append((video, .video))
            }
            return files
        }.value
        guard !files.isEmpty else { return }
        try? await PHPhotoLibrary.shared().performChanges {
            var made: [PHObjectPlaceholder] = []
            for (index, file) in files.enumerated() {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: file.type, fileURL: file.url, options: nil)
                request.creationDate = Date(timeIntervalSince1970: 1_772_000_000 + Double(index) * 90_000)
                request.isFavorite = index == 1
                if let asset = request.placeholderForCreatedAsset { made.append(asset) }
            }
            PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: sampleAlbum).addAssets(made as NSArray)
        }
        files.forEach { try? FileManager.default.removeItem(at: $0.url) }
    }

    /// Picture `number` in one of the styles, the same every time.
    static func picture(number: Int, size: CGSize) -> CGImage? {
        let styles: [Style] = [.landscape, .sky, .cat, .building, .abstract]
        var generator = SeededGenerator(seed: UInt64(20_261_222 + number * 7919))
        for _ in 0..<number % 7 { _ = generator.nextBool() }
        return draw(styles[number % styles.count], size: size, index: number, generator: &generator)
    }

    private static let sizes = [
        CGSize(width: 1200, height: 900),
        CGSize(width: 900, height: 1200),
        CGSize(width: 1280, height: 720),
        CGSize(width: 1000, height: 1000),
        CGSize(width: 960, height: 1280),
    ]

    // MARK: - Drawing

    private static func draw(_ style: Style, size: CGSize, index: Int, generator: inout SeededGenerator) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        var random = generator
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            switch style {
            case .landscape: drawLandscape(cg, size: size, random: &random)
            case .cat: drawCat(cg, size: size, random: &random)
            case .sky: drawSky(cg, size: size, night: index % 3 == 2, random: &random)
            case .building: drawBuildings(cg, size: size, random: &random)
            case .abstract: drawAbstract(cg, size: size, random: &random)
            }
        }
        generator = random
        return image.cgImage
    }

    private static func makeImage(style: Style, size: CGSize, index: Int, taken: Date,
                                  generator: inout SeededGenerator) -> URL? {
        guard let cgImage = draw(style, size: size, index: index, generator: &generator) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 9 * 3600)
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let exif: [CFString: Any] = [
            kCGImagePropertyExifDateTimeOriginal: formatter.string(from: taken),
            kCGImagePropertyExifOffsetTimeOriginal: "+09:00",
        ]
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.85,
            kCGImagePropertyExifDictionary: exif,
        ]
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        let url = URL.temporaryDirectory.appendingPathComponent("seed-\(UUID().uuidString).jpg")
        do {
            try (data as Data).write(to: url)
            return url
        } catch {
            return nil
        }
    }

    private static func gradient(_ cg: CGContext, _ colors: [UIColor], from start: CGPoint, to end: CGPoint) {
        let cgColors = colors.map(\.cgColor) as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cgColors, locations: nil) else { return }
        cg.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    private static func color(_ hue: CGFloat, _ saturation: CGFloat, _ brightness: CGFloat, _ alpha: CGFloat = 1) -> UIColor {
        UIColor(hue: hue.truncatingRemainder(dividingBy: 1), saturation: saturation, brightness: brightness, alpha: alpha)
    }

    private static func drawLandscape(_ cg: CGContext, size: CGSize, random: inout SeededGenerator) {
        let hue = random.next(in: 0.52...0.64)
        let warm = random.next(in: 0.02...0.12)
        gradient(cg, [color(hue, 0.55, 0.85), color(warm, 0.35, 1.0)], from: .zero, to: CGPoint(x: 0, y: size.height * 0.62))
        let sun = CGPoint(x: size.width * random.next(in: 0.2...0.8), y: size.height * random.next(in: 0.2...0.4))
        cg.setFillColor(color(warm + 0.06, 0.45, 1.0, 0.9).cgColor)
        let radius = size.width * 0.07
        cg.fillEllipse(in: CGRect(x: sun.x - radius, y: sun.y - radius, width: radius * 2, height: radius * 2))
        for layer in 0..<3 {
            let base = size.height * (0.5 + CGFloat(layer) * 0.13)
            cg.setFillColor(color(hue + 0.1 + CGFloat(layer) * 0.05, 0.35 + CGFloat(layer) * 0.15, 0.62 - CGFloat(layer) * 0.16).cgColor)
            cg.move(to: CGPoint(x: 0, y: size.height))
            var x: CGFloat = 0
            cg.addLine(to: CGPoint(x: 0, y: base))
            while x < size.width {
                let step = size.width * random.next(in: 0.12...0.24)
                x += step
                cg.addLine(to: CGPoint(x: x - step / 2, y: base - size.height * random.next(in: 0.05...0.18)))
                cg.addLine(to: CGPoint(x: x, y: base - size.height * random.next(in: 0...0.04)))
            }
            cg.addLine(to: CGPoint(x: size.width, y: size.height))
            cg.closePath()
            cg.fillPath()
        }
    }

    private static func drawCat(_ cg: CGContext, size: CGSize, random: inout SeededGenerator) {
        let hue = random.next(in: 0.0...0.15)
        gradient(cg, [color(hue + 0.05, 0.25, 0.98), color(hue, 0.45, 0.85)], from: .zero, to: CGPoint(x: size.width, y: size.height))
        let fur = random.nextBool() ? color(0.08, 0.6, 0.55) : color(0.0, 0.0, 0.22)
        let unit = min(size.width, size.height)
        let center = CGPoint(x: size.width * random.next(in: 0.4...0.6), y: size.height * 0.6)
        cg.setFillColor(fur.cgColor)
        cg.fillEllipse(in: CGRect(x: center.x - unit * 0.28, y: center.y - unit * 0.05, width: unit * 0.56, height: unit * 0.5))
        let head = CGPoint(x: center.x, y: center.y - unit * 0.14)
        let headRadius = unit * 0.17
        cg.fillEllipse(in: CGRect(x: head.x - headRadius, y: head.y - headRadius, width: headRadius * 2, height: headRadius * 1.9))
        for side: CGFloat in [-1, 1] {
            cg.move(to: CGPoint(x: head.x + side * headRadius * 0.9, y: head.y - headRadius * 0.2))
            cg.addLine(to: CGPoint(x: head.x + side * headRadius * 0.75, y: head.y - headRadius * 1.45))
            cg.addLine(to: CGPoint(x: head.x + side * headRadius * 0.2, y: head.y - headRadius * 0.85))
            cg.closePath()
            cg.fillPath()
        }
        cg.setFillColor(color(0.2, 0.7, 0.9).cgColor)
        for side: CGFloat in [-1, 1] {
            let eye = CGPoint(x: head.x + side * headRadius * 0.42, y: head.y)
            cg.fillEllipse(in: CGRect(x: eye.x - unit * 0.025, y: eye.y - unit * 0.03, width: unit * 0.05, height: unit * 0.06))
        }
    }

    private static func drawSky(_ cg: CGContext, size: CGSize, night: Bool, random: inout SeededGenerator) {
        if night {
            gradient(cg, [color(0.66, 0.8, 0.18), color(0.72, 0.6, 0.42)], from: .zero, to: CGPoint(x: 0, y: size.height))
            cg.setFillColor(UIColor.white.withAlphaComponent(0.85).cgColor)
            for _ in 0..<90 {
                let point = CGPoint(x: size.width * random.next(in: 0...1), y: size.height * random.next(in: 0...0.8))
                let radius = random.next(in: 0.8...2.6)
                cg.fillEllipse(in: CGRect(x: point.x, y: point.y, width: radius, height: radius))
            }
        } else {
            let hue = random.next(in: 0.53...0.6)
            gradient(cg, [color(hue, 0.75, 0.88), color(hue - 0.02, 0.2, 1.0)], from: .zero, to: CGPoint(x: 0, y: size.height))
            for _ in 0..<5 {
                let center = CGPoint(x: size.width * random.next(in: 0...1), y: size.height * random.next(in: 0.15...0.85))
                let width = size.width * random.next(in: 0.2...0.4)
                cg.setFillColor(UIColor.white.withAlphaComponent(random.next(in: 0.55...0.9)).cgColor)
                for puff in 0..<4 {
                    let offset = CGFloat(puff) * width * 0.22
                    let height = width * random.next(in: 0.25...0.4)
                    cg.fillEllipse(in: CGRect(x: center.x - width / 2 + offset, y: center.y - height / 2, width: width * 0.45, height: height))
                }
            }
        }
    }

    private static func drawBuildings(_ cg: CGContext, size: CGSize, random: inout SeededGenerator) {
        let hue = random.next(in: 0.55...0.62)
        gradient(cg, [color(hue, 0.35, 0.95), color(hue + 0.4, 0.15, 0.98)], from: .zero, to: CGPoint(x: 0, y: size.height))
        var x: CGFloat = -size.width * 0.05
        while x < size.width {
            let width = size.width * random.next(in: 0.12...0.22)
            let height = size.height * random.next(in: 0.35...0.85)
            let rect = CGRect(x: x, y: size.height - height, width: width, height: height)
            cg.setFillColor(color(hue + random.next(in: -0.05...0.05), random.next(in: 0.05...0.25), random.next(in: 0.35...0.75)).cgColor)
            cg.fill(rect)
            cg.setFillColor(UIColor.white.withAlphaComponent(0.35).cgColor)
            let window = width / 7
            var wy = rect.minY + window
            while wy < size.height - window * 2 {
                var wx = rect.minX + window
                while wx < rect.maxX - window * 1.5 {
                    cg.fill(CGRect(x: wx, y: wy, width: window, height: window * 1.3))
                    wx += window * 2
                }
                wy += window * 2.4
            }
            x += width + size.width * random.next(in: 0...0.03)
        }
    }

    private static func drawAbstract(_ cg: CGContext, size: CGSize, random: inout SeededGenerator) {
        let hue = random.next(in: 0...1)
        gradient(cg, [color(hue, 0.5, 0.95), color(hue + 0.3, 0.6, 0.7)], from: .zero, to: CGPoint(x: size.width, y: size.height))
        for _ in 0..<7 {
            let radius = min(size.width, size.height) * random.next(in: 0.08...0.3)
            let center = CGPoint(x: size.width * random.next(in: 0...1), y: size.height * random.next(in: 0...1))
            cg.setFillColor(color(hue + random.next(in: 0...0.5), 0.6, 1.0, 0.45).cgColor)
            cg.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
    }
}

/// Deterministic random numbers, so screenshots look the same on every run.
private struct SeededGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func nextValue() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }

    mutating func next(in range: ClosedRange<CGFloat>) -> CGFloat {
        let unit = CGFloat(nextValue() >> 11) / CGFloat(1 << 53)
        return range.lowerBound + (range.upperBound - range.lowerBound) * unit
    }

    mutating func nextBool() -> Bool {
        nextValue() >> 63 == 1
    }
}
#endif
