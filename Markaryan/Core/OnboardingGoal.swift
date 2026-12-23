import Foundation

/// Что человек ответил на «Что у вас?» при первом запуске — слабая подсказка о типе объекта, пока данных нет
/// (`ProjectKindDetector`). Ключ и значения — прежних сборок; `contractor` и `designer` больше не предлагаем, но сохранённые читаем.
enum OnboardingGoal: String, CaseIterable, Sendable {
    case apartment, house, contractor, designer, browse

    static let key = "onboarding.goal"
    static var saved: OnboardingGoal? { UserDefaults.standard.string(forKey: key).flatMap(OnboardingGoal.init(rawValue:)) }

    static func save(_ raw: String?) {
        guard let goal = raw.flatMap(OnboardingGoal.init(rawValue:)) else { return }
        UserDefaults.standard.set(goal.rawValue, forKey: key)
    }
}
