// Snow Day: an OpenGL ES 3 context for the cores that draw with it (GLideN64, SwanStation's hardware renderer).
// The core draws into a framebuffer whose colour buffer is shared memory, and Metal reads the same memory as a
// texture, so nothing is copied on the way to the screen.
// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import CoreVideo
import Metal
import OpenGLES

final class GLVideo {
    let context: EAGLContext
    private let device: MTLDevice
    private var glCache: CVOpenGLESTextureCache?
    private var metalCache: CVMetalTextureCache?
    private var pixelBuffer: CVPixelBuffer?
    private var glTexture: CVOpenGLESTexture?
    private var metalRef: CVMetalTexture?
    private(set) var metalTexture: MTLTexture?
    private var fbo: GLuint = 0
    private var depthBuffer: GLuint = 0
    private(set) var width = 0
    private(set) var height = 0
    private let depth: Bool
    private let stencil: Bool

    init?(device: MTLDevice, depth: Bool, stencil: Bool) {
        guard let context = EAGLContext(api: .openGLES3) else { return nil }
        self.context = context
        self.device = device
        self.depth = depth
        self.stencil = stencil
        guard CVOpenGLESTextureCacheCreate(kCFAllocatorDefault, nil, context, nil, &glCache) == kCVReturnSuccess,
              CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &metalCache) == kCVReturnSuccess else { return nil }
    }

    func makeCurrent() { EAGLContext.setCurrent(context) }

    var framebuffer: UInt { UInt(fbo) }

    /// Builds (or rebuilds) the framebuffer at this size. Call with the context current.
    @discardableResult
    func resize(width: Int, height: Int) -> Bool {
        guard width > 0, height > 0, let glCache, let metalCache else { return false }
        if width == self.width, height == self.height, fbo != 0 { return true }
        glTexture = nil
        metalRef = nil
        metalTexture = nil
        CVOpenGLESTextureCacheFlush(glCache, 0)
        let attributes: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
            kCVPixelBufferOpenGLESCompatibilityKey: true,
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer else { return false }
        var texture: CVOpenGLESTexture?
        guard CVOpenGLESTextureCacheCreateTextureFromImage(kCFAllocatorDefault, glCache, buffer, nil, GLenum(GL_TEXTURE_2D), GL_RGBA,
                                                           GLsizei(width), GLsizei(height), GLenum(GL_BGRA), GLenum(GL_UNSIGNED_BYTE), 0, &texture) == kCVReturnSuccess,
              let texture else { return false }
        var metal: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, metalCache, buffer, nil, .bgra8Unorm, width, height, 0, &metal) == kCVReturnSuccess,
              let metal, let metalTexture = CVMetalTextureGetTexture(metal) else { return false }

        glBindTexture(CVOpenGLESTextureGetTarget(texture), CVOpenGLESTextureGetName(texture))
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MIN_FILTER), GL_LINEAR)
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MAG_FILTER), GL_LINEAR)
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_WRAP_S), GL_CLAMP_TO_EDGE)
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_WRAP_T), GL_CLAMP_TO_EDGE)
        glBindTexture(GLenum(GL_TEXTURE_2D), 0)

        if fbo == 0 { glGenFramebuffers(1, &fbo) }
        glBindFramebuffer(GLenum(GL_FRAMEBUFFER), fbo)
        glFramebufferTexture2D(GLenum(GL_FRAMEBUFFER), GLenum(GL_COLOR_ATTACHMENT0), GLenum(GL_TEXTURE_2D), CVOpenGLESTextureGetName(texture), 0)
        if depth {
            if depthBuffer == 0 { glGenRenderbuffers(1, &depthBuffer) }
            glBindRenderbuffer(GLenum(GL_RENDERBUFFER), depthBuffer)
            glRenderbufferStorage(GLenum(GL_RENDERBUFFER), GLenum(stencil ? 0x88F0 : 0x81A6)   // GL_DEPTH24_STENCIL8 : GL_DEPTH_COMPONENT24, GLsizei(width), GLsizei(height))
            glFramebufferRenderbuffer(GLenum(GL_FRAMEBUFFER), GLenum(GL_DEPTH_ATTACHMENT), GLenum(GL_RENDERBUFFER), depthBuffer)
            if stencil {
                glFramebufferRenderbuffer(GLenum(GL_FRAMEBUFFER), GLenum(GL_STENCIL_ATTACHMENT), GLenum(GL_RENDERBUFFER), depthBuffer)
            }
        }
        let status = glCheckFramebufferStatus(GLenum(GL_FRAMEBUFFER))
        glBindFramebuffer(GLenum(GL_FRAMEBUFFER), 0)
        guard status == GLenum(GL_FRAMEBUFFER_COMPLETE) else {
            log("OpenGL ES framebuffer incomplete (status \(status)) at \(width)x\(height)")
            return false
        }
        pixelBuffer = buffer
        glTexture = texture
        metalRef = metal
        self.metalTexture = metalTexture
        self.width = width
        self.height = height
        return true
    }

    /// Call when the core says its frame is done, so Metal sees finished pixels.
    func finishFrame() { glFlush() }

    static func symbol(_ name: UnsafePointer<CChar>) -> UnsafeMutableRawPointer? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)      // RTLD_DEFAULT
    }

    deinit {
        EAGLContext.setCurrent(context)
        if fbo != 0 { glDeleteFramebuffers(1, &fbo) }
        if depthBuffer != 0 { glDeleteRenderbuffers(1, &depthBuffer) }
        EAGLContext.setCurrent(nil)
    }
}
