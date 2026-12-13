import Foundation
import OSLog
import UIKit

/// Отчёт о сканировании медиатеки: что приложение увидело и почему нашло столько поездок.
/// Без координат и фото — только числа, настройки и названия «домашних» городов.
struct ScanReport: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var duration: Double = 0

    var appVersion = ""
    var device = ""
    var system = ""

    /// full / limited / denied / restricted / notDetermined
    var access = ""
    var homeRadiusKm: Double = 0
    var maxGapHours: Double = 0
    var minPhotos = 0

    var library = LibraryStats()
    var detection = DetectionReport()
    /// Год → город дома (строковые ключи — для JSON).
    var homeCities: [String: String] = [:]

    var found = 0
    var existingTrips = 0
    var skippedExisting = 0
    var skippedOverlap = 0
    var skippedDismissed = 0
    var suggested = 0
}

// MARK: - Подсказки

extension ScanReport {
    /// Вероятные причины, почему поездок мало, — первым делом смотреть сюда.
    var hints: [String] {
        var result: [String] = []
        let lib = library

        if access == "limited" {
            result.append("Доступ только к выбранным фото (\(lib.total) шт.) — поездки ищутся только среди них. Нужен полный доступ: Настройки → Путешествия → Фото → «Полный доступ».")
        }
        if lib.total > 0 {
            let share = Double(lib.withLocation) / Double(lib.total)
            if share < 0.3 {
                result.append("Геометка есть только у \(Int(share * 100))% снимков. Проверьте Настройки → Конфиденциальность → Службы геолокации → Камера. Фото из мессенджеров и с других камер обычно без геометки.")
            }
        } else {
            result.append("Приложение не видит ни одного снимка.")
        }
        if detection.homes.global == nil && lib.withLocation > 0 {
            result.append("Не удалось определить дом.")
        }
        for (year, stats) in detection.years.sorted(by: { $0.key < $1.key }) where stats.samples >= 50 {
            let awayShare = Double(stats.away) / Double(stats.samples)
            if awayShare > 0.6 {
                result.append("В \(year) году \(Int(awayShare * 100))% фото — «вдали от дома». Возможно, дом определился неверно (переезд, жизнь на два города).")
            }
        }
        if detection.longTrips > 0 {
            result.append("\(detection.longTrips) поездок длиннее 3 недель (самая длинная — \(detection.longestTripDays) дн.). Возможно, несколько поездок склеились, потому что между ними не было фото дома. Помогает уменьшить «Разрыв в поездке» в настройках.")
        }
        let dropped = detection.years.values.reduce(0) { $0 + $1.droppedSmall }
        let trips = detection.years.values.reduce(0) { $0 + $1.trips }
        if dropped > max(3, trips) {
            result.append("\(dropped) коротких выездов отброшено: в них меньше \(minPhotos) фото. Можно уменьшить «Минимум фото».")
        }
        if skippedOverlap > 0 {
            result.append("\(skippedOverlap) найденных поездок пересекаются по датам с уже созданными и не предложены.")
        }
        if skippedDismissed > 0 {
            result.append("\(skippedDismissed) поездок скрыты ранее («Вернуть скрытые» в настройках).")
        }
        if result.isEmpty {
            result.append("Явных проблем не видно.")
        }
        return result
    }
}

// MARK: - Текст для отправки

extension ScanReport {
    var text: String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "ru_RU")
        df.dateFormat = "d MMM yyyy, HH:mm"
        let day = DateFormatter()
        day.locale = Locale(identifier: "ru_RU")
        day.dateFormat = "d MMM yyyy"

        var lines: [String] = []
        lines.append("TripAtlas — диагностика распознавания")
        lines.append("\(df.string(from: date)) · \(String(format: "%.1f", duration)) с")
        lines.append("Приложение \(appVersion) · \(device) · iOS \(system)")
        lines.append("")
        lines.append("ВЕРОЯТНЫЕ ПРИЧИНЫ")
        lines += hints.map { "• \($0)" }
        lines.append("")
        lines.append("МЕДИАТЕКА")
        lines.append("Доступ: \(accessTitle)")
        lines.append("Снимков: \(library.total) (видео \(library.videos), скриншотов \(library.screenshots))")
        lines.append("С геометкой: \(library.withLocation), без геометки: \(library.noLocation), с битой: \(library.invalidLocation)")
        if let first = library.first, let last = library.last {
            lines.append("Фото с геометкой: \(day.string(from: first)) — \(day.string(from: last))")
        }
        lines.append("")
        lines.append("НАСТРОЙКИ")
        lines.append("Радиус дома \(Int(homeRadiusKm)) км · разрыв \(Int(maxGapHours)) ч · минимум \(minPhotos) фото")
        lines.append("")
        lines.append("ДОМ")
        if let global = detection.homes.global {
            lines.append("Общий: \(homeCities["all"] ?? "?") (\(global.days) дн. со съёмкой)")
        } else {
            lines.append("Не определён")
        }
        lines.append("")
        lines.append("ПО ГОДАМ")
        lines.append("год | снимков | с геометкой | вдали | отрезков | поездок | мало фото | дом")
        let years = Set(library.byYear.keys).union(detection.years.keys).sorted(by: >)
        for year in years {
            let lib = library.byYear[year] ?? .init()
            let det = detection.years[year] ?? .init()
            var home = "—"
            if let entry = detection.homes.byYear[year] {
                let city = homeCities[String(year)] ?? "?"
                home = entry.ownForYear ? "\(city) (\(entry.days) дн.)" : "общий (своих \(entry.days) дн.)"
            }
            lines.append("\(year == 0 ? "без даты" : String(year)) | \(lib.total) | \(lib.withLocation) | \(det.away) | \(det.segments) | \(det.trips) | \(det.droppedSmall) | \(home)")
        }
        lines.append("")
        lines.append("РАЗБИЕНИЕ")
        lines.append("Разрывов по времени: \(detection.splitsByGap) · возвращений домой: \(detection.splitsByReturn)")
        lines.append("Самая длинная поездка: \(detection.longestTripDays) дн. · длиннее 3 недель: \(detection.longTrips)")
        lines.append("Фото без дома: \(detection.samplesWithoutHome)")
        lines.append("")
        lines.append("ИТОГ")
        lines.append("Найдено поездок: \(found) · уже создано: \(existingTrips)")
        lines.append("Пропущено: уже созданы \(skippedExisting), пересекаются по датам \(skippedOverlap), скрыты \(skippedDismissed)")
        lines.append("Предложено новых: \(suggested)")
        return lines.joined(separator: "\n")
    }

    var accessTitle: String {
        switch access {
        case "full": "полный"
        case "limited": "только выбранные фото ⚠️"
        case "denied": "запрещён"
        case "restricted": "ограничен системой"
        default: access
        }
    }
}

// MARK: - Хранение и системный лог

enum Diagnostics {
    static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "TripAtlas", category: "scan")
    private static let maxReports = 10

    private static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("scan-reports.json")
    }

    /// Последние отчёты, новые первыми.
    static func reports() -> [ScanReport] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([ScanReport].self, from: data)) ?? []
    }

    static func save(_ report: ScanReport) {
        var all = reports()
        all.insert(report, at: 0)
        if all.count > maxReports { all.removeLast(all.count - maxReports) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(all) { try? data.write(to: url, options: .atomic) }

        logger.notice("""
            Скан: доступ \(report.access, privacy: .public), снимков \(report.library.total), \
            с геометкой \(report.library.withLocation), найдено \(report.found), предложено \(report.suggested), \
            \(String(format: "%.1f", report.duration), privacy: .public) с
            """)
        for hint in report.hints {
            logger.notice("Подсказка: \(hint, privacy: .public)")
        }
    }

    static func clear() {
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: Устройство

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    /// Модель вида «iPhone16,2».
    static var deviceModel: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
