import Foundation

/// Перевод строки интерфейса.
///
/// Ключ — русский текст (основной язык приложения), переводы — в `Localizable.xcstrings`.
/// Подстановки — `%@` по порядку: `L("Найдено поездок: %@", "\(count)")`.
/// Если перевода нет, показывается русский текст.
func L(_ key: String, _ args: CVarArg...) -> String {
    let format = Bundle.main.localizedString(forKey: key, value: key, table: nil)
    guard !args.isEmpty else { return format }
    return String(format: format, locale: Locale.current, arguments: args)
}

/// Существительные, которые склоняются по числам.
enum Noun: CaseIterable {
    case trip, country, city, day, photo, visit, territory
    /// «в 3 странах» — отдельная форма в русском.
    case countryIn
}

/// Числа со словами по правилам языка интерфейса: «1 город, 3 города, 5 городов», «1 city, 3 cities».
enum Plural {
    /// Язык, на котором приложение сейчас показывает строки.
    static var language: String {
        let code = Bundle.main.preferredLocalizations.first ?? "ru"
        return String(code.prefix(2))
    }

    /// Только слово: «города».
    static func word(_ n: Int, _ noun: Noun, language: String = Plural.language) -> String {
        let forms = Self.forms[language] ?? Self.forms["en"]!
        let list = forms[noun] ?? forms[.country] ?? []
        switch language {
        case "ru":
            let n10 = n % 10, n100 = n % 100
            if n10 == 1 && n100 != 11 { return list[0] }
            if (2...4).contains(n10) && !(12...14).contains(n100) { return list[1] }
            return list[2]
        case "ja", "zh", "ko":
            return list[0]
        case "fr", "pt":
            return n == 0 || n == 1 ? list[0] : list[1]
        default:
            return n == 1 ? list[0] : list[1]
        }
    }

    /// Число со словом: «3 города».
    static func count(_ n: Int, _ noun: Noun, language: String = Plural.language) -> String {
        "\(n) \(word(n, noun, language: language))"
    }

    // MARK: - Формы

    private static let forms: [String: [Noun: [String]]] = [
        "ru": [
            .trip: ["поездка", "поездки", "поездок"],
            .country: ["страна", "страны", "стран"],
            .city: ["город", "города", "городов"],
            .day: ["день", "дня", "дней"],
            .photo: ["фото", "фото", "фото"],
            .visit: ["визит", "визита", "визитов"],
            .territory: ["территория", "территории", "территорий"],
            .countryIn: ["стране", "странах", "странах"],
        ],
        "en": [
            .trip: ["trip", "trips"], .country: ["country", "countries"], .city: ["city", "cities"],
            .day: ["day", "days"], .photo: ["photo", "photos"], .visit: ["visit", "visits"],
            .territory: ["territory", "territories"], .countryIn: ["country", "countries"],
        ],
        "es": [
            .trip: ["viaje", "viajes"], .country: ["país", "países"], .city: ["ciudad", "ciudades"],
            .day: ["día", "días"], .photo: ["foto", "fotos"], .visit: ["visita", "visitas"],
            .territory: ["territorio", "territorios"], .countryIn: ["país", "países"],
        ],
        "de": [
            .trip: ["Reise", "Reisen"], .country: ["Land", "Länder"], .city: ["Stadt", "Städte"],
            .day: ["Tag", "Tage"], .photo: ["Foto", "Fotos"], .visit: ["Besuch", "Besuche"],
            .territory: ["Gebiet", "Gebiete"], .countryIn: ["Land", "Ländern"],
        ],
        "fr": [
            .trip: ["voyage", "voyages"], .country: ["pays", "pays"], .city: ["ville", "villes"],
            .day: ["jour", "jours"], .photo: ["photo", "photos"], .visit: ["visite", "visites"],
            .territory: ["territoire", "territoires"], .countryIn: ["pays", "pays"],
        ],
        "it": [
            .trip: ["viaggio", "viaggi"], .country: ["paese", "paesi"], .city: ["città", "città"],
            .day: ["giorno", "giorni"], .photo: ["foto", "foto"], .visit: ["visita", "visite"],
            .territory: ["territorio", "territori"], .countryIn: ["paese", "paesi"],
        ],
        "pt": [
            .trip: ["viagem", "viagens"], .country: ["país", "países"], .city: ["cidade", "cidades"],
            .day: ["dia", "dias"], .photo: ["foto", "fotos"], .visit: ["visita", "visitas"],
            .territory: ["território", "territórios"], .countryIn: ["país", "países"],
        ],
        "ja": [
            .trip: ["旅行"], .country: ["か国"], .city: ["都市"], .day: ["日"], .photo: ["枚"],
            .visit: ["回"], .territory: ["地域"], .countryIn: ["か国"],
        ],
        "zh": [
            .trip: ["次旅行"], .country: ["个国家"], .city: ["座城市"], .day: ["天"], .photo: ["张照片"],
            .visit: ["次"], .territory: ["个地区"], .countryIn: ["个国家"],
        ],
        "ko": [
            .trip: ["여행"], .country: ["개국"], .city: ["개 도시"], .day: ["일"], .photo: ["장"],
            .visit: ["회"], .territory: ["개 지역"], .countryIn: ["개국"],
        ],
    ]
}
