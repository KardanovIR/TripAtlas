import Foundation

/// Минимальные данные о фото, нужные для распознавания поездок.
struct PhotoSample: Hashable, Sendable {
    let id: String
    let date: Date
    let latitude: Double
    let longitude: Double

    var coordinate: Coordinate { .init(latitude: latitude, longitude: longitude) }

    func distanceKm(to c: Coordinate) -> Double {
        Geo.distanceKm(latitude, longitude, c.latitude, c.longitude)
    }

    func distanceKm(to s: PhotoSample) -> Double {
        Geo.distanceKm(latitude, longitude, s.latitude, s.longitude)
    }
}

/// Находит поездки в хронологическом потоке геотегированных фото.
///
/// Алгоритм:
/// 1. Определяем «дом» — ячейку сетки ~5×5 км, где снято больше всего *разных дней*.
///    Дом считается по каждому году отдельно (люди переезжают), с общим запасным вариантом.
/// 2. Фото дальше `homeRadiusKm` от дома — «в отъезде».
/// 3. Подряд идущие фото «в отъезде» склеиваются в поездку. Поездка обрывается, если
///    - между фото прошло больше `maxGapHours`, или
///    - между ними было фото «дома», и следующее «отъездное» фото снято позже чем через `homeReturnHours`
///      (одиночное фото дома посреди поездки — например, с неверной геометкой — поездку не рвёт).
/// 4. Поездки с числом фото меньше `minPhotos` отбрасываются.
struct TripDetector: Sendable {

    struct Config: Sendable, Equatable {
        var homeRadiusKm: Double = 80
        var maxGapHours: Double = 72
        var homeReturnHours: Double = 12
        var minPhotos: Int = 5
        var homeCellDegrees: Double = 0.05
        var minHomeDaysPerYear: Int = 15
        /// Дом, указанный вручную: заменяет автоматический для всех лет.
        var manualHome: Coordinate?

        static func fromDefaults(_ d: UserDefaults = .standard) -> Config {
            var c = Config()
            if d.object(forKey: SettingsKeys.homeRadiusKm) != nil { c.homeRadiusKm = d.double(forKey: SettingsKeys.homeRadiusKm) }
            if d.object(forKey: SettingsKeys.maxGapHours) != nil { c.maxGapHours = d.double(forKey: SettingsKeys.maxGapHours) }
            if d.object(forKey: SettingsKeys.minPhotos) != nil { c.minPhotos = d.integer(forKey: SettingsKeys.minPhotos) }
            c.manualHome = HomeStore.manual?.coordinate
            return c
        }
    }

    struct Candidate: Identifiable, Hashable, Sendable {
        let id: String
        let photos: [PhotoSample]
        let route: [PhotoSample]

        var start: Date { photos[0].date }
        var end: Date { photos[photos.count - 1].date }
        var cover: PhotoSample { photos[photos.count / 2] }
        var dayCount: Int { Date.dayCount(from: start, to: end) }
    }

    let config: Config

    init(config: Config = .init()) {
        self.config = config
    }

    func detect(_ samples: [PhotoSample]) -> [Candidate] {
        detectWithReport(samples).candidates
    }

    /// Распознавание + отчёт о том, что и почему произошло (для диагностики).
    func detectWithReport(_ samples: [PhotoSample]) -> (candidates: [Candidate], report: DetectionReport) {
        let sorted = samples.sorted { $0.date < $1.date }
        let homes = HomeResolver(samples: sorted, config: config)
        var report = DetectionReport()
        report.homes = homes.info
        guard homes.hasAnyHome else { return ([], report) }

        var result: [Candidate] = []
        var current: [PhotoSample] = []
        var lastHomeDate: Date?

        func year(_ date: Date) -> Int { Calendar.current.component(.year, from: date) }

        func flush() {
            guard let first = current.first, let last = current.last else { return }
            let y = year(first.date)
            report.years[y, default: .init()].segments += 1
            if current.count >= config.minPhotos {
                result.append(Candidate(id: first.id, photos: current, route: Self.simplifiedRoute(current)))
                report.years[y, default: .init()].trips += 1
                let days = Date.dayCount(from: first.date, to: last.date)
                report.longestTripDays = max(report.longestTripDays, days)
                if days > 21 { report.longTrips += 1 }
            } else {
                report.years[y, default: .init()].droppedSmall += 1
            }
            current.removeAll()
        }

        for sample in sorted {
            let y = year(sample.date)
            report.years[y, default: .init()].samples += 1
            guard let home = homes.home(for: sample.date) else {
                report.samplesWithoutHome += 1
                continue
            }
            let isAway = sample.distanceKm(to: home) > config.homeRadiusKm

            if isAway {
                report.years[y, default: .init()].away += 1
                if let last = current.last {
                    let gap = sample.date.timeIntervalSince(last.date)
                    let returnedHome = lastHomeDate.map {
                        $0 > last.date && sample.date.timeIntervalSince($0) > config.homeReturnHours * 3600
                    } ?? false
                    if gap > config.maxGapHours * 3600 {
                        report.splitsByGap += 1
                        flush()
                    } else if returnedHome {
                        report.splitsByReturn += 1
                        flush()
                    }
                }
                current.append(sample)
            } else {
                lastHomeDate = sample.date
            }
        }
        flush()
        return (result, report)
    }

    // MARK: - Утилиты

    /// Прореживает маршрут: убирает точки ближе `minStepKm` к предыдущей и ограничивает количество.
    static func simplifiedRoute(_ photos: [PhotoSample], minStepKm: Double = 1, maxPoints: Int = 400) -> [PhotoSample] {
        var out: [PhotoSample] = []
        for p in photos {
            if let last = out.last, p.distanceKm(to: last) < minStepKm { continue }
            out.append(p)
        }
        if out.count > maxPoints {
            let step = Double(out.count) / Double(maxPoints)
            out = (0..<maxPoints).map { out[Int(Double($0) * step)] }
        }
        return out
    }

    /// Точки для геокодирования: не ближе `minSpacingKm` друг к другу, не больше `limit`.
    static func placeAnchors(_ photos: [PhotoSample], minSpacingKm: Double = 15, limit: Int = 25) -> [PhotoSample] {
        var anchors: [PhotoSample] = []
        for p in photos {
            guard !anchors.contains(where: { $0.distanceKm(to: p) < minSpacingKm }) else { continue }
            anchors.append(p)
            if anchors.count >= limit { break }
        }
        return anchors
    }
}

/// Определяет «дом» пользователя по годам.
/// Что происходило при распознавании — без координат, только числа.
struct DetectionReport: Codable {
    struct Year: Codable {
        /// Фото с геометкой за год.
        var samples = 0
        /// Из них дальше радиуса дома.
        var away = 0
        /// Отрезков «вдали от дома».
        var segments = 0
        /// Отрезков, ставших поездками.
        var trips = 0
        /// Отрезков, отброшенных из-за малого числа фото.
        var droppedSmall = 0
    }

    var years: [Int: Year] = [:]
    var homes = HomeResolver.Info()
    var samplesWithoutHome = 0
    var splitsByGap = 0
    var splitsByReturn = 0
    var longestTripDays = 0
    /// Поездок длиннее 3 недель — признак склеенных поездок или неверного дома.
    var longTrips = 0
}

struct HomeResolver {
    /// Откуда взят дом каждого года и насколько он уверенный.
    struct Info: Codable {
        struct Entry: Codable {
            /// Дней со съёмкой в «домашней» ячейке ~5×5 км.
            var days = 0
            var coordinate: Coordinate?
            /// Свой дом года или общий (если за год мало фото).
            var ownForYear = false
        }
        var global: Entry?
        var byYear: [Int: Entry] = [:]
        /// Дом указан вручную в настройках.
        var manual: Bool?
    }

    private var byYear: [Int: Coordinate] = [:]
    private var global: Coordinate?
    private(set) var info = Info()

    var hasAnyHome: Bool { global != nil }

    /// Дом для каждого года, где он известен (свой или общий).
    func homes(for years: Set<Int>) -> [Int: Coordinate] {
        var result: [Int: Coordinate] = [:]
        for year in years { result[year] = byYear[year] ?? global }
        return result
    }

    init(samples: [PhotoSample], config: TripDetector.Config) {
        if let manual = config.manualHome {
            global = manual
            info.global = .init(days: 0, coordinate: manual, ownForYear: false)
            info.manual = true
            return
        }
        if let g = Self.homeWithDays(in: samples, cell: config.homeCellDegrees, minDays: 1) {
            global = g.0
            info.global = .init(days: g.1, coordinate: g.0, ownForYear: false)
        }
        let groups = Dictionary(grouping: samples) { Calendar.current.component(.year, from: $0.date) }
        for (year, group) in groups {
            if let h = Self.homeWithDays(in: group, cell: config.homeCellDegrees, minDays: config.minHomeDaysPerYear) {
                byYear[year] = h.0
                info.byYear[year] = .init(days: h.1, coordinate: h.0, ownForYear: true)
            } else if let best = Self.homeWithDays(in: group, cell: config.homeCellDegrees, minDays: 1) {
                // Своего дома нет (мало дней) — используется общий; запоминаем, сколько было.
                info.byYear[year] = .init(days: best.1, coordinate: global, ownForYear: false)
            }
        }
    }

    func home(for date: Date) -> Coordinate? {
        byYear[Calendar.current.component(.year, from: date)] ?? global
    }

    private struct Cell: Hashable { let x: Int; let y: Int }
    private struct Accumulator { var days = Set<Int>(); var lat = 0.0; var lon = 0.0; var n = 0 }

    static func home(in samples: [PhotoSample], cell: Double, minDays: Int) -> Coordinate? {
        homeWithDays(in: samples, cell: cell, minDays: minDays)?.0
    }

    /// Дом и число разных дней со съёмкой в нём.
    static func homeWithDays(in samples: [PhotoSample], cell: Double, minDays: Int) -> (Coordinate, Int)? {
        var cells: [Cell: Accumulator] = [:]
        for s in samples {
            let key = Cell(x: Int((s.latitude / cell).rounded(.down)), y: Int((s.longitude / cell).rounded(.down)))
            let day = Int(s.date.timeIntervalSinceReferenceDate / 86_400)
            var acc = cells[key, default: Accumulator()]
            acc.days.insert(day)
            acc.lat += s.latitude
            acc.lon += s.longitude
            acc.n += 1
            cells[key] = acc
        }
        guard let best = cells.values.max(by: { $0.days.count < $1.days.count }),
              best.days.count >= minDays, best.n > 0 else { return nil }
        return (Coordinate(latitude: best.lat / Double(best.n), longitude: best.lon / Double(best.n)), best.days.count)
    }
}

enum SettingsKeys {
    static let homeRadiusKm = "homeRadiusKm"
    static let maxGapHours = "maxGapHours"
    static let minPhotos = "minPhotos"
    static let cityBoundaries = "cityBoundaries"
    static let hideUtilityPhotos = "hideUtilityPhotos"
}
