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
                        Label(hint, systemImage: hint == "Явных проблем не видно." ? "checkmark.seal" : "exclamationmark.triangle")
                            .font(.subheadline)
                            .foregroundStyle(hint == "Явных проблем не видно." ? Color.green : Color.orange)
                    }
                } header: {
                    Text("Вероятные причины")
                } footer: {
                    Text("Последнее сканирование: \(report.date.formatted(date: .abbreviated, time: .shortened))")
                }

                Section("Медиатека") {
                    row("Доступ к фото", report.accessTitle)
                    row("Снимков", "\(report.library.total)")
                    row("С геометкой", "\(report.library.withLocation)")
                    row("Без геометки", "\(report.library.noLocation)")
                    row("Скриншотов", "\(report.library.screenshots)")
                }

                Section("Итог") {
                    row("Найдено поездок", "\(report.found)")
                    row("Уже созданы", "\(report.skippedExisting)")
                    row("Пересекаются с созданными", "\(report.skippedOverlap)")
                    row("Скрыты", "\(report.skippedDismissed)")
                    row("Предложено новых", "\(report.suggested)")
                }

                Section {
                    Text(report.text)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                } header: {
                    Text("Полный отчёт")
                } footer: {
                    Text("Без координат и фото: только числа, настройки и названия «домашних» городов.")
                }

                Section {
                    ShareLink(item: report.text, subject: Text("TripAtlas — диагностика"),
                              preview: SharePreview("Диагностика TripAtlas")) {
                        Label("Отправить отчёт", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        UIPasteboard.general.string = report.text
                        copied = true
                    } label: {
                        Label(copied ? "Скопировано" : "Скопировать", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                }
            } else {
                ContentUnavailableView("Отчётов пока нет", systemImage: "stethoscope",
                                       description: Text("Отчёт появится после сканирования медиатеки."))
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
                        Label("Пересканировать с отчётом", systemImage: "arrow.clockwise")
                        Spacer()
                        if importer.phase == .scanning { ProgressView() }
                    }
                }
                .disabled(importer.phase == .scanning)
            } footer: {
                Text("Созданные поездки не меняются. Если найдутся новые, они появятся на главном экране в «Новых поездках».")
            }

            if reports.count > 1 {
                Section("Предыдущие сканирования") {
                    ForEach(reports.dropFirst()) { report in
                        DisclosureGroup {
                            Text(report.text)
                                .font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(report.date.formatted(date: .abbreviated, time: .shortened))
                                Text("снимков \(report.library.total) · найдено \(report.found)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Диагностика")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { reports = Diagnostics.reports() }
    }

    private func row(_ title: String, _ value: String) -> some View {
        LabeledContent(title, value: value)
    }
}
