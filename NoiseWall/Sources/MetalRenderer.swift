import Foundation
import Metal
import MetalKit
import AVFoundation
import CoreVideo
import CoreImage
import AppKit

final class SharedMetalContext {
    static let shared = SharedMetalContext()

    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    let pipelineState: MTLRenderPipelineState

    private init() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            fatalError("Metal is not supported on this Mac.")
        }
        self.device = device
        self.commandQueue = queue

        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: ShaderSource.metal, options: nil)
        } catch {
            fatalError("Failed to compile Metal shader library: \(error)")
        }

        guard let vertFunc = library.makeFunction(name: "vertexMain"),
              let fragFunc = library.makeFunction(name: "fragmentMain") else {
            fatalError("Failed to find shader functions.")
        }

        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vertFunc
        desc.fragmentFunction = fragFunc
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm

        do {
            self.pipelineState = try device.makeRenderPipelineState(descriptor: desc)
        } catch {
            fatalError("Failed to create render pipeline state: \(error)")
        }
    }
}

final class NoiseMTKRenderer: NSObject, MTKViewDelegate {
    private let context = SharedMetalContext.shared
    let settings: WallSettings
    private var startTime: CFTimeInterval = CACurrentMediaTime()
    private var pausedPhase: Float = 0

    init(settings: WallSettings) {
        self.settings = settings
        super.init()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let passDesc = view.currentRenderPassDescriptor,
              let commandBuffer = context.commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDesc) else {
            return
        }

        let duration = max(settings.loopDuration, 2.0)
        let phase: Float
        if settings.isPaused {
            phase = pausedPhase
        } else {
            let elapsed = (CACurrentMediaTime() - startTime) * max(settings.speed, 0.05)
            let progress = elapsed.truncatingRemainder(dividingBy: duration) / duration
            phase = Float(progress * 2.0 * .pi)
            pausedPhase = phase
        }

        let size = view.drawableSize
        var uniforms = settings.makeUniforms(
            resolution: SIMD2<Float>(Float(max(size.width, 1)), Float(max(size.height, 1))),
            phase: phase
        )

        encoder.setRenderPipelineState(context.pipelineState)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<ShaderUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}

// MARK: - 4K PNG & Seamless Loop Video Exporter
final class WallpaperExporter {
    static let shared = WallpaperExporter()
    private let context = SharedMetalContext.shared

    private init() {}

    func renderOffscreen(uniforms: ShaderUniforms, width: Int, height: Int) -> MTLTexture? {
        let texDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        texDesc.usage = [.renderTarget, .shaderRead]
        guard let texture = context.device.makeTexture(descriptor: texDesc) else { return nil }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

        guard let cmd = context.commandQueue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return nil }

        var u = uniforms
        enc.setRenderPipelineState(context.pipelineState)
        enc.setFragmentBytes(&u, length: MemoryLayout<ShaderUniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()

        cmd.commit()
        cmd.waitUntilCompleted()
        return texture
    }

    func exportPNG4K(settings: WallSettings, url: URL) throws {
        let width = 3840
        let height = 2160
        let uniforms = settings.makeUniforms(
            resolution: SIMD2<Float>(Float(width), Float(height)),
            phase: 0.0
        )
        guard let texture = renderOffscreen(uniforms: uniforms, width: width, height: height) else {
            throw NSError(domain: "NoiseWall", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create 4K texture."])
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

        // Convert BGRA to RGBA CGImage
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
            throw NSError(domain: "NoiseWall", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to build PNG image."])
        }

        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "NoiseWall", code: 3, userInfo: [NSLocalizedDescriptionKey: "PNG encoding failed."])
        }
        try pngData.write(to: url)
    }

    func exportVideo4K(
        settings: WallSettings,
        outputURL: URL,
        progressHandler: @escaping (Double) -> Void,
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        let width = 3840
        let height = 2160
        let fps = settings.exportFPS
        let duration = max(settings.loopDuration, 2.0)
        let totalFrames = Int(round(duration * Double(fps)))
        let useHEVC = settings.exportHEVC

        // Snapshot settings on main thread
        let snapshot = settings.makeUniforms(
            resolution: SIMD2<Float>(Float(width), Float(height)),
            phase: 0.0
        )

        DispatchQueue.global(qos: .userInitiated).async {
            do {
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
                    kCVPixelBufferMetalCompatibilityKey as String: true
                ]
                let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                    assetWriterInput: input,
                    sourcePixelBufferAttributes: pixelAttrs
                )

                guard writer.canAdd(input) else {
                    throw NSError(domain: "NoiseWall", code: 4, userInfo: [NSLocalizedDescriptionKey: "Unable to add video input stream."])
                }
                writer.add(input)
                guard writer.startWriting() else {
                    throw writer.error ?? NSError(domain: "NoiseWall", code: 5, userInfo: [NSLocalizedDescriptionKey: "Failed to start video writer."])
                }
                writer.startSession(atSourceTime: .zero)

                // Reusable offscreen texture
                let texDesc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .bgra8Unorm,
                    width: width,
                    height: height,
                    mipmapped: false
                )
                texDesc.usage = [.renderTarget, .shaderRead]
                guard let renderTex = self.context.device.makeTexture(descriptor: texDesc) else {
                    throw NSError(domain: "NoiseWall", code: 6, userInfo: [NSLocalizedDescriptionKey: "Failed to create render texture."])
                }

                for frame in 0..<totalFrames {
                    while !input.isReadyForMoreMediaData {
                        Thread.sleep(forTimeInterval: 0.005)
                    }

                    guard let pool = adaptor.pixelBufferPool else {
                        throw NSError(domain: "NoiseWall", code: 7, userInfo: [NSLocalizedDescriptionKey: "Pixel buffer pool error."])
                    }
                    var pixelBufferOpt: CVPixelBuffer?
                    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBufferOpt)
                    guard let pixelBuffer = pixelBufferOpt else { continue }

                    var u = snapshot
                    u.phase = Float(Double(frame) / Double(totalFrames) * 2.0 * .pi)

                    let pass = MTLRenderPassDescriptor()
                    pass.colorAttachments[0].texture = renderTex
                    pass.colorAttachments[0].loadAction = .clear
                    pass.colorAttachments[0].storeAction = .store
                    pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

                    autoreleasepool {
                        guard let cmd = self.context.commandQueue.makeCommandBuffer(),
                              let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
                        enc.setRenderPipelineState(self.context.pipelineState)
                        enc.setFragmentBytes(&u, length: MemoryLayout<ShaderUniforms>.stride, index: 0)
                        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                        enc.endEncoding()
                        cmd.commit()
                        cmd.waitUntilCompleted()

                        CVPixelBufferLockBaseAddress(pixelBuffer, [])
                        if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
                            let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
                            renderTex.getBytes(
                                base,
                                bytesPerRow: bytesPerRow,
                                from: MTLRegionMake2D(0, 0, width, height),
                                mipmapLevel: 0
                            )
                        }
                        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
                    }

                    let pts = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))
                    adaptor.append(pixelBuffer, withPresentationTime: pts)

                    let progress = Double(frame + 1) / Double(totalFrames)
                    DispatchQueue.main.async {
                        progressHandler(progress)
                    }
                }

                input.markAsFinished()
                let sem = DispatchSemaphore(value: 0)
                writer.finishWriting {
                    sem.signal()
                }
                sem.wait()

                if writer.status == .completed {
                    DispatchQueue.main.async {
                        completion(.success(outputURL))
                    }
                } else {
                    throw writer.error ?? NSError(domain: "NoiseWall", code: 8, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize MP4 export."])
                }
            } catch {
                DispatchQueue.main.async {
                    completion(.failure(error))
                }
            }
        }
    }
}
