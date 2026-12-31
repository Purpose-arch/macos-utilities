import Foundation
import Compression
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

enum MediaCodec {
    /// Text payloads below this threshold stay raw because framing overhead exceeds savings.
    static let compressionThresholdBytes = 512

    static func sha256(of data: Data) -> Data {
        let digest = SHA256.hash(data: data)
        return Data(digest)
    }

    static func hexString(from hash: Data) -> String {
        hash.map { String(format: "%02x", $0) }.joined()
    }

    static func isTextLikeUTI(_ uti: String) -> Bool {
        uti == UTType.utf8PlainText.identifier
            || uti == UTType.plainText.identifier
            || uti == UTType.html.identifier
            || uti == UTType.rtf.identifier
            || uti == UTType.url.identifier
            || uti == UTType.fileURL.identifier
            || uti == UTType.json.identifier
            || uti == UTType.xml.identifier
    }

    static func isImageUTI(_ uti: String) -> Bool {
        uti == UTType.png.identifier
            || uti == UTType.tiff.identifier
            || uti == UTType.jpeg.identifier
            || uti == UTType.heic.identifier
            || uti == UTType.heif.identifier
            || uti == UTType.gif.identifier
            || uti == UTType.webP.identifier
            || uti == UTType.bmp.identifier
    }

    /// Compresses text/RTF/HTML using Apple's built-in LZFSE (0 bytes binary bloat).
    /// Returns raw if smaller or below threshold.
    static func compressText(_ data: Data) -> (data: Data, codec: BlobCodec) {
        guard data.count >= compressionThresholdBytes else {
            return (data, .raw)
        }
        guard let compressed = performCompression(data: data, operation: COMPRESSION_STREAM_ENCODE, algorithm: COMPRESSION_LZFSE) else {
            return (data, .raw)
        }
        if compressed.count < data.count {
            return (compressed, .lzfse)
        }
        return (data, .raw)
    }

    static func decompressText(_ data: Data, codec: BlobCodec) -> Data? {
        switch codec {
        case .raw, .png, .heic:
            return data
        case .lzfse:
            return performCompression(data: data, operation: COMPRESSION_STREAM_DECODE, algorithm: COMPRESSION_LZFSE)
        }
    }

    /// Lossless streaming compression/decompression via Apple Compression framework (no arbitrary size cap).
    private static func performCompression(
        data: Data,
        operation: compression_stream_operation,
        algorithm: compression_algorithm
    ) -> Data? {
        if data.isEmpty { return Data() }

        let dummy = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { dummy.deallocate() }

        var stream = compression_stream(
            dst_ptr: dummy,
            dst_size: 0,
            src_ptr: dummy,
            src_size: 0,
            state: nil
        )
        let initStatus = compression_stream_init(&stream, operation, algorithm)
        guard initStatus != COMPRESSION_STATUS_ERROR else { return nil }
        defer { compression_stream_destroy(&stream) }

        let chunkSize = 65_536
        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { dstBuffer.deallocate() }

        var output = Data()
        output.reserveCapacity(operation == COMPRESSION_STREAM_ENCODE ? data.count / 2 : data.count * 2)

        return data.withUnsafeBytes { rawSrc -> Data? in
            guard let baseSrc = rawSrc.bindMemory(to: UInt8.self).baseAddress else {
                return Data()
            }
            stream.src_ptr = baseSrc
            stream.src_size = data.count

            while true {
                stream.dst_ptr = dstBuffer
                stream.dst_size = chunkSize
                let flags: Int32 = Int32(COMPRESSION_STREAM_FINALIZE.rawValue)
                let status = compression_stream_process(&stream, flags)

                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    output.append(dstBuffer, count: produced)
                }

                switch status {
                case COMPRESSION_STATUS_OK:
                    continue
                case COMPRESSION_STATUS_END:
                    return output
                default:
                    return nil
                }
            }
        }
    }

    /// Converts uncompressed public.tiff to lossless PNG by default (or HEIC if user explicitly opts in).
    static func optimizeImage(
        _ rawData: Data,
        sourceUTI: String,
        preferHEIC: Bool
    ) -> (data: Data, uti: String, codec: BlobCodec) {
        let shouldConvertTIFF = (sourceUTI == UTType.tiff.identifier)
        let shouldConvertToHEIC = preferHEIC && (sourceUTI == UTType.png.identifier || sourceUTI == UTType.tiff.identifier)

        guard shouldConvertTIFF || shouldConvertToHEIC else {
            return (rawData, sourceUTI, .raw)
        }

        let targetType: UTType = shouldConvertToHEIC ? .heic : .png
        let targetCodec: BlobCodec = shouldConvertToHEIC ? .heic : .png

        guard let source = CGImageSourceCreateWithData(rawData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return (rawData, sourceUTI, .raw)
        }

        let outData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            outData,
            targetType.identifier as CFString,
            1,
            nil
        ) else {
            return (rawData, sourceUTI, .raw)
        }

        var options: [CFString: Any] = [:]
        if targetCodec == .heic {
            options[kCGImageDestinationLossyCompressionQuality] = 0.85
        }
        CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            return (rawData, sourceUTI, .raw)
        }

        let encoded = outData as Data
        if encoded.count < rawData.count {
            return (encoded, targetType.identifier, targetCodec)
        }
        return (rawData, sourceUTI, .raw)
    }

    /// Generates a lightweight thumbnail without allocating the full uncompressed bitmap in RAM.
    static func makeThumbnail(from imageData: Data, maxPixelSize: Int = 128) -> Data? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let outData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(outData, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, thumb, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return outData as Data
    }

    static func makePreviewText(from raw: String, maxChars: Int = 256) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var result = ""
        result.reserveCapacity(min(trimmed.count, maxChars))
        var lastWasSpace = false
        for scalar in trimmed.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if !lastWasSpace {
                    result.append(" ")
                    lastWasSpace = true
                }
            } else {
                result.unicodeScalars.append(scalar)
                lastWasSpace = false
            }
            if result.count >= maxChars {
                break
            }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }
}
