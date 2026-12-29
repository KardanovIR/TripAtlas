import AVFoundation
import UIKit

/// Рисует кадры и кодирует их в MP4 (H.264, 30 к/с, размер — по `FlyoverQuality`).
/// Кадры рисуются пачками на нескольких ядрах, а в файл пишутся по порядку.
enum FlyoverExporter {

    enum ExportError: Error { case writer, buffer, cancelled }

    /// `progress` получает долю готовности и изредка — превью текущего кадра.
    static func export(renderer: FlyoverRenderer, to url: URL,
                       progress: @escaping @MainActor (Double, UIImage?) -> Void) async throws {
        try? FileManager.default.removeItem(at: url)

        let quality = renderer.quality
        let size = quality.pixelSize
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: quality.bitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: FlyoverScript.fps,
                AVVideoMaxKeyFrameIntervalKey: FlyoverScript.fps,
            ] as [String: Any],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        guard writer.canAdd(input) else { throw ExportError.writer }
        writer.add(input)
        guard writer.startWriting() else { throw ExportError.writer }
        writer.startSession(atSourceTime: .zero)

        let frames = renderer.script.frameCount
        let batch = max(1, quality.parallelFrames)
        var sincePreview = Int.max / 2
        for start in stride(from: 0, to: frames, by: batch) {
            if Task.isCancelled {
                writer.cancelWriting()
                throw ExportError.cancelled
            }
            guard let pool = adaptor.pixelBufferPool else { throw ExportError.buffer }
            let count = min(batch, frames - start)
            var buffers: [CVPixelBuffer] = []
            for _ in 0..<count {
                var buffer: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
                guard let buffer else { throw ExportError.buffer }
                buffers.append(buffer)
            }

            let targets = buffers
            DispatchQueue.concurrentPerform(iterations: count) { i in
                autoreleasepool {
                    draw(renderer, time: Double(start + i) / Double(FlyoverScript.fps), into: targets[i])
                }
            }

            sincePreview += count
            let isLast = start + count == frames
            var preview: UIImage?
            if sincePreview >= 15 || isLast {
                preview = autoreleasepool { thumbnail(of: buffers[0]) }
                sincePreview = 0
            }

            for (i, buffer) in buffers.enumerated() {
                while !input.isReadyForMoreMediaData {
                    // Приложение свернули или кодировщик сломался — не ждём вечно.
                    guard writer.status == .writing else { throw ExportError.writer }
                    try await Task.sleep(nanoseconds: 2_000_000)
                }
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(start + i),
                                                                           timescale: CMTimeScale(FlyoverScript.fps))) else {
                    throw ExportError.writer
                }
            }
            if let preview { await progress(Double(start + count) / Double(frames), preview) }
        }

        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw ExportError.writer }
    }

    /// Рисует кадр прямо в буфер видео.
    private static func draw(_ renderer: FlyoverRenderer, time: Double, into buffer: CVPixelBuffer) {
        withContext(of: buffer) { context in
            // Координаты макета 1080×1920, начало слева сверху, как в UIKit.
            let scale = renderer.quality.scale
            context.translateBy(x: 0, y: CGFloat(CVPixelBufferGetHeight(buffer)))
            context.scaleBy(x: scale, y: -scale)
            UIGraphicsPushContext(context)
            renderer.draw(time: time, in: context)
            UIGraphicsPopContext()
        }
    }

    /// Маленькая копия кадра для живого превью.
    private static func thumbnail(of buffer: CVPixelBuffer) -> UIImage? {
        var image: CGImage?
        withContext(of: buffer) { image = $0.makeImage() }
        guard let image else { return nil }
        let size = CGSize(width: 360, height: 640)
        return UIGraphicsImageRenderer(size: size, format: FlyoverImages.format(opaque: true)).image { _ in
            UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private static func withContext(of buffer: CVPixelBuffer, _ body: (CGContext) -> Void) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return }
        body(context)
    }
}
