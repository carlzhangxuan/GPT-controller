import AppKit
import ControllerCore
import Metal

enum PadResources {
    static func url(_ file: String) -> URL? {
        AppResource.url("Controller3D/" + file)
    }
}

enum AppResource {
    static func url(_ path: String) -> URL? {
        if let url = Bundle.main.url(forResource: path, withExtension: nil) { return url }
        #if SWIFT_PACKAGE
            guard Bundle.main.bundleURL.pathExtension != "app" else { return nil }
            return Bundle.module.url(forResource: path, withExtension: nil)
        #else
            return URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(path)
        #endif
    }
}

struct PadPose: Equatable {
    var connected = false
    var edge = false
    var paint = SIMD4<Float>(0.93, 0.94, 0.97, 0)
    var keys: Set<PadKey> = []
    var sticks = SIMD4<Float>.zero
    var triggers = SIMD2<Float>.zero
    var angles = SIMD2<Float>.zero
    var reduceMotion = false
    var lightBar: SIMD3<Float>? = nil

    // Keep this layout in sync with Frame in Pad.metal.
    func frame(aspect: Float) -> [SIMD4<Float>] {
        func on(_ key: PadKey) -> Float { keys.contains(key) ? 1 : 0 }
        let squeeze = max(triggers.x, triggers.y)
        let tilt = reduceMotion ? 0 : 0.28 * squeeze
        let pitch = max(-1.4, min(1.6, 0.245 + angles.y + tilt))
        let yaw = angles.x
        let span = 1.91 + abs(sin(yaw)) * 0.30 + abs(sin(pitch)) * 0.14
        let scale = min(1 / span, aspect / 5.85 * 2)
        return [
            SIMD4(pitch, yaw, scale / aspect, scale), paint,
            SIMD4(edge ? 1 : 0, connected ? 1 : 0, 0, 0), sticks,
            SIMD4(triggers.x, triggers.y, on(.l1), on(.r1)),
            SIMD4(on(.triangle), on(.square), on(.cross), on(.circle)),
            SIMD4(on(.up), on(.right), on(.down), on(.left)),
            SIMD4(on(.touch), on(.create), on(.options), 0),
            SIMD4(on(.l3), on(.r3), 0, 0),
            lightBar.map { SIMD4($0, 1) } ?? .zero,
        ]
    }
}

struct PadMesh {
    let data: Data
    let indexOffset: Int
    let indexCount: Int

    init?(_ bytes: Data) {
        guard bytes.count >= 16, bytes.prefix(4) == Data("SC01".utf8) else { return nil }
        func number(_ offset: Int) -> Int {
            bytes.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
        }
        let count = number(4)
        let indices = number(8)
        let offset = 16 + count * 16
        guard count > 0, count <= 65536, indices > 0, indices.isMultiple(of: 3),
            bytes.count == offset + 2 * indices,
            bytes.withUnsafeBytes({ raw in
                raw[offset...].bindMemory(to: UInt16.self).allSatisfy { Int($0) < count }
            })
        else { return nil }
        data = bytes
        indexOffset = offset
        indexCount = indices
    }
}

/// Render stills only when input, camera, size or finish changes. Offscreen
/// rendering keeps the window idle between events and also supplies thumbnails.
actor PadRenderer {
    static let shared = PadRenderer()
    private lazy var pipeline = Pipeline()
    private var target: Target?
    private var thumbnails: [String: CGImage] = [:]

    func image(_ pose: PadPose, width: Int, height: Int, thumbnail: String? = nil) -> CGImage? {
        if let thumbnail, let image = thumbnails[thumbnail] { return image }
        guard !Task.isCancelled, width > 0, height > 0, width <= 2048, height <= 2048,
            let pipeline
        else { return nil }
        if target?.color.width != width || target?.color.height != height {
            target = Target(pipeline, width, height)
        }
        guard let target, let buffer = pipeline.queue.makeCommandBuffer(),
            let encoder = buffer.makeRenderCommandEncoder(descriptor: target.pass)
        else { return nil }
        let frame = pose.frame(aspect: Float(width) / Float(height))
        encoder.setRenderPipelineState(pipeline.state)
        encoder.setDepthStencilState(pipeline.depth)
        encoder.setVertexBuffer(pipeline.mesh, offset: 16, index: 0)
        frame.withUnsafeBytes { data in
            encoder.setVertexBytes(data.baseAddress!, length: data.count, index: 1)
            encoder.setFragmentBytes(data.baseAddress!, length: data.count, index: 1)
        }
        encoder.drawIndexedPrimitives(
            type: .triangle, indexCount: pipeline.indexCount,
            indexType: .uint16, indexBuffer: pipeline.mesh, indexBufferOffset: pipeline.indexOffset)
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        guard buffer.status == .completed, !Task.isCancelled else { return nil }
        var pixels = Data(count: width * height * 4)
        pixels.withUnsafeMutableBytes { data in
            target.color.getBytes(
                data.baseAddress!, bytesPerRow: width * 4,
                from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        let image = CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        if let thumbnail { thumbnails[thumbnail] = image }
        return image
    }

    private struct Pipeline {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let mesh: MTLBuffer
        let indexOffset: Int
        let indexCount: Int
        let state: MTLRenderPipelineState
        let depth: MTLDepthStencilState
        let samples: Int
        init?() {
            guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
                let resource = PadResources.url("Pad.bin"), let source = PadResources.url("Pad.metal"),
                let bytes = try? Data(contentsOf: resource), let model = PadMesh(bytes),
                let mesh = bytes.withUnsafeBytes({
                    device.makeBuffer(
                        bytes: $0.baseAddress!,
                        length: $0.count, options: .storageModeShared)
                }),
                let shader = try? String(contentsOf: source, encoding: .utf8),
                let library = try? device.makeLibrary(source: shader, options: nil)
            else { return nil }
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = library.makeFunction(name: "controllerVertex")
            desc.fragmentFunction = library.makeFunction(name: "controllerMaterial")
            desc.colorAttachments[0].pixelFormat = .rgba8Unorm
            desc.depthAttachmentPixelFormat = .depth32Float
            desc.rasterSampleCount = device.supportsTextureSampleCount(4) ? 4 : 1
            let depth = MTLDepthStencilDescriptor()
            depth.depthCompareFunction = .less
            depth.isDepthWriteEnabled = true
            guard let state = try? device.makeRenderPipelineState(descriptor: desc),
                let depthState = device.makeDepthStencilState(descriptor: depth)
            else { return nil }
            self.device = device
            self.queue = queue
            self.mesh = mesh
            indexCount = model.indexCount
            indexOffset = model.indexOffset
            samples = desc.rasterSampleCount
            self.state = state
            self.depth = depthState
        }
    }

    private struct Target {
        let color: MTLTexture
        let pass: MTLRenderPassDescriptor
        init?(_ pipeline: Pipeline, _ width: Int, _ height: Int) {
            let texture = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba8Unorm,
                width: width, height: height, mipmapped: false)
            texture.usage = .renderTarget
            texture.storageMode = .shared
            guard let color = pipeline.device.makeTexture(descriptor: texture) else { return nil }
            self.color = color
            let pass = MTLRenderPassDescriptor()
            let output = pass.colorAttachments[0]!
            output.clearColor = MTLClearColorMake(0, 0, 0, 0)
            output.loadAction = .clear
            texture.storageMode = .private
            if pipeline.samples > 1 {
                texture.textureType = .type2DMultisample
                texture.sampleCount = pipeline.samples
                guard let msaa = pipeline.device.makeTexture(descriptor: texture) else { return nil }
                output.texture = msaa
                output.resolveTexture = color
                output.storeAction = .multisampleResolve
            } else {
                output.texture = color
                output.storeAction = .store
            }
            texture.pixelFormat = .depth32Float
            guard let depth = pipeline.device.makeTexture(descriptor: texture) else { return nil }
            pass.depthAttachment.texture = depth
            pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.storeAction = .dontCare
            self.pass = pass
        }
    }
}
