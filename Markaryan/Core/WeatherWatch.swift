import Foundation

// MARK: - Погода следит за графиком
// Есть работа на улице — смотрим прогноз там, где объект: при входе, на экране «График» и в фоне вместе с новостями. Помешает —
// карточка в графике и одно уведомление вечером накануне. Правила — WorkWeather.swift; без точки на карте молчим.

@MainActor final class WeatherWatch: ObservableObject {
    static let shared = WeatherWatch()

    /// Совет открытого объекта.
    @Published private(set) var advice: WorkWeather.Advice?
    /// Уведомления о советах, по одному на объект; хранятся, чтобы не сказать дважды.
    private(set) var calls: [WeatherCall]
    private let sky = SiteWeatherModel()
    private var askedAt = Date.distantPast
    private var object: UUID?
    private static let callsKey = "weather.calls", skipKey = "weather.skip"

    private init() { calls = UserDefaults.standard.data(forKey: Self.callsKey).flatMap { try? JSONDecoder().decode([WeatherCall].self, from: $0) } ?? [] }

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
        guard let id = store.activeProjectID else { return }
        guard store.inObject, store.objectKind.hasExterior, let place = store.weatherPlace else { forget(id); return }
        let items = store.objectWorks.schedule
        guard items.contains(where: { WorkWeather.isOutdoor($0) }) else { forget(id); return }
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
        let old = calls.first { $0.object == id }
        guard next?.id != old?.advice.id || next?.to != old?.advice.to else { return }
        // Об этом дне вечером уже сказали — второго уведомления не нужно.
        if let next, var told = old, told.advice.bad == next.bad, told.at <= Date() {
            told.advice = next
            keep(told, of: id)
        } else {
            keep(next.flatMap { WeatherCall($0, object: id, now: Date()) }, of: id)
        }
    }

    private func keep(_ call: WeatherCall?, of object: UUID) {
        calls.removeAll { $0.object == object }
        if let call { calls.append(call) }
        UserDefaults.standard.set(try? JSONEncoder().encode(calls), forKey: Self.callsKey)
    }

    private func forget(_ object: UUID) {
        if advice != nil { advice = nil }
        if calls.contains(where: { $0.object == object }) { keep(nil, of: object) }
    }

    /// «Оставить»: об этой помехе неделю не говорим.
    func skip(_ id: String, store: AppStore) {
        skipped.append(id)
        if advice?.id == id { advice = nil }
        if let call = calls.first(where: { $0.advice.id == id }) { keep(nil, of: call.object) }
        store.rebuildReminders()
        recheck(store)
    }
}
