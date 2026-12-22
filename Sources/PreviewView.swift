import CoreImage
import MetalKit
import SwiftUI

final class PreviewView: MTKView, MTKViewDelegate {
    private let commands = metalDevice.makeCommandQueue()!
    private var image: CIImage?

    init() {
        super.init(frame: .zero, device: metalDevice)
        framebufferOnly = false
        colorPixelFormat = .bgra8Unorm
        colorspace = sRGB
        isPaused = true
        enableSetNeedsDisplay = true
        delegate = self
    }
    required init(coder: NSCoder) { fatalError() }

    func show(_ i: CIImage) { image = i; needsDisplay = true }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { needsDisplay = true }

    func draw(in view: MTKView) {
        guard let image, let drawable = currentDrawable, let buffer = commands.makeCommandBuffer() else { return }
        let size = drawableSize
        // The view has the picture's shape already; filling avoids a hairline gap from rounding.
        let k = max(size.width / image.extent.width, size.height / image.extent.height)
        let fitted = image.clampedToExtent().transformed(by: CGAffineTransform(scaleX: k, y: k))
        ciContext.render(fitted, to: drawable.texture, commandBuffer: buffer, bounds: CGRect(origin: .zero, size: size), colorSpace: sRGB)
        buffer.present(drawable)
        buffer.commit()
    }
}

struct Preview: NSViewRepresentable {
    let view: PreviewView
    func makeNSView(context: Context) -> PreviewView { view }
    func updateNSView(_ v: PreviewView, context: Context) {}
}
