import Foundation
import Photos
import UIKit
import SwiftData
import Observation

/// Сканирует медиатеку, предлагает новые поездки и создаёт из них страницы.
@Observable
@MainActor
final class TripImporter {

    enum Phase: Equatable {
        case idle, scanning, ready, denied
    }

    private(set) var phase: Phase = .idle
    private(set) var candidates: [TripDetector.Candidate] = []
    private(set) var creatingIDs: Set<String> = []
    /// Поездки в очереди на создание, включая те, что создаются сейчас.
    private var queuedIDs: Set<String> = []
    /// Прогресс текущей очереди: «3 из 14». Обнуляется, когда очередь опустела.
    private(set) var creationTotal = 0
    private(set) var creationDone = 0
    /// Запущено «Создать все». Хранится здесь, а не в окне: окно можно закрыть и открыть снова.
    private(set) var isCreatingAll = false
    /// Созданные за этот запуск: сканирование, начатое до создания, не предложит их повторно.
    private var createdIDs: Set<String> = []

    var isCreating: Bool { creationTotal > 0 }
    /// Номер поездки, которая создаётся сейчас.
    var creationCurrent: Int { min(creationDone + 1, creationTotal) }
    /// Поездки, в которых сейчас ищутся служебные фото.
    private(set) var cleaningIDs: Set<String> = []
    private(set) var lastScan: Date?
    /// Отчёт о последнем сканировании (экран «Диагностика»).
    private(set) var lastReport: ScanReport?
    /// Приложению дан доступ только к выбранным фото.
    private(set) var accessLimited = false
    /// Демо-режим: медиатека не читается, поездки — примеры.
    let isDemo: Bool

    init(demo: Bool = false) {
        isDemo = demo
        if demo {
            phase = .ready
            lastScan = .now
        }
    }

    // MARK: - Сканирование

    func scan(existing: [Trip], dismissed: Set<String>) async {
        guard phase != .scanning, !isDemo else { return }
        let started = Date()

        var status = PhotoLibraryService.status
        if status == .notDetermined { status = await PhotoLibraryService.requestAccess() }
        accessLimited = status == .limited

        var report = ScanReport()
        report.appVersion = Diagnostics.appVersion
        report.device = Diagnostics.deviceModel
        report.system = UIDevice.current.systemVersion
        report.access = Self.accessName(status)
        report.existingTrips = existing.count

        guard status == .authorized || status == .limited else {
            phase = .denied
            Diagnostics.save(report)
            lastReport = report
            return
        }

        phase = .scanning
        let config = TripDetector.Config.fromDefaults()
        report.homeRadiusKm = config.homeRadiusKm
        report.maxGapHours = config.maxGapHours
        report.minPhotos = config.minPhotos

        let (found, library, detection) = await Task.detached(priority: .userInitiated) {
            let (samples, stats) = PhotoLibraryService.fetchGeotaggedSamplesWithStats()
            HomeStore.save(from: samples, config: config)
            let (candidates, detection) = TripDetector(config: config).detectWithReport(samples)
            return (candidates, stats, detection)
        }.value

        let existingRanges = existing.map { ($0.startDate, $0.endDate) }
        let existingSignatures = Set(existing.map(\.signature))

        var fresh: [TripDetector.Candidate] = []
        for candidate in found {
            if dismissed.contains(candidate.id) {
                report.skippedDismissed += 1
            } else if existingSignatures.contains(candidate.id) || createdIDs.contains(candidate.id) {
                report.skippedExisting += 1
            } else if existingRanges.contains(where: { candidate.start <= $0.1 && candidate.end >= $0.0 }) {
                report.skippedOverlap += 1
            } else {
                fresh.append(candidate)
            }
        }
        candidates = fresh.sorted { $0.start > $1.start }

        lastScan = .now
        phase = .ready

        report.library = library
        report.detection = detection
        report.found = found.count
        report.suggested = fresh.count
        report.duration = Date().timeIntervalSince(started)
        await finishReport(report)
    }

    /// Дописывает в отчёт города «дома» и сохраняет его.
    private func finishReport(_ report: ScanReport) async {
        var report = report
        if let global = report.detection.homes.global?.coordinate {
            report.homeCities["all"] = await Self.cityName(global)
        }
        for (year, entry) in report.detection.homes.byYear where entry.ownForYear {
            if let coordinate = entry.coordinate {
                report.homeCities[String(year)] = await Self.cityName(coordinate)
            }
        }
        Diagnostics.save(report)
        lastReport = report
    }

    private static func cityName(_ c: Coordinate) async -> String {
        let place = await GeocodingService.shared.place(latitude: c.latitude, longitude: c.longitude)
        return place.city ?? place.country ?? "?"
    }

    private static func accessName(_ status: PHAuthorizationStatus) -> String {
        switch status {
        case .authorized: "full"
        case .limited: "limited"
        case .denied: "denied"
        case .restricted: "restricted"
        case .notDetermined: "notDetermined"
        @unknown default: "unknown"
        }
    }

    // MARK: - Действия с предложениями

    func createTrip(from candidate: TripDetector.Candidate, in context: ModelContext) async {
        // Поездку могли уже создать или скрыть, пока она ждала очереди.
        guard !creatingIDs.contains(candidate.id),
              candidates.contains(where: { $0.id == candidate.id }) else { return }
        enqueue(candidate.id)
        creatingIDs.insert(candidate.id)
        defer {
            creatingIDs.remove(candidate.id)
            finish(candidate.id)
        }

        // 1. Геокодируем опорные точки (не ближе 10 км друг к другу).
        let anchors = TripDetector.placeAnchors(candidate.photos, minSpacingKm: 10, limit: 30)
        var anchorPlaces: [Place?] = []
        for anchor in anchors {
            let place = await GeocodingService.shared.place(latitude: anchor.latitude, longitude: anchor.longitude)
            anchorPlaces.append(place.city != nil || place.country != nil ? place : nil)
        }

        // 2. Раскладываем все фото по городам и строим зоны.
        let places = ZoneBuilder.zones(photos: candidate.photos, anchors: anchors, places: anchorPlaces)

        let trip = Trip(
            signature: candidate.id,
            title: TripTitleBuilder.title(for: places, start: candidate.start),
            startDate: candidate.start,
            endDate: candidate.end,
            assetIdentifiers: candidate.photos.map(\.id),
            assetDates: candidate.photos.map(\.date),
            coverAssetIdentifier: candidate.cover.id,
            route: candidate.route.map {
                RoutePoint(latitude: $0.latitude, longitude: $0.longitude, date: $0.date, assetID: $0.id)
            },
            places: places
        )
        context.insert(trip)
        try? context.save()
        createdIDs.insert(candidate.id)
        candidates.removeAll { $0.id == candidate.id }
        BoundaryStore.prefetch(places)
        Task { await cleanUp(trip, in: context) }
    }

    func createAll(in context: ModelContext) async {
        guard !isCreatingAll else { return }
        isCreatingAll = true
        defer { isCreatingAll = false }

        let batch = candidates
        for candidate in batch { enqueue(candidate.id) }
        for candidate in batch where !creatingIDs.contains(candidate.id) {
            await createTrip(from: candidate, in: context)
            finish(candidate.id)
        }
    }

    private func enqueue(_ id: String) {
        if queuedIDs.insert(id).inserted { creationTotal += 1 }
    }

    /// Повторный вызов для той же поездки ничего не меняет.
    private func finish(_ id: String) {
        guard queuedIDs.remove(id) != nil else { return }
        creationDone += 1
        if queuedIDs.isEmpty {
            creationTotal = 0
            creationDone = 0
        }
    }

    func dismiss(_ candidate: TripDetector.Candidate, in context: ModelContext) {
        context.insert(DismissedSuggestion(signature: candidate.id))
        try? context.save()
        candidates.removeAll { $0.id == candidate.id }
        finish(candidate.id)
    }

    /// Для поездок из прошлой версии: раскладывает фото по городам, если это ещё не сделано.
    func backfillAssignments(_ trip: Trip, in context: ModelContext) async {
        guard !trip.places.isEmpty, trip.places.contains(where: { $0.assetIDs == nil }) else { return }
        let ids = trip.assetIdentifiers
        let samples = await Task.detached(priority: .userInitiated) {
            PhotoLibraryService.samples(for: ids)
        }.value
        trip.places = ZoneBuilder.assign(photos: samples, to: trip.places)
        try? context.save()
    }

    /// Убирает страну из всех поездок (например, если фото из самолёта определились неверно).
    func removeCountryEverywhere(_ code: String, trips: [Trip], in context: ModelContext) {
        for trip in trips where trip.countryCodes.contains(code) {
            trip.removeCountry(code)
        }
        try? context.save()
    }

    // MARK: - Служебные фото

    static var hidesUtilityPhotos: Bool {
        UserDefaults.standard.object(forKey: SettingsKeys.hideUtilityPhotos) as? Bool ?? true
    }

    /// Оценивает фото поездки: прячет чеки, документы и прочие служебные снимки,
    /// запоминает оценки красоты и делает обложкой лучшее фото.
    func cleanUp(_ trip: Trip, in context: ModelContext) async {
        guard !isDemo, !trip.photosAnalyzed, !cleaningIDs.contains(trip.signature) else { return }
        cleaningIDs.insert(trip.signature)
        defer { cleaningIDs.remove(trip.signature) }

        let assessments = await PhotoQualityService.shared.assess(trip.assetIdentifiers)
        guard trip.modelContext != nil else { return }   // поездку успели удалить

        trip.photoScores = assessments.mapValues(\.score)
        if Self.hidesUtilityPhotos {
            let utility = Set(assessments.filter { $0.value.isUtility }.keys)
            // Если служебные — вообще все фото, ничего не прячем: значит, Vision ошибся.
            if utility.count < trip.assetIdentifiers.count { trip.hide(utility) }
        }
        trip.coverAssetIdentifier = trip.bestPhoto(in: trip.assetIdentifiers) ?? trip.coverAssetIdentifier
        trip.places = trip.places.map { place in
            var p = place
            if let ids = p.assetIDs, !ids.isEmpty { p.coverAssetID = trip.bestPhoto(in: ids) }
            return p
        }
        trip.photosAnalyzed = true
        try? context.save()
    }

    /// Проверяет поездки, созданные до появления фильтра. По одной, в фоне.
    func cleanUpAll(_ trips: [Trip], in context: ModelContext) async {
        for trip in trips where !trip.photosAnalyzed {
            await cleanUp(trip, in: context)
        }
    }

    /// Удаляет поездку и запоминает её подпись, чтобы она не предлагалась снова.
    func delete(_ trip: Trip, in context: ModelContext) {
        context.insert(DismissedSuggestion(signature: trip.signature))
        createdIDs.remove(trip.signature)
        context.delete(trip)
        try? context.save()
    }
}
