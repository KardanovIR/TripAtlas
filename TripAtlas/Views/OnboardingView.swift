import SwiftUI
import Photos

/// Первый запуск: что делает приложение, зачем ему все фото и почему это безопасно.
struct OnboardingView: View {
    @Environment(AppSession.self) private var session
    @State private var requesting = false

    var body: some View {
        ZStack {
            SunsetBackground().ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    Image("ShareLogo")
                        .resizable()
                        .frame(width: 84, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
                        .padding(.top, 40)

                    VStack(alignment: .leading, spacing: 10) {
                        Text(L("Ваш атлас путешествий"))
                            .font(Theme.title(40))
                        Text(L("TripAtlas сам находит поездки в ваших фото и превращает их в страницы с картой городов, карточки и видео."))
                            .font(.title3)
                            .opacity(0.92)
                    }

                    VStack(alignment: .leading, spacing: 20) {
                        feature("photo.stack.fill",
                                L("Нужен доступ ко всем фото"),
                                L("Поездки находятся по дате и месту съёмки снимков. Если открыть только часть фото, найдутся не все поездки — выберите «Разрешить полный доступ»."))
                        feature("iphone",
                                L("Всё обрабатывается на телефоне"),
                                L("Фото никуда не загружаются: поиск поездок, отбор лучших кадров, карточки и видео создаются прямо на вашем устройстве."))
                        feature("location.circle.fill",
                                L("В сеть — только координаты городов"),
                                L("Чтобы показать названия и границы городов, приложение отправляет координаты их центров — без фото и без данных о вас."))
                    }
                    .padding(20)
                    .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 180)
            }
            .scrollIndicators(.hidden)

            VStack(spacing: 12) {
                Spacer()
                Button {
                    Task { await allow() }
                } label: {
                    HStack(spacing: 10) {
                        if requesting { ProgressView().tint(Theme.rose) }
                        Text(L("Разрешить доступ к фото"))
                    }
                    .font(.headline)
                    .foregroundStyle(Theme.rose)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(.white, in: Capsule())
                    .shadow(color: .black.opacity(0.2), radius: 14, y: 6)
                }
                .buttonStyle(PressableButtonStyle())
                .disabled(requesting)

                Button(L("Посмотреть на примере")) {
                    session.startDemo()
                }
                .font(.subheadline.weight(.semibold))
                .frame(height: 44)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
        }
        .foregroundStyle(.white)
    }

    private func feature(_ systemImage: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).opacity(0.9)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Системный запрос доступа. Что бы ни ответил пользователь, приветствие пройдено:
    /// при отказе главный экран объяснит, как дать доступ, и предложит демо.
    private func allow() async {
        requesting = true
        defer { requesting = false }
        if PhotoLibraryService.status == .notDetermined {
            _ = await PhotoLibraryService.requestAccess()
        }
        session.finishOnboarding()
    }
}

/// Полоса демо-режима на главном экране.
struct DemoBanner: View {
    @Environment(AppSession.self) private var session

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "sparkles")
                .font(.title3.weight(.semibold))
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Это пример"))
                    .font(.headline)
                Text(L("Так будут выглядеть ваши поездки"))
                    .font(.subheadline)
                    .opacity(0.9)
            }
            Spacer(minLength: 8)
            Button(L("Выйти")) { session.exitDemo() }
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Theme.rose)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.white, in: Capsule())
        }
        .foregroundStyle(.white)
        .padding(16)
        .background { SunsetBackground() }
        .card(cornerRadius: 22)
    }
}

/// Плашка поверх всех экранов демо-режима: всегда видна и ведёт обратно на приветствие.
struct DemoExitBar: View {
    @Environment(AppSession.self) private var session

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .foregroundStyle(Theme.rose)
            Text(L("Демо-режим"))
                .font(.subheadline.weight(.semibold))
            Spacer(minLength: 8)
            Button {
                withAnimation(.snappy) { session.exitDemo() }
            } label: {
                Label(L("Выйти"), systemImage: "xmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Theme.rose, in: Capsule())
            }
            .buttonStyle(PressableButtonStyle())
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .glassCapsule()
        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
    }
}
