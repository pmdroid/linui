#if os(macOS)
    import AppKit
    import CoreVideo
    import LinUIFeatures
    import Metal
    import QuartzCore
    import SwiftUI

    extension LivePictureLayer {
        /// Draws Metal-path frames with `LiveMetalPictureView`.
        static let metal = LivePictureLayer { tileID, frames in
            AnyView(LiveMetalPicture(tileID: tileID, frames: frames))
        }
    }

    /// A live picture drawn by Metal (PAS-3223): each ScreenCaptureKit pixel
    /// buffer is wrapped as a texture through `CVMetalTextureCache`, with no
    /// CPU copy, and drawn into a `CAMetalLayer` the size of the picture.
    struct LiveMetalPicture: NSViewRepresentable {
        let tileID: String
        let frames: LiveWindowFrames

        func makeNSView(context _: Context) -> LiveMetalPictureView {
            let view = LiveMetalPictureView()
            view.attach(tileID: tileID, frames: frames)
            return view
        }

        func updateNSView(_ view: LiveMetalPictureView, context _: Context) {
            view.attach(tileID: tileID, frames: frames)
        }

        static func dismantleNSView(_ view: LiveMetalPictureView, coordinator _: ()) {
            view.detach()
        }
    }

    /// Redraws on every frame it is pushed, and on resize with the frame it
    /// has. Takes no clicks: the input surface above it does.
    final class LiveMetalPictureView: NSView {
        private var tileID: String?
        private weak var frames: LiveWindowFrames?
        private var token: UUID?
        private var metalLayer: CAMetalLayer? {
            layer as? CAMetalLayer
        }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layerContentsRedrawPolicy = .never
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            nil
        }

        override func makeBackingLayer() -> CALayer {
            let layer = CAMetalLayer()
            layer.device = LiveMetalRenderer.shared?.device
            layer.pixelFormat = .bgra8Unorm
            layer.framebufferOnly = true
            layer.isOpaque = true
            layer.maximumDrawableCount = 3
            // A busy GPU drops this frame instead of stalling the main actor.
            layer.allowsNextDrawableTimeout = true
            layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
            return layer
        }

        override func hitTest(_: NSPoint) -> NSView? {
            nil
        }

        func attach(tileID: String, frames: LiveWindowFrames) {
            guard tileID != self.tileID || frames !== self.frames else {
                return
            }
            detach()
            self.tileID = tileID
            self.frames = frames
            token = frames.subscribe(tileID) { [weak self] buffer in
                self?.draw(buffer)
            }
            redraw()
        }

        func detach() {
            if let tileID, let token {
                frames?.unsubscribe(tileID, token: token)
            }
            token = nil
            tileID = nil
            frames = nil
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            updateDrawableSize()
            redraw()
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            updateDrawableSize()
            redraw()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            updateDrawableSize()
            redraw()
        }

        private func updateDrawableSize() {
            guard let metalLayer else {
                return
            }
            let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
            metalLayer.contentsScale = scale
            let size = CGSize(
                width: max(1, (bounds.width * scale).rounded()),
                height: max(1, (bounds.height * scale).rounded())
            )
            if metalLayer.drawableSize != size {
                metalLayer.drawableSize = size
            }
        }

        private func redraw() {
            if let tileID, let buffer = frames?.buffer(for: tileID) {
                draw(buffer)
            }
        }

        private func draw(_ buffer: LiveFrameBuffer) {
            guard window != nil, !isHiddenOrHasHiddenAncestor, bounds.width >= 1, bounds.height >= 1,
                  let metalLayer, let renderer = LiveMetalRenderer.shared
            else {
                return
            }
            let started = CACurrentMediaTime()
            if renderer.draw(buffer.pixelBuffer, in: metalLayer), let tileID {
                frames?.recordDraw(tileID, seconds: CACurrentMediaTime() - started)
            }
        }
    }

    /// The Metal objects all live pictures share: one device, queue,
    /// pipeline and texture cache. Nil when the Mac has no Metal device.
    @MainActor
    final class LiveMetalRenderer {
        static let shared: LiveMetalRenderer? = LiveMetalRenderer()

        let device: any MTLDevice
        private let queue: any MTLCommandQueue
        private let pipeline: any MTLRenderPipelineState
        private let sampler: any MTLSamplerState
        private let textureCache: CVMetalTextureCache

        private init?() {
            guard let device = MTLCreateSystemDefaultDevice(),
                  let queue = device.makeCommandQueue(),
                  let library = try? device.makeLibrary(source: Self.shaderSource, options: nil),
                  let vertex = library.makeFunction(name: "livePictureVertex"),
                  let fragment = library.makeFunction(name: "livePictureFragment")
            else {
                return nil
            }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertex
            descriptor.fragmentFunction = fragment
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            let samplerDescriptor = MTLSamplerDescriptor()
            samplerDescriptor.minFilter = .linear
            samplerDescriptor.magFilter = .linear
            samplerDescriptor.sAddressMode = .clampToEdge
            samplerDescriptor.tAddressMode = .clampToEdge
            var cache: CVMetalTextureCache?
            guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor),
                  let sampler = device.makeSamplerState(descriptor: samplerDescriptor),
                  CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache) ==
                  kCVReturnSuccess,
                  let cache
            else {
                return nil
            }
            self.device = device
            self.queue = queue
            self.pipeline = pipeline
            self.sampler = sampler
            textureCache = cache
        }

        /// Draws the BGRA pixel buffer stretched over the layer. False when
        /// nothing was drawn (no drawable in time, or the buffer isn't one
        /// Metal can wrap).
        func draw(_ pixelBuffer: CVPixelBuffer, in layer: CAMetalLayer) -> Bool {
            var wrapped: CVMetalTexture?
            let status = CVMetalTextureCacheCreateTextureFromImage(
                kCFAllocatorDefault, textureCache, pixelBuffer, nil, .bgra8Unorm,
                CVPixelBufferGetWidth(pixelBuffer), CVPixelBufferGetHeight(pixelBuffer), 0, &wrapped
            )
            guard status == kCVReturnSuccess, let wrapped, let texture = CVMetalTextureGetTexture(wrapped),
                  let drawable = layer.nextDrawable(),
                  let commands = queue.makeCommandBuffer()
            else {
                return false
            }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else {
                return false
            }
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.setFragmentSamplerState(sampler, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            encoder.endEncoding()
            commands.present(drawable)
            // The texture (and through it the IOSurface) must outlive the
            // GPU's read of it.
            let keepAlive = LiveTextureHold(wrapped)
            commands.addCompletedHandler { _ in
                withExtendedLifetime(keepAlive) {}
            }
            commands.commit()
            CVMetalTextureCacheFlush(textureCache, 0)
            return true
        }

        /// A full-view quad; texture y runs down, as in the frame.
        private static let shaderSource = """
        #include <metal_stdlib>
        using namespace metal;

        struct PictureVertex {
            float4 position [[position]];
            float2 coordinate;
        };

        vertex PictureVertex livePictureVertex(uint id [[vertex_id]]) {
            float2 corner = float2(id & 1, id >> 1);
            PictureVertex out;
            out.position = float4(corner.x * 2 - 1, 1 - corner.y * 2, 0, 1);
            out.coordinate = corner;
            return out;
        }

        fragment float4 livePictureFragment(
            PictureVertex in [[stage_in]],
            texture2d<float> picture [[texture(0)]],
            sampler pictureSampler [[sampler(0)]]
        ) {
            return picture.sample(pictureSampler, in.coordinate);
        }
        """
    }

    /// Keeps a `CVMetalTexture` alive into a command buffer's completion
    /// handler, which runs on another thread.
    private final class LiveTextureHold: @unchecked Sendable {
        let texture: CVMetalTexture

        init(_ texture: CVMetalTexture) {
            self.texture = texture
        }
    }
#endif
