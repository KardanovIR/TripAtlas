import SwiftUI
import SwiftData

/// Отчёты о сканировании медиатеки: почему найдено столько поездок.
/// Тестировщик отправляет отчёт разработчику кнопкой «Отправить».
struct DiagnosticsView: View {
    @Environment(TripImporter.self) private var importer
    @Query private var trips: [Trip]
    @Query private var dismissed: [DismissedSuggestion]
    @State private var reports: [ScanReport] = Diagnostics.reports()
    @State private var copied = false

    private var latest: ScanReport? { reports.first }

    var body: some View {
        List {
            if let report = latest {
                Section {
                    ForEach(report.hints, id: \.self) { hint in
                        Label(hint, systemImage: hint == L("Явных проблем не видно.") ? "checkmark.seal" : "exclamationmark.triangle")
                            .font(.subheadline)
                            .foregroundStyle(hint == L("Явных проблем не видно.") ? Color.green : Color.orange)
                    }
                } header: {
                    Text(L("Вероятные причины"))
                } footer: {
                    Text(L("Последнее сканирование: %@", report.date.formatted(date: .abbreviated, time: .shortened)))
                }

                Section(L("Медиатека")) {
                    row(L("Доступ к фото"), report.accessTitle)
                    row(L("Снимков"), "\(report.library.total)")
                    row(L("С геометкой"), "\(report.library.withLocation)")
                    row(L("Без геометки"), "\(report.library.noLocation)")
                    row(L("Скриншотов"), "\(report.library.screenshots)")
                }

                Section(L("Итог")) {
                    row(L("Найдено поездок"), "\(report.found)")
                    row(L("Уже созданы"), "\(report.skippedExisting)")
                    row(L("Пересекаются с созданными"), "\(report.skippedOverlap)")
                    row(L("Скрыты"), "\(report.skippedDismissed)")
                    row(L("Предложено новых"), "\(report.suggested)")
                }

                Section {
                    Text(report.text)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                } header: {
                    Text(L("Полный отчёт"))
                } footer: {
                    Text(L("Без координат и фото: только числа, настройки и названия «домашних» городов."))
                }

                Section {
                    ShareLink(item: report.text, subject: Text(L("TripAtlas — диагностика")),
                              preview: SharePreview(L("Диагностика TripAtlas"))) {
                        Label(L("Отправить отчёт"), systemImage: "square.and.arrow.up")
                    }
                    Button {
                        UIPasteboard.general.string = report.text
                        copied = true
                    } label: {
                        Label(copied ? L("Скопировано") : L("Скопировать"), systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                }
            } else {
                ContentUnavailableView(L("Отчётов пока нет"), systemImage: "stethoscope",
                                       description: Text(L("Отчёт появится после сканирования медиатеки.")))
            }

            Section {
                Button {
                    Task {
                        await importer.scan(existing: trips, dismissed: Set(dismissed.map(\.signature)))
                        reports = Diagnostics.reports()
                        copied = false
                    }
                } label: {
                    HStack {
                        Label(L("Пересканировать с отчётом"), systemImage: "arrow.clockwise")
                        Spacer()
                        if importer.phase == .scanning { ProgressView() }
                    }
                }
                .disabled(importer.phase == .scanning)
            } footer: {
                Text(L("Созданные поездки не меняются. Если найдутся новые, они появятся на главном экране в «Новых поездках»."))
            }

            if reports.count > 1 {
                Section(L("Предыдущие сканирования")) {
                    ForEach(reports.dropFirst()) { report in
                        DisclosureGroup {
                            Text(report.text)
                                .font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(report.date.formatted(date: .abbreviated, time: .shortened))
                                Text(L("снимков %@ · найдено %@", "\(report.library.total)", "\(report.found)"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(L("Диагностика"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { reports = Diagnostics.reports() }
    }

    private func row(_ title: String, _ value: String) -> some View {
        LabeledContent(title, value: value)
    }
}
