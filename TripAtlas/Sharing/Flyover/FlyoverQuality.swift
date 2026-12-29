import CoreGraphics
import Foundation

/// Насколько тяжёлым может быть ролик на этом телефоне. Картинка одна и та же,
/// отличаются разрешение, битрейт и число параллельных задач.
struct FlyoverQuality: Equatable {
    /// Во сколько раз готовый кадр меньше макета 1080×1920.
    let scale: CGFloat
    let bitRate: Int
    /// Сколько кадров рисуется одновременно (каждый — отдельный буфер в памяти).
    let parallelFrames: Int
    /// Сколько снимков карты и фото готовится одновременно.
    let parallelLoads: Int

    /// 1080×1920.
    static let full = FlyoverQuality(scale: 1, bitRate: 12_000_000, parallelFrames: 3, parallelLoads: 3)
    /// 720×1280 — для телефонов, где памяти мало.
    static let light = FlyoverQuality(scale: 2.0 / 3, bitRate: 6_000_000, parallelFrames: 2, parallelLoads: 2)

    static var current: FlyoverQuality { forMemory(ProcessInfo.processInfo.physicalMemory) }

    /// До 4 ГБ (iPhone XR, 11, 12, 13, SE) — облегчённый ролик.
    static func forMemory(_ bytes: UInt64) -> FlyoverQuality {
        bytes < 5_000_000_000 ? .light : .full
    }

    var pixelSize: CGSize {
        CGSize(width: (FlyoverRenderer.size.width * scale).rounded(),
               height: (FlyoverRenderer.size.height * scale).rounded())
    }
}
