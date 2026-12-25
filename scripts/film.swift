// film.swift <movie> <seconds since 1970 when it began> <log with FILM lines> <folder>: for every FILM line a sheet of
// the frames from there to the next one, ten a second.
import AppKit
import AVFoundation

let arguments = CommandLine.arguments
let asset = AVURLAsset(url: URL(fileURLWithPath: arguments[1]))
let began = Double(arguments[2])!
let folder = URL(fileURLWithPath: arguments[4])
let marks = try String(contentsOfFile: arguments[3], encoding: .utf8).split(separator: "\n").compactMap { line -> (Double, String)? in
    guard let range = line.range(of: "FILM ") else { return nil }
    let parts = line[range.upperBound...].split(separator: " ", maxSplits: 1)
    guard parts.count == 2, let time = Double(parts[0]) else { return nil }
    return (time - began, String(parts[1]))
}
let length = try await asset.load(.duration).seconds
print("length \(length), \(marks.count) marks")
let generator = AVAssetImageGenerator(asset: asset)
generator.appliesPreferredTrackTransform = true
generator.requestedTimeToleranceBefore = .zero
generator.requestedTimeToleranceAfter = .zero
generator.maximumSize = CGSize(width: 440, height: 440)
let step = 0.1
for (index, mark) in marks.enumerated() where mark.1 != "end" {
    let end = min(index + 1 < marks.count ? marks[index + 1].0 : length, mark.0 + 6, length)
    var frames: [(Double, CGImage)] = []
    var time = max(mark.0, 0)
    while time < end {
        if let image = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image { frames.append((time - mark.0, image)) }
        time += step
    }
    guard let first = frames.first?.1 else { print("nothing for \(mark.1)"); continue }
    let columns = 12
    let (width, height) = (first.width, first.height)
    let rows = (frames.count + columns - 1) / columns
    let context = CGContext(data: nil, width: columns * (width + 6), height: rows * (height + 22), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(gray: 0.35, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
    let graphics = NSGraphicsContext(cgContext: context, flipped: false)
    NSGraphicsContext.current = graphics
    for (number, frame) in frames.enumerated() {
        let x = number % columns * (width + 6) + 3
        let y = context.height - (number / columns + 1) * (height + 22) + 2
        context.draw(frame.1, in: CGRect(x: x, y: y, width: frame.1.width, height: frame.1.height))
        NSString(format: "%.1f", frame.0).draw(at: CGPoint(x: x + 4, y: y + height + 2),
                                               withAttributes: [.foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 14)])
    }
    let name = String(format: "%02d-", index) + mark.1.replacingOccurrences(of: " ", with: "-") + ".jpg"
    let data = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: 0.7])!
    try data.write(to: folder.appendingPathComponent(name))
    print("\(name): \(frames.count) frames")
}
