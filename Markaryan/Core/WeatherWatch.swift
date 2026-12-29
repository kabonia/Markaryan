import Foundation

// MARK: - Погода следит за графиком
// Есть работа на улице — смотрим прогноз там, где объект: при входе, на экране «График» и в фоне вместе с новостями. Помешает —
// карточка в графике и одно уведомление вечером накануне. Правила — WorkWeather.swift; без точки на карте молчим.

@MainActor final class WeatherWatch: ObservableObject {
    static let shared = WeatherWatch()

    /// Совет открытого объекта.
    @Published private(set) var advice: WorkWeather.Advice?
    /// Уведомление о нём; хранится, чтобы не сказать дважды.
    private(set) var call: WeatherCall?
    private let sky = SiteWeatherModel()
    private var askedAt = Date.distantPast
    private var object: UUID?
    private static let callKey = "weather.call", skipKey = "weather.skip"

    private init() { call = UserDefaults.standard.data(forKey: Self.callKey).flatMap { try? JSONDecoder().decode(WeatherCall.self, from: $0) } }

    private var skipped: [String] {
        get { UserDefaults.standard.stringArray(forKey: Self.skipKey) ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(40)), forKey: Self.skipKey) }
    }

    /// «Завтра», «в субботу», «12 янв.» — день совета словами.
    static func day(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "сегодня".tr }
        return Calendar.current.isDateInTomorrow(date) ? "завтра".tr : date.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: AppLanguage.code)))
    }

    /// Прогноз на неделю против графика открытого объекта. Работ на улице нет — в сеть не идём.
    func refresh(_ store: AppStore, force: Bool = false) async {
        guard store.inObject, store.objectKind.hasExterior, let id = store.activeProjectID, let place = store.weatherPlace else { forget(); return }
        let items = store.objectWorks.schedule
        guard items.contains(where: { WorkWeather.isOutdoor($0) }) else { forget(); return }
        // Совет прежнего объекта к этому графику не относится.
        if object != id, advice != nil { advice = nil }
        if force || object != id || Date().timeIntervalSince(askedAt) > 1800 {
            await sky.load(place, force: force)
            (askedAt, object) = (Date(), id)
        }
        guard store.activeProjectID == id else { return }
        look(items, id)
    }

    /// График поправили — тот же прогноз, новый ответ.
    func recheck(_ store: AppStore) {
        guard let id = store.activeProjectID, id == object else { return }
        look(store.objectWorks.schedule, id)
    }

    private func look(_ items: [WorkItem], _ id: UUID) {
        let days = sky.days.map { WorkWeather.Day(date: $0.date, rain: $0.precipitation, chance: $0.rainChance, wind: $0.wind, low: $0.minTemp) }
        guard !days.isEmpty else { return }
        let next = WorkWeather.advice(items, days, skip: Set(skipped))
        if advice != next { advice = next }
        if next?.id != call?.advice.id || next?.to != call?.advice.to {
            if let next, let told = call, told.advice.id == next.id, told.at <= Date() {
                call?.advice = next
            } else {
                call = next.flatMap { WeatherCall($0, object: id, now: Date()) }
            }
            UserDefaults.standard.set(call.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.callKey)
        }
    }

    private func forget() {
        if advice != nil { advice = nil }
        guard call != nil else { return }
        call = nil
        UserDefaults.standard.removeObject(forKey: Self.callKey)
    }

    /// «Оставить»: об этом дне больше не говорим.
    func skip(_ id: String, store: AppStore) {
        skipped.append(id)
        if advice?.id == id { advice = nil }
        if call?.advice.id == id { forget() }
        store.rebuildReminders()
        recheck(store)
    }
}
