import Foundation
import Metal
import MetalKit
import AVFoundation
import CoreVideo
import AppKit
import os

final class SharedMetalContext {
    static let shared = SharedMetalContext()

    let device: MTLDevice?
    let commandQueue: MTLCommandQueue?
    let pipelines: [NoiseType: MTLRenderPipelineState]
    let initError: String?

    private init() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            self.device = nil
            self.commandQueue = nil
            self.pipelines = [:]
            self.initError = "Metal GPU is not supported on this Mac."
            return
        }
        self.device = device
        self.commandQueue = queue

        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: ShaderSource.metal, options: nil)
        } catch {
            self.pipelines = [:]
            self.initError = "Failed to compile Metal shaders: \(error.localizedDescription)"
            return
        }

        guard let vertFunc = library.makeFunction(name: "vertexMain") else {
            self.pipelines = [:]
            self.initError = "Missing vertexMain function in shader library."
            return
        }

        var map: [NoiseType: MTLRenderPipelineState] = [:]
        for mode in NoiseType.allCases {
            guard let fragFunc = library.makeFunction(name: mode.fragmentName) else {
                self.pipelines = [:]
                self.initError = "Missing fragment function \(mode.fragmentName)."
                return
            }
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vertFunc
            desc.fragmentFunction = fragFunc
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            do {
                map[mode] = try device.makeRenderPipelineState(descriptor: desc)
            } catch {
                self.pipelines = [:]
                self.initError = "Pipeline error for \(mode.title): \(error.localizedDescription)"
                return
            }
        }
        self.pipelines = map
        self.initError = nil
    }

    func pipeline(for mode: NoiseType) -> MTLRenderPipelineState? {
        pipelines[mode]
    }
}

final class NoiseMTKRenderer: NSObject, MTKViewDelegate {
    private let context = SharedMetalContext.shared
    let settings: WallSettings
    private var startTime: CFTimeInterval = CACurrentMediaTime()
    private var pausedPhase: Float = 0
    private let updatesGlobalPhase: Bool

    init(settings: WallSettings, updatesGlobalPhase: Bool = false) {
        self.settings = settings
        self.updatesGlobalPhase = updatesGlobalPhase
        super.init()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let snap = settings.readSnapshot()
        guard let queue = context.commandQueue,
              let pipeline = context.pipeline(for: snap.noiseType),
              let drawable = view.currentDrawable,
              let passDesc = view.currentRenderPassDescriptor,
              let commandBuffer = queue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDesc) else {
            return
        }

        let duration = max(snap.loopDuration, 2.0)
        let phase: Float
        if snap.isPaused {
            phase = pausedPhase
        } else {
            let elapsed = (CACurrentMediaTime() - startTime) * max(snap.speed, 0.05)
            let progress = elapsed.truncatingRemainder(dividingBy: duration) / duration
            phase = Float(progress * 2.0 * .pi)
            pausedPhase = phase
            if updatesGlobalPhase {
                settings.updateRenderedPhase(phase)
            }
        }

        let size = view.drawableSize
        var uniforms = snap.uniforms
        uniforms.resolution = SIMD2<Float>(Float(max(size.width, 1)), Float(max(size.height, 1)))
        uniforms.phase = phase

        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<ShaderUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}

final class ExportCancelToken: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: false)
    func cancel() { lock.withLock { $0 = true } }
    var isCancelled: Bool { lock.withLock { $0 } }
}

// MARK: - 4K PNG, Static Wallpaper & Zero-Copy Seamless Loop MP4 Exporter
final class WallpaperExporter {
    static let shared = WallpaperExporter()
    private let context = SharedMetalContext.shared

    private init() {}

    func renderOffscreen(uniforms: ShaderUniforms, mode: NoiseType, width: Int, height: Int) -> MTLTexture? {
        guard let device = context.device,
              let queue = context.commandQueue,
              let pipeline = context.pipeline(for: mode) else { return nil }

        let texDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        texDesc.usage = [.renderTarget, .shaderRead]
        guard let texture = device.makeTexture(descriptor: texDesc) else { return nil }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

        guard let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return nil }

        var u = uniforms
        enc.setRenderPipelineState(pipeline)
        enc.setFragmentBytes(&u, length: MemoryLayout<ShaderUniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()

        cmd.commit()
        cmd.waitUntilCompleted()
        return texture
    }

    private func buildPNGData(uniforms: ShaderUniforms, mode: NoiseType, width: Int, height: Int) throws -> Data {
        guard let texture = renderOffscreen(uniforms: uniforms, mode: mode, width: width, height: height) else {
            throw NSError(domain: "Moire", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create 4K texture."])
        }

        let bytesPerRow = width * 4
        var rawData = Data(count: bytesPerRow * height)
        rawData.withUnsafeMutableBytes { ptr in
            texture.getBytes(
                ptr.baseAddress!,
                bytesPerRow: bytesPerRow,
                from: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0
            )
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let provider = CGDataProvider(data: rawData as CFData),
              let cgImage = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: bitmapInfo,
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else {
            throw NSError(domain: "Moire", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to build PNG image."])
        }

        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "Moire", code: 3, userInfo: [NSLocalizedDescriptionKey: "PNG encoding failed."])
        }
        return pngData
    }

    /// Exports the exact currently displayed frame (current/paused phase) off the main thread.
    func exportPNG4KAsync(settings: WallSettings, url: URL) async throws {
        let snap = settings.readSnapshot()
        let phase = settings.currentPhase()
        let width = 3840
        let height = 2160
        var uniforms = snap.uniforms
        uniforms.resolution = SIMD2<Float>(Float(width), Float(height))
        uniforms.phase = phase
        let mode = snap.noiseType

        try await Task.detached(priority: .userInitiated) {
            let pngData = try self.buildPNGData(uniforms: uniforms, mode: mode, width: width, height: height)
            try pngData.write(to: url)
        }.value
    }

    func setAsStaticWallpaper4K(settings: WallSettings) async throws -> URL {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw NSError(domain: "Moire", code: 9, userInfo: [NSLocalizedDescriptionKey: "Application Support directory is unavailable."])
        }
        let dir = appSupport.appendingPathComponent("Moire", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("static_\(Int(settings.seed))_\(Int(Date().timeIntervalSince1970)).png")
        try await exportPNG4KAsync(settings: settings, url: url)
        await MainActor.run {
            for screen in NSScreen.screens {
                try? NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
            }
        }
        return url
    }

    /// Zero-copy 4K MP4 export rendering directly into CVPixelBuffer via CVMetalTextureCache.
    func exportVideo4KAsync(
        settings: WallSettings,
        outputURL: URL,
        cancelToken: ExportCancelToken,
        progressHandler: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        guard let device = context.device,
              let queue = context.commandQueue else {
            throw NSError(domain: "Moire", code: 10, userInfo: [NSLocalizedDescriptionKey: context.initError ?? "Metal unavailable."])
        }

        let snap = settings.readSnapshot()
        let mode = snap.noiseType
        guard let pipeline = context.pipeline(for: mode) else {
            throw NSError(domain: "Moire", code: 11, userInfo: [NSLocalizedDescriptionKey: "Missing pipeline state."])
        }

        let width = 3840
        let height = 2160
        let fps = settings.exportFPS
        let duration = max(snap.loopDuration, 2.0)
        let totalFrames = Int(round(duration * Double(fps)))
        let useHEVC = settings.exportHEVC

        var baseUniforms = snap.uniforms
        baseUniforms.resolution = SIMD2<Float>(Float(width), Float(height))

        return try await Task.detached(priority: .userInitiated) {
            if FileManager.default.fileExists(atPath: outputURL.path) {
                try FileManager.default.removeItem(at: outputURL)
            }

            let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
            let codec: AVVideoCodecType = useHEVC ? .hevc : .h264
            let videoSettings: [String: Any] = [
                AVVideoCodecKey: codec,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: useHEVC ? 28_000_000 : 42_000_000,
                    AVVideoExpectedSourceFrameRateKey: fps,
                    AVVideoMaxKeyFrameIntervalKey: fps
                ]
            ]

            let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            input.expectsMediaDataInRealTime = false

            let pixelAttrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferMetalCompatibilityKey as String: true,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
            ]
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: pixelAttrs
            )

            guard writer.canAdd(input) else {
                throw NSError(domain: "Moire", code: 4, userInfo: [NSLocalizedDescriptionKey: "Unable to add video input stream."])
            }
            writer.add(input)
            guard writer.startWriting() else {
                throw writer.error ?? NSError(domain: "Moire", code: 5, userInfo: [NSLocalizedDescriptionKey: "Failed to start video writer."])
            }
            writer.startSession(atSourceTime: .zero)

            var textureCacheOpt: CVMetalTextureCache?
            CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCacheOpt)
            guard let textureCache = textureCacheOpt else {
                throw NSError(domain: "Moire", code: 6, userInfo: [NSLocalizedDescriptionKey: "Failed to create CVMetalTextureCache."])
            }

            for frame in 0..<totalFrames {
                if cancelToken.isCancelled || Task.isCancelled {
                    input.markAsFinished()
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: outputURL)
                    throw CancellationError()
                }

                while !input.isReadyForMoreMediaData {
                    if cancelToken.isCancelled || Task.isCancelled {
                        input.markAsFinished()
                        writer.cancelWriting()
                        try? FileManager.default.removeItem(at: outputURL)
                        throw CancellationError()
                    }
                    try await Task.sleep(nanoseconds: 5_000_000)
                }

                guard let pool = adaptor.pixelBufferPool else {
                    throw NSError(domain: "Moire", code: 7, userInfo: [NSLocalizedDescriptionKey: "Pixel buffer pool error."])
                }
                var pixelBufferOpt: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBufferOpt)
                guard let pixelBuffer = pixelBufferOpt else { continue }

                var cvTexOpt: CVMetalTexture?
                let status = CVMetalTextureCacheCreateTextureFromImage(
                    kCFAllocatorDefault,
                    textureCache,
                    pixelBuffer,
                    nil,
                    .bgra8Unorm,
                    width,
                    height,
                    0,
                    &cvTexOpt
                )
                guard status == kCVReturnSuccess,
                      let cvTex = cvTexOpt,
                      let targetTex = CVMetalTextureGetTexture(cvTex) else {
                    continue
                }

                var u = baseUniforms
                u.phase = Float(Double(frame) / Double(totalFrames) * 2.0 * .pi)

                let pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = targetTex
                pass.colorAttachments[0].loadAction = .clear
                pass.colorAttachments[0].storeAction = .store
                pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

                autoreleasepool {
                    guard let cmd = queue.makeCommandBuffer(),
                          let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
                    enc.setRenderPipelineState(pipeline)
                    enc.setFragmentBytes(&u, length: MemoryLayout<ShaderUniforms>.stride, index: 0)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                    enc.endEncoding()
                    cmd.commit()
                    cmd.waitUntilCompleted()
                }

                let pts = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))
                adaptor.append(pixelBuffer, withPresentationTime: pts)

                let progress = Double(frame + 1) / Double(totalFrames)
                progressHandler(progress)
            }

            input.markAsFinished()
            await withCheckedContinuation { continuation in
                writer.finishWriting {
                    continuation.resume()
                }
            }

            if writer.status == .completed {
                return outputURL
            } else {
                throw writer.error ?? NSError(domain: "Moire", code: 8, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize MP4 export."])
            }
        }.value
    }
}
