import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Metal
import Vision

enum Aspect: String, CaseIterable, Identifiable {
    case full = "Full", fourThree = "4:3", square = "1:1", vertical = "9:16"
    var id: String { rawValue }
    var ratio: CGFloat? {
        switch self {
        case .full: return nil
        case .fourThree: return 4.0 / 3.0
        case .square: return 1
        case .vertical: return 9.0 / 16.0
        }
    }
}

enum Look: String, CaseIterable, Identifiable {
    case original = "Original", vivid = "Vivid", warm = "Warm", cool = "Cool", film = "Film"
    case chrome = "Chrome", fade = "Fade", mono = "Mono", noir = "Noir"
    var id: String { rawValue }

    func apply(_ i: CIImage) -> CIImage {
        func temperature(_ target: CGFloat) -> CIImage {
            i.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: target, y: 0)])
        }
        switch self {
        case .original: return i
        case .vivid:
            return i.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.7])
                .applyingFilter("CIColorControls", parameters: ["inputContrast": 1.07, "inputSaturation": 1.1])
        case .warm: return temperature(5200)
        case .cool: return temperature(8200)
        case .film: return i.applyingFilter("CIPhotoEffectTransfer")
        case .chrome: return i.applyingFilter("CIPhotoEffectChrome")
        case .fade: return i.applyingFilter("CIPhotoEffectFade")
        case .mono: return i.applyingFilter("CIPhotoEffectMono")
        case .noir: return i.applyingFilter("CIPhotoEffectNoir")
        }
    }
}

struct FrameSettings {
    var zoom: CGFloat = 1
    var aspect: Aspect = .full
    var look: Look = .original
    var exposure: Double = 0
    var portrait = false
    var mirrorPreview = true
    var saveMirrored = false
}

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
let metalDevice = MTLCreateSystemDefaultDevice()!
let ciContext = CIContext(mtlDevice: metalDevice, options: [.cacheIntermediates: false])

/// Turns a raw camera frame into the finished picture. Preview, photos and video all use this.
final class Processor {
    private let live = Processor.request(.balanced)
    private let sequence = VNSequenceRequestHandler()
    private(set) var personFound = true

    private static func request(_ q: VNGeneratePersonSegmentationRequest.QualityLevel) -> VNGeneratePersonSegmentationRequest {
        let r = VNGeneratePersonSegmentationRequest()
        r.qualityLevel = q
        r.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return r
    }

    static func outputSize(source: CGSize, aspect: Aspect) -> CGSize {
        var s = source
        if let r = aspect.ratio {
            s = source.width / source.height > r
                ? CGSize(width: source.height * r, height: source.height)
                : CGSize(width: source.width, height: source.width / r)
        }
        // Video encoders need even dimensions.
        return CGSize(width: floor(s.width / 2) * 2, height: floor(s.height / 2) * 2)
    }

    func process(_ buffer: CVPixelBuffer, _ s: FrameSettings, still: Bool = false) -> CIImage {
        var img = CIImage(cvPixelBuffer: buffer)
        if s.portrait { img = blurBackground(img, buffer, still: still) }
        if s.exposure != 0 { img = img.applyingFilter("CIExposureAdjust", parameters: ["inputEV": s.exposure]) }

        let src = img.extent
        let out = Self.outputSize(source: src.size, aspect: s.aspect)
        let crop = CGRect(x: src.midX - out.width / s.zoom / 2, y: src.midY - out.height / s.zoom / 2,
                          width: out.width / s.zoom, height: out.height / s.zoom)
        let target = CGRect(origin: .zero, size: out)
        img = img.clampedToExtent()
            .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
            .transformed(by: CGAffineTransform(scaleX: s.zoom, y: s.zoom), highQualityDownsample: false)
            .cropped(to: target)
        return s.look.apply(img).cropped(to: target)
    }

    static func mirrored(_ i: CIImage) -> CIImage {
        i.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: i.extent.width, ty: 0))
    }

    private func blurBackground(_ img: CIImage, _ buffer: CVPixelBuffer, still: Bool) -> CIImage {
        let req = still ? Self.request(.accurate) : live
        try? sequence.perform([req], on: buffer)
        guard let maskBuffer = req.results?.first?.pixelBuffer else { personFound = false; return img }
        var mask = CIImage(cvPixelBuffer: maskBuffer)

        var px = [UInt8](repeating: 0, count: 4)
        let avg = mask.applyingFilter("CIAreaAverage", parameters: ["inputExtent": CIVector(cgRect: mask.extent)])
        ciContext.render(avg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                         format: .RGBA8, colorSpace: nil)
        personFound = px[0] > 3
        guard personFound else { return img }

        mask = mask.transformed(by: CGAffineTransform(scaleX: img.extent.width / mask.extent.width,
                                                      y: img.extent.height / mask.extent.height))
        let blurred = img.clampedToExtent()
            .applyingGaussianBlur(sigma: img.extent.width / 110).cropped(to: img.extent)
        return img.applyingFilter("CIBlendWithRedMask", parameters: [
            "inputBackgroundImage": blurred, "inputMaskImage": mask]).cropped(to: img.extent)
    }
}
