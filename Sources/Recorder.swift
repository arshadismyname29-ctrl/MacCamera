import AVFoundation
import CoreImage

/// Writes finished frames and microphone audio to an MP4. Use from one serial queue only.
final class Recorder {
    let url: URL
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let audio: AVAssetWriterInput?
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let size: CGSize
    private(set) var startTime: CMTime?
    private var lastTime = CMTime.invalid
    var failed: Bool { writer.status == .failed }
    var videoReady: Bool { video.isReadyForMoreMediaData }

    init(url: URL, size: CGSize, audioSettings: [String: Any]?) throws {
        self.url = url
        self.size = size
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        // Fragments keep the video playable even if the Mac loses power while recording.
        writer.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)
        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(6_000_000, Int(size.width * size.height * 7)),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]])
        video.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferMetalCompatibilityKey as String: true])
        writer.add(video)
        if let audioSettings {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            a.expectsMediaDataInRealTime = true
            writer.add(a)
            audio = a
        } else { audio = nil }
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    func append(_ image: CIImage, at time: CMTime) {
        guard writer.status == .writing else { return }
        if startTime == nil { writer.startSession(atSourceTime: time); startTime = time }
        guard video.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool,
              !lastTime.isValid || time > lastTime else { return }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
        guard let pb else { return }
        ciContext.render(image, to: pb, bounds: CGRect(origin: .zero, size: size),
                         colorSpace: CGColorSpace(name: CGColorSpace.itur_709)!)
        if adaptor.append(pb, withPresentationTime: time) { lastTime = time }
    }

    func appendAudio(_ sample: CMSampleBuffer) {
        guard writer.status == .writing, let audio, let startTime, audio.isReadyForMoreMediaData,
              CMSampleBufferGetPresentationTimeStamp(sample) >= startTime else { return }
        audio.append(sample)
    }

    func finish(_ done: @escaping (URL?, Error?) -> Void) {
        guard writer.status == .writing, startTime != nil else {
            let error = writer.error
            if writer.status == .writing { writer.cancelWriting() }
            done(nil, error); return
        }
        video.markAsFinished()
        audio?.markAsFinished()
        writer.finishWriting { [self] in
            writer.status == .completed ? done(url, nil) : done(nil, writer.error)
        }
    }
}
