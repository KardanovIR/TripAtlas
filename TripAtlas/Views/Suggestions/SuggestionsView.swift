import SwiftUI
import SwiftData

/// Найденные поездки: создать страницу или скрыть.
struct SuggestionsView: View {
    @Environment(TripImporter.self) private var importer
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text(L("Я просмотрел ваши фото и нашёл поездки. Создайте для них страницы — с картой городов и фотографиями по дням."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    ForEach(importer.candidates) { candidate in
                        CandidateCard(
                            candidate: candidate,
                            isCreating: importer.creatingIDs.contains(candidate.id),
                            onCreate: { Task { await importer.createTrip(from: candidate, in: context) } },
                            onDismiss: { withAnimation(.snappy) { importer.dismiss(candidate, in: context) } }
                        )
                        .transition(.asymmetric(insertion: .opacity, removal: .scale(scale: 0.9).combined(with: .opacity)))
                        .scrollFade()
                    }
                }
                .padding(20)
                .animation(.snappy, value: importer.candidates.map(\.id))
            }
            .overlay {
                if importer.candidates.isEmpty {
                    ContentUnavailableView(L("Всё разобрано"), systemImage: "checkmark.seal",
                                           description: Text(L("Новые поездки появятся здесь после следующего сканирования.")))
                }
            }
            .safeAreaInset(edge: .bottom) {
                if importer.isCreating {
                    CreationBar { dismiss() }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: importer.isCreating)
            .navigationTitle(L("Новые поездки"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Готово")) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if importer.isCreatingAll {
                        ProgressView()
                    } else {
                        Button(L("Создать все")) {
                            Task { await importer.createAll(in: context) }
                        }
                        .fontWeight(.semibold)
                        .disabled(importer.candidates.isEmpty)
                    }
                }
            }
        }
    }
}

/// Панель внизу окна, пока создаются поездки: ждать здесь не нужно.
private struct CreationBar: View {
    let onClose: () -> Void

    @Environment(TripImporter.self) private var importer

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Создаю поездки: %@ из %@", "\(importer.creationCurrent)", "\(importer.creationTotal)"))
                    .font(.headline)
                    .monospacedDigit()
                Text(L("Ждать здесь не нужно: закройте окно, и всё продолжится само. Только не сворачивайте приложение."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ProgressView(value: Double(importer.creationDone), total: Double(max(importer.creationTotal, 1)))
                .tint(Theme.rose)
                .animation(.smooth, value: importer.creationDone)

            Button(action: onClose) {
                Text(L("Закрыть и продолжить"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(Theme.sunset, in: Capsule())
            }
            .buttonStyle(PressableButtonStyle())
        }
        .padding(18)
        .glass(cornerRadius: 26)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }
}

private struct CandidateCard: View {
    let candidate: TripDetector.Candidate
    let isCreating: Bool
    let onCreate: () -> Void
    let onDismiss: () -> Void

    @State private var placeName: String?
    @State private var flag = ""

    private var previewIDs: [String] {
        let p = candidate.photos
        guard p.count > 3 else { return p.map(\.id) }
        return [p[p.count / 2].id, p[0].id, p[p.count - 1].id]
    }

    private var dateText: String {
        (candidate.start..<max(candidate.start, candidate.end))
            .formatted(.interval.day().month(.abbreviated).year())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            collage
                .frame(height: 190)

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(placeName.map { "\(flag) \($0)" } ?? L("Определяю место…"))
                        .font(Theme.title(22))
                        .lineLimit(1)
                        .redacted(reason: placeName == nil ? .placeholder : [])
                    Text("\(dateText) · \(Plural.count(candidate.dayCount, .day)) · \(Plural.count(candidate.photos.count, .photo))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    Button(action: onCreate) {
                        Group {
                            if isCreating {
                                HStack(spacing: 8) {
                                    ProgressView().tint(.white)
                                    Text(L("Определяю города…"))
                                }
                            } else {
                                Label(L("Создать страницу"), systemImage: "plus")
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(Theme.sunset, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isCreating)

                    Button(action: onDismiss) {
                        Image(systemName: "eye.slash")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 46, height: 46)
                            .background(Color(.tertiarySystemFill), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isCreating)
                    .accessibilityLabel(L("Скрыть"))
                }
            }
            .padding(16)
        }
        .background(Color(.secondarySystemGroupedBackground))
        .card(cornerRadius: 26)
        .task(id: candidate.id) {
            let c = candidate.cover
            let place = await GeocodingService.shared.place(latitude: c.latitude, longitude: c.longitude)
            flag = place.countryCode.map(Geo.flag(for:)) ?? ""
            placeName = place.displayName.isEmpty ? L("Поездка") : place.displayName
        }
    }

    /// Крупное фото слева и два маленьких справа.
    private var collage: some View {
        GeometryReader { geo in
            let spacing: CGFloat = 3
            let ids = previewIDs
            HStack(spacing: spacing) {
                PhotoThumbnail(assetID: ids.first, size: 400)
                    .frame(width: ids.count > 1 ? geo.size.width * 0.64 : geo.size.width)
                if ids.count > 1 {
                    VStack(spacing: spacing) {
                        ForEach(ids.dropFirst(), id: \.self) { id in
                            PhotoThumbnail(assetID: id, size: 220)
                        }
                    }
                }
            }
        }
    }
}
