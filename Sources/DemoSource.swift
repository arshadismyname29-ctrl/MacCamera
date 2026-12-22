import AVFoundation
import AppKit
import CoreImage

/// A made-up moving picture, used to test the app without a camera (`--demo`, `--selftest`).
enum DemoSource {
    static let size = CGSize(width: 1920, height: 1080)

    static func frame(_ n: Int) -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
        CVPixelBufferLockBaseAddress(pb!, [])
        let c = CGContext(data: CVPixelBufferGetBaseAddress(pb!), width: 1920, height: 1080, bitsPerComponent: 8,
                          bytesPerRow: CVPixelBufferGetBytesPerRow(pb!), space: sRGB,
                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let g = CGGradient(colorsSpace: sRGB, colors: [
            CGColor(red: 0.1, green: 0.35, blue: 0.65, alpha: 1), CGColor(red: 0.95, green: 0.6, blue: 0.4, alpha: 1)] as CFArray, locations: nil)!
        c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 1920, y: 1080), options: [])
        // Red on the left and green on the right, so mirroring can be checked.
        c.setFillColor(CGColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1)); c.fill(CGRect(x: 0, y: 440, width: 200, height: 200))
        c.setFillColor(CGColor(red: 0.1, green: 0.8, blue: 0.2, alpha: 1)); c.fill(CGRect(x: 1720, y: 440, width: 200, height: 200))
        c.setFillColor(CGColor(red: 1, green: 0.85, blue: 0.2, alpha: 1))
        c.fillEllipse(in: CGRect(x: 860 + 250 * sin(Double(n) / 20), y: 250, width: 200, height: 200))
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "DEMO \(n)", attributes: [
            .font: NSFont.boldSystemFont(ofSize: 130), .foregroundColor: NSColor.white]))
        c.textPosition = CGPoint(x: 640, y: 600)
        CTLineDraw(line, c)
        CVPixelBufferUnlockBaseAddress(pb!, [])
        return pb!
    }

    static func tone(start: Int, count: Int) -> CMSampleBuffer {
        var asbd = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 2,
            mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var fmt: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                       magicCookie: nil, extensions: nil, formatDescriptionOut: &fmt)
        let pcm = (0..<count).map { Int16(8000 * sin(Double(start + $0) * 2 * .pi * 440 / 48000)) }
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: count * 2, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: count * 2, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        _ = pcm.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: count * 2) }
        var sb: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: fmt!,
            sampleCount: count, presentationTimeStamp: CMTime(value: Int64(start), timescale: 48000),
            packetDescriptions: nil, sampleBufferOut: &sb)
        return sb!
    }
}

func runSelfTest(_ dir: URL) -> Never {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let p = Processor()
    var bad = 0
    func check(_ name: String, _ ok: Bool, _ note: String = "") { print(ok ? "PASS" : "FAIL", name, note); if !ok { bad += 1 } }
    func pixel(_ i: CIImage, _ x: CGFloat, _ y: CGFloat) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: 4)
        ciContext.render(i, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: sRGB)
        return px
    }
    let f = DemoSource.frame(1)
    let plain = p.process(f, FrameSettings())
    let l = pixel(plain, 50, 540), ml = pixel(Processor.mirrored(plain), 50, 540)
    check("unmirrored keeps red on the left", l[0] > 180 && l[1] < 90, "\(l)")
    check("mirrored puts green on the left", ml[1] > 150 && ml[0] < 90, "\(ml)")
    for (a, w, h) in [(Aspect.full, 1920, 1080), (.fourThree, 1440, 1080), (.square, 1080, 1080), (.vertical, 606, 1080)] {
        for z in [1.0, 2.0, 5.0] {
            let e = p.process(f, FrameSettings(zoom: z, aspect: a)).extent
            check("size \(a.rawValue) zoom \(z)", Int(e.width) == w && Int(e.height) == h && e.origin == .zero, "\(e)")
        }
    }
    for look in Look.allCases {
        let u = dir.appendingPathComponent("look-\(look.rawValue).jpg")
        try? savePhoto(p.process(f, FrameSettings(look: look)), to: u)
        check("photo \(look.rawValue)", FileManager.default.fileExists(atPath: u.path))
    }
    // Pass real pictures after the folder to check Portrait mode.
    for path in CommandLine.arguments.dropFirst(3) {
        guard let src = CIImage(contentsOf: URL(fileURLWithPath: path)) else { continue }
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(src.extent.width), Int(src.extent.height), kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
        ciContext.render(src, to: pb!)
        try? savePhoto(p.process(pb!, FrameSettings(portrait: true), still: true), to: dir.appendingPathComponent("portrait.jpg"))
        check("portrait found a person", p.personFound)
    }
    let url = dir.appendingPathComponent("video.mp4")
    try? FileManager.default.removeItem(at: url)
    do {
        let s = FrameSettings(aspect: .vertical, look: .vivid)
        let r = try Recorder(url: url, size: Processor.outputSize(source: DemoSource.size, aspect: .vertical), audioSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128000])
        for n in 0..<90 {
            while !r.videoReady { usleep(2000) }
            r.append(p.process(DemoSource.frame(n), s), at: CMTime(value: Int64(n), timescale: 30))
            r.appendAudio(DemoSource.tone(start: n * 1600, count: 1600))
            usleep(8000)
        }
        let sem = DispatchSemaphore(value: 0)
        r.finish { u, e in check("video written", u != nil, e.map { "\($0)" } ?? ""); sem.signal() }
        sem.wait()
    } catch { check("video", false, "\(error)") }
    print(bad == 0 ? "ALL PASSED" : "\(bad) FAILED")
    exit(bad == 0 ? 0 : 1)
}
