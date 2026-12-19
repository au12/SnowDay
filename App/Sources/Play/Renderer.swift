// Snow Day: puts the emulator's picture on screen with Metal, through one of the picture filters.
// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Metal
import QuartzCore
import UIKit
import CoreGraphics

final class Renderer {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let layer: CAMetalLayer
    private var pipeline: MTLRenderPipelineState?
    private var sampler: MTLSamplerState?
    private var texture: MTLTexture?
    private var external: MTLTexture?
    private var flipExternal = false
    private var externalUsed = (0, 0)
    private var lastPixels = [UInt32]()
    private var lastSize = (0, 0)

    var filter: PictureFilter = .sharp
    /// Width over height the picture should be shown at.
    var aspect: Double = 4.0 / 3.0

    private struct Uniforms {
        var source: SIMD2<Float>
        var output: SIMD2<Float>
        var mode: Int32
        var flip: Float
        var crop: SIMD2<Float>
    }

    static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Uniforms { float2 source; float2 output; int mode; float flip; float2 crop; };
    struct VOut { float4 position [[position]]; float2 uv; };
    vertex VOut vmain(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        VOut o;
        o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
        o.uv = float2(p.x, 1.0 - p.y);
        return o;
    }
    // Sharp pixels at any size: each source pixel stays a crisp block, with one output pixel of blending at its
    // edges so uneven scaling doesn't shimmer.
    static float3 sharp(texture2d<float> t, sampler s, float2 uv, float2 src, float2 out, float2 crop) {
        float2 texel = uv * src;
        float2 scale = max(floor(out / src), float2(1.0));
        float2 base = floor(texel);
        float2 f = texel - base;
        float2 range = 0.5 - 0.5 / scale;
        float2 centre = f - 0.5;
        float2 g = (centre - clamp(centre, -range, range)) * scale + 0.5;
        return t.sample(s, (base + g) / src * crop).rgb;
    }
    fragment float4 fmain(VOut in [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]], constant Uniforms &u [[buffer(0)]]) {
        float2 uv = in.uv;
        if (u.flip > 0.5) { uv.y = 1.0 - uv.y; }
        float3 c;
        if (u.mode == 3) {
            c = t.sample(s, uv * u.crop).rgb;
        } else {
            c = sharp(t, s, uv, u.source, u.output, u.crop);
        }
        if (u.mode == 1) {
            // CRT: dark gaps between scan lines and a faint colour stripe per output column.
            float line = 0.5 + 0.5 * cos(6.2831853 * uv.y * u.source.y);
            float gap = mix(0.62, 1.0, pow(line, 0.6));
            float column = fmod(in.position.x, 3.0);
            float3 stripe = float3(column < 1.0 ? 1.0 : 0.86, (column >= 1.0 && column < 2.0) ? 1.0 : 0.86, column >= 2.0 ? 1.0 : 0.86);
            c = c * gap * stripe * 1.28;
        } else if (u.mode == 2) {
            // Handheld LCD: a thin grid between pixels and slightly washed colours.
            float2 g = fract(uv * u.source);
            float grid = smoothstep(0.0, 0.14, g.x) * smoothstep(0.0, 0.14, g.y);
            float grey = dot(c, float3(0.299, 0.587, 0.114));
            c = mix(float3(grey), c, 0.86) * mix(0.72, 1.0, grid) * 1.08;
        }
        return float4(c, 1.0);
    }
    """

    init?(layer: CAMetalLayer) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        self.layer = layer
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        do {
            let library = try device.makeLibrary(source: Renderer.shader, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "vmain")
            descriptor.fragmentFunction = library.makeFunction(name: "fmain")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            log("Metal shader failed to build: \(error)")
            return nil
        }
        let s = MTLSamplerDescriptor()
        s.minFilter = .linear
        s.magFilter = .linear
        s.sAddressMode = .clampToEdge
        s.tAddressMode = .clampToEdge
        sampler = device.makeSamplerState(descriptor: s)
    }

    /// A software frame: BGRA pixels, copied into a texture.
    func upload(_ pixels: UnsafePointer<UInt32>, width: Int, height: Int) {
        if texture == nil || texture!.width != width || texture!.height != height {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
            d.usage = [.shaderRead]
            texture = device.makeTexture(descriptor: d)
        }
        texture?.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: pixels, bytesPerRow: width * 4)
        external = nil
        if lastPixels.count != width * height { lastPixels = [UInt32](repeating: 0, count: width * height) }
        lastPixels.withUnsafeMutableBufferPointer { $0.baseAddress!.update(from: pixels, count: width * height) }
        lastSize = (width, height)
    }

    /// A frame a core drew itself, already in a texture Metal can read.
    /// `usedWidth` and `usedHeight` are the part of the texture the core drew into this frame.
    func show(external texture: MTLTexture, flipped: Bool, usedWidth: Int, usedHeight: Int) {
        external = texture
        flipExternal = flipped
        externalUsed = (min(max(usedWidth, 1), texture.width), min(max(usedHeight, 1), texture.height))
    }

    func present() {
        guard let pipeline, let source = external ?? texture, let drawable = layer.nextDrawable(),
              let buffer = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        let outW = Double(drawable.texture.width), outH = Double(drawable.texture.height)
        let srcW = external != nil ? externalUsed.0 : source.width
        let srcH = external != nil ? externalUsed.1 : source.height
        var w = outH * aspect, h = outH
        if w > outW { w = outW; h = outW / aspect }
        if filter == .sharp || filter == .lcd {
            // Whole-number scaling when it costs less than a tenth of the height: cleaner pixels.
            let whole = floor(h / Double(srcH))
            if whole >= 1, whole * Double(srcH) >= h * 0.9 {
                h = whole * Double(srcH)
                w = h * aspect
            }
        }
        encoder.setViewport(MTLViewport(originX: (outW - w) / 2, originY: (outH - h) / 2, width: w, height: h, znear: 0, zfar: 1))
        var uniforms = Uniforms(source: SIMD2(Float(srcW), Float(srcH)), output: SIMD2(Float(w), Float(h)),
                                mode: Int32([PictureFilter.sharp, .crt, .lcd, .smooth].firstIndex(of: filter) ?? 0),
                                flip: (external != nil && flipExternal) ? 1 : 0,
                                crop: SIMD2(Float(srcW) / Float(source.width), Float(srcH) / Float(source.height)))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentSamplerState(sampler, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    /// The last software frame as a PNG, for save-state thumbnails.
    func thumbnail() -> Data? {
        let (width, height) = lastSize
        guard width > 0, height > 0 else { return nil }
        return lastPixels.withUnsafeBytes { raw -> Data? in
            guard let provider = CGDataProvider(data: Data(raw) as CFData) else { return nil }
            let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            guard let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info, provider: provider, decode: nil,
                                      shouldInterpolate: false, intent: .defaultIntent) else { return nil }
            return UIImage(cgImage: image).pngData()
        }
    }
}
