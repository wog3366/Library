#if DEBUG
import AVFoundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// GIFs and videos made on the spot, for UI tests and unit tests: a ball going round once. Compiled
/// into Debug builds only.
enum SampleMedia {
    /// Frame `index` of `count`. The upper left corner is marked, to tell how it is turned.
    static func frame(_ index: Int, of count: Int, size: CGSize, hue: CGFloat) -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let colors = [UIColor(hue: hue, saturation: 0.55, brightness: 0.95, alpha: 1).cgColor,
                          UIColor(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.75, brightness: 0.55, alpha: 1).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            let unit = min(size.width, size.height)
            cg.setFillColor(UIColor.white.withAlphaComponent(0.35).cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: unit * 0.18, height: unit * 0.18))
            let angle = 2 * CGFloat.pi * CGFloat(index) / CGFloat(max(count, 1)) - .pi / 2
            let center = CGPoint(x: size.width / 2 + cos(angle) * unit * 0.28, y: size.height / 2 + sin(angle) * unit * 0.28)
            let radius = unit * 0.13
            cg.setFillColor(UIColor.white.cgColor)
            cg.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        return image.cgImage!
    }

    static func gif(size: CGSize, frames: Int = 12, delay: Double = 0.08, hue: CGFloat) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, frames, nil)!
        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
        ] as CFDictionary)
        for index in 0..<frames {
            CGImageDestinationAddImage(destination, frame(index, of: frames, size: size, hue: hue), [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]
            ] as CFDictionary)
        }
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    static func jpeg(_ image: CGImage) -> Data {
        UIImage(cgImage: image).jpegData(compressionQuality: 0.85) ?? Data()
    }

    /// Writes an MP4 of frames of `size` and returns it. `transform` says how players turn them. Its sound
    /// is silence; without `sound` it has no track for it at all. It waits for the encoder, so it is not
    /// for the main thread.
    static func video(size: CGSize, seconds: Double, hue: CGFloat, transform: CGAffineTransform = .identity,
                      sound: Bool = true) throws -> URL {
        struct Failure: Error {}
        let url = URL.temporaryDirectory.appendingPathComponent("sample-\(UUID().uuidString).mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let (width, height) = (Int(size.width), Int(size.height))
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        input.expectsMediaDataInRealTime = false
        input.transform = transform
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ])
        writer.add(input)
        let track = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000
        ])
        if sound { writer.add(track) }
        guard writer.startWriting() else { throw writer.error ?? Failure() }
        writer.startSession(atSourceTime: .zero)
        func waitFor(_ input: AVAssetWriterInput) throws {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? Failure() }
                Thread.sleep(forTimeInterval: 0.002)
            }
        }
        if sound {
            try waitFor(track)
            guard let quiet = silence(seconds: seconds), track.append(quiet) else { throw writer.error ?? Failure() }
            track.markAsFinished()
        }
        let rate = 15
        let count = max(Int(seconds * Double(rate)), 1)
        for index in 0..<count {
            try waitFor(input)
            var buffer: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
                  let buffer else { throw writer.error ?? Failure() }
            CVPixelBufferLockBaseAddress(buffer, [])
            let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            context?.draw(frame(index, of: count, size: size, hue: hue), in: CGRect(origin: .zero, size: size))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(rate)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: seconds, preferredTimescale: 600))
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else { throw writer.error ?? Failure() }
        return url
    }

    /// Sound with nothing to hear, one channel of 16 bits.
    private static func silence(seconds: Double) -> CMSampleBuffer? {
        let count = Int(seconds * 44_100)
        var sound = AudioStreamBasicDescription(
            mSampleRate: 44_100, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0
        )
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &sound, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                       magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        var data: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: count * 2, blockAllocator: nil,
                                           customBlockSource: nil, offsetToData: 0, dataLength: count * 2,
                                           flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &data)
        guard let format, let data,
              CMBlockBufferFillDataBytes(with: 0, blockBuffer: data, offsetIntoDestination: 0, dataLength: count * 2) == noErr
        else { return nil }
        var samples: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: data, formatDescription: format,
                                                             sampleCount: count, presentationTimeStamp: .zero,
                                                             packetDescriptions: nil, sampleBufferOut: &samples)
        return samples
    }
}
#endif
