import StoreKit
import UIKit

/// Просит оценку в App Store в момент радости — когда пользователь поделился
/// или сохранил карточку/видео. Не чаще одного раза на версию; iOS сама
/// дополнительно ограничивает показ (до 3 раз в год) и может не показать окно.
@MainActor
enum ReviewPrompter {
    private static let eventsKey = "reviewPositiveEvents"
    private static let askedVersionKey = "reviewAskedVersion"
    /// Со скольких удачных шерингов просить оценку.
    private static let threshold = 2

    static func didShareSomething() {
        let defaults = UserDefaults.standard
        let events = defaults.integer(forKey: eventsKey) + 1
        defaults.set(events, forKey: eventsKey)

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        guard events >= threshold, defaults.string(forKey: askedVersionKey) != version else { return }
        defaults.set(version, forKey: askedVersionKey)

        Task { @MainActor in
            // Даём закрыться меню «Поделиться» и тосту.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }) else { return }
            AppStore.requestReview(in: scene)
        }
    }
}
