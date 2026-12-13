import SwiftUI
import MapKit

/// Выбор «дома» вручную: поиск города или адреса через Apple Maps.
struct HomePickerView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKeys.homeRadiusKm) private var homeRadiusKm: Double = 80

    @State private var search = PlaceSearch()
    @State private var manual = HomeStore.manual
    @State private var detectedName: String?
    @State private var resolving = false

    var body: some View {
        List {
            if search.query.isEmpty {
                currentSection
            } else {
                resultsSection
            }
        }
        .navigationTitle(L("Дом"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search.query,
                    placement: .navigationBarDrawer(displayMode: .always),
                    prompt: L("Город или адрес"))
        .task { await loadDetectedName() }
    }

    // MARK: - Текущий дом

    @ViewBuilder
    private var currentSection: some View {
        if let manual {
            Section {
                HomeMapPreview(coordinate: manual.coordinate, radiusKm: homeRadiusKm)
                    .listRowInsets(EdgeInsets())
                Label(manual.name, systemImage: "house.fill")
                    .font(.headline)
                Button(L("Определять автоматически")) {
                    HomeStore.manual = nil
                    self.manual = nil
                }
            } header: {
                Text(L("Указан вручную"))
            } footer: {
                Text(L("Поездкой считаются фото дальше %@ км от этого места.", "\(Int(homeRadiusKm))"))
            }
        } else {
            Section {
                if let coordinate = HomeStore.latestDetected {
                    HomeMapPreview(coordinate: coordinate, radiusKm: homeRadiusKm)
                        .listRowInsets(EdgeInsets())
                }
                Label(detectedName ?? L("Пока не определён"), systemImage: "sparkles")
                    .font(.headline)
            } header: {
                Text(L("Определён по фото"))
            } footer: {
                Text(L("Найдите свой город через поиск выше, чтобы указать дом вручную."))
            }
        }
    }

    // MARK: - Результаты поиска

    private var resultsSection: some View {
        Section {
            if search.results.isEmpty {
                Text(L("Ничего не найдено"))
                    .foregroundStyle(.secondary)
            }
            ForEach(search.results, id: \.self) { completion in
                Button {
                    Task { await choose(completion) }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(completion.title)
                            .foregroundStyle(.primary)
                        if !completion.subtitle.isEmpty {
                            Text(completion.subtitle)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(resolving)
            }
        }
    }

    private func choose(_ completion: MKLocalSearchCompletion) async {
        resolving = true
        defer { resolving = false }
        let request = MKLocalSearch.Request(completion: completion)
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else { return }
        let c = item.placemark.coordinate
        let home = ManualHome(name: completion.title,
                              coordinate: Coordinate(latitude: c.latitude, longitude: c.longitude))
        HomeStore.manual = home
        manual = home
        dismiss()
    }

    private func loadDetectedName() async {
        guard manual == nil, let c = HomeStore.latestDetected else { return }
        let place = await GeocodingService.shared.place(latitude: c.latitude, longitude: c.longitude)
        detectedName = [place.city, place.country].compactMap { $0 }.joined(separator: ", ")
    }
}

/// Небольшая карта: дом и радиус, за которым начинаются поездки.
private struct HomeMapPreview: View {
    let coordinate: Coordinate
    let radiusKm: Double

    var body: some View {
        let center = CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let span = radiusKm * 2.6 * 1000
        Map(initialPosition: .region(MKCoordinateRegion(center: center,
                                                        latitudinalMeters: span,
                                                        longitudinalMeters: span)),
            interactionModes: []) {
            MapCircle(center: center, radius: radiusKm * 1000)
                .foregroundStyle(Theme.rose.opacity(0.15))
                .stroke(Theme.rose, lineWidth: 2)
            Marker("", systemImage: "house.fill", coordinate: center)
                .tint(Theme.rose)
        }
        .frame(height: 180)
        .id("\(coordinate.latitude),\(coordinate.longitude),\(radiusKm)")
    }
}

/// Подсказки Apple Maps по мере ввода: города и адреса.
@Observable
final class PlaceSearch: NSObject, MKLocalSearchCompleterDelegate {
    var query = "" {
        didSet { completer.queryFragment = query }
    }
    private(set) var results: [MKLocalSearchCompletion] = []

    @ObservationIgnored private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.resultTypes = .address
        completer.delegate = self
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        results = completer.results
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        results = []
    }
}
