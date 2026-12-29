import Photos
import UIKit

/// Доступ к медиатеке: разрешения и выборка геотегированных фото.
enum PhotoLibraryService {

    static var status: PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    static func requestAccess() async -> PHAuthorizationStatus {
        await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    /// Все фото и видео с геолокацией, по возрастанию даты. Вызывать не на главном потоке.
    static func fetchGeotaggedSamples() -> [PhotoSample] {
        fetchGeotaggedSamplesWithStats().samples
    }

    /// То же плюс статистика медиатеки для диагностики.
    static func fetchGeotaggedSamplesWithStats() -> (samples: [PhotoSample], stats: LibraryStats) {
        var stats = LibraryStats()
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d",
                                        PHAssetMediaType.image.rawValue,
                                        PHAssetMediaType.video.rawValue)
        let result = PHAsset.fetchAssets(with: options)

        var samples: [PhotoSample] = []
        samples.reserveCapacity(result.count / 2)
        result.enumerateObjects { asset, _, _ in
            stats.total += 1
            if asset.mediaType == .video { stats.videos += 1 }
            let year = asset.creationDate.map { Calendar.current.component(.year, from: $0) } ?? 0
            stats.byYear[year, default: .init()].total += 1

            // Скриншоты — не фото из поездки, даже если у них есть геометка.
            if asset.mediaSubtypes.contains(.photoScreenshot) {
                stats.screenshots += 1
                return
            }
            guard let location = asset.location else {
                stats.noLocation += 1
                return
            }
            let c = location.coordinate
            guard CLLocationCoordinate2DIsValid(c), !(c.latitude == 0 && c.longitude == 0) else {
                stats.invalidLocation += 1
                return
            }
            let date = asset.creationDate ?? location.timestamp
            stats.byYear[year, default: .init()].withLocation += 1
            samples.append(PhotoSample(id: asset.localIdentifier, date: date,
                                       latitude: c.latitude, longitude: c.longitude))
        }
        stats.withLocation = samples.count
        stats.first = samples.first?.date
        stats.last = samples.last?.date
        return (samples, stats)
    }

    /// Геотегированные фото с указанными идентификаторами.
    static func samples(for ids: [String]) -> [PhotoSample] {
        var samples: [PhotoSample] = []
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, _ in
            guard let location = asset.location else { return }
            let c = location.coordinate
            samples.append(PhotoSample(id: asset.localIdentifier,
                                       date: asset.creationDate ?? location.timestamp,
                                       latitude: c.latitude, longitude: c.longitude))
        }
        return samples
    }
}

/// Сколько и каких снимков видит приложение — для диагностики распознавания.
struct LibraryStats: Codable {
    struct Year: Codable {
        var total = 0
        var withLocation = 0
    }

    var total = 0
    var videos = 0
    var screenshots = 0
    var noLocation = 0
    var invalidLocation = 0
    var withLocation = 0
    var first: Date?
    var last: Date?
    /// Год съёмки → всего и с геометкой (0 — без даты).
    var byYear: [Int: Year] = [:]
}

/// Загрузка превью и полноразмерных изображений из PhotoKit.
final class ImageLoader {
    static let shared = ImageLoader()

    private let manager = PHCachingImageManager()
    private let assetCache = NSCache<NSString, PHAsset>()

    private func asset(for id: String) -> PHAsset? {
        if let cached = assetCache.object(forKey: id as NSString) { return cached }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        assetCache.setObject(asset, forKey: id as NSString)
        return asset
    }

    func image(for id: String, targetSize: CGSize, contentMode: PHImageContentMode = .aspectFill) async -> UIImage? {
        // Демо-режим: иллюстрации из каталога ресурсов вместо фото пользователя.
        if let name = DemoData.imageName(for: id) { return UIImage(named: name) }
        guard let asset = asset(for: id) else { return nil }

        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat   // обработчик вызывается один раз
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true       // фото из iCloud

        return await withCheckedContinuation { continuation in
            var resumed = false
            manager.requestImage(for: asset, targetSize: targetSize,
                                 contentMode: contentMode, options: options) { image, _ in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: image)
            }
        }
    }

    /// То же, но не дольше `timeout`: если оригинал ещё качается из iCloud,
    /// возвращает лучшее, что уже есть на телефоне.
    func quickImage(for id: String, targetSize: CGSize, timeout: TimeInterval) async -> UIImage? {
        if let name = DemoData.imageName(for: id) { return UIImage(named: name) }
        guard let asset = asset(for: id) else { return nil }

        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic   // сначала превью, потом чёткое фото
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true

        return await withCheckedContinuation { continuation in
            let pending = PendingImage(continuation)
            // PhotoKit отвечает на главном потоке, там же и таймер — гонок нет.
            DispatchQueue.main.async { [manager] in
                let request = manager.requestImage(for: asset, targetSize: targetSize,
                                                   contentMode: .aspectFill, options: options) { image, info in
                    if let image { pending.best = image }
                    let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                    if !degraded { pending.finish() }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                    guard !pending.isFinished else { return }
                    pending.finish()
                    manager.cancelImageRequest(request)
                }
            }
        }
    }

    private final class PendingImage: @unchecked Sendable {
        var best: UIImage?
        private(set) var isFinished = false
        private let continuation: CheckedContinuation<UIImage?, Never>

        init(_ continuation: CheckedContinuation<UIImage?, Never>) { self.continuation = continuation }

        func finish() {
            guard !isFinished else { return }
            isFinished = true
            continuation.resume(returning: best)
        }
    }
}
