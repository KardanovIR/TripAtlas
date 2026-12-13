import Foundation

/// «Дом» пользователя по годам — тот же, что использует распознавание поездок.
/// Запоминается при сканировании медиатеки, чтобы видео итогов года не пересчитывало его.
/// Дом, указанный пользователем вручную в настройках. Действует для всех лет.
struct ManualHome: Codable, Equatable, Sendable {
    var name: String
    var coordinate: Coordinate
}

enum HomeStore {
    private static let key = "homeByYear"
    private static let manualKey = "manualHome"

    /// Ручной дом; nil — определять автоматически по фото.
    static var manual: ManualHome? {
        get {
            guard let data = UserDefaults.standard.data(forKey: manualKey) else { return nil }
            return try? JSONDecoder().decode(ManualHome.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: manualKey)
            } else {
                UserDefaults.standard.removeObject(forKey: manualKey)
            }
            // Сохранённые дома по годам больше не актуальны — пересчитаются при сканировании.
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// Последний определённый по фото дом (самый свежий год), для показа в настройках.
    static var latestDetected: Coordinate? {
        guard let stored = UserDefaults.standard.dictionary(forKey: key) as? [String: [Double]],
              let year = stored.keys.compactMap(Int.init).max() else { return nil }
        return home(for: year)
    }

    static func home(for year: Int) -> Coordinate? {
        guard let stored = UserDefaults.standard.dictionary(forKey: key) as? [String: [Double]],
              let pair = stored[String(year)], pair.count == 2 else { return nil }
        return Coordinate(latitude: pair[0], longitude: pair[1])
    }

    /// Вычисляет и сохраняет дом для всех лет, в которые есть фото. Вызывать не на главном потоке.
    static func save(from samples: [PhotoSample], config: TripDetector.Config) {
        let resolver = HomeResolver(samples: samples, config: config)
        let years = Set(samples.map { Calendar.current.component(.year, from: $0.date) })
        var stored: [String: [Double]] = [:]
        for (year, home) in resolver.homes(for: years) {
            stored[String(year)] = [home.latitude, home.longitude]
        }
        UserDefaults.standard.set(stored, forKey: key)
    }

    /// Дом за год: из сохранённого, а если сканирования ещё не было — посчитать заново.
    static func resolve(year: Int) async -> Coordinate? {
        if let home = home(for: year) { return home }
        return await Task.detached(priority: .userInitiated) {
            save(from: PhotoLibraryService.fetchGeotaggedSamples(), config: .fromDefaults())
            return home(for: year)
        }.value
    }
}
