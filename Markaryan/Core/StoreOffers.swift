import Foundation

// MARK: - Предложения App Store на экране «Тарифы и баланс»: какие ID спрашивать, когда спрашивать заново,
// чем закончилась загрузка и «Восстановить покупки». Только логика (без StoreKit) — её проверяют Tests/StoreOffers.

/// Блок «Подписки и кредиты»: грузим, загрузили или не вышло (ошибка, тайм-аут, App Store вернул пустой список).
enum StoreOffersState: Equatable {
    case loading
    case loaded
    case failed
}

/// Чем закончилась синхронизация с App Store при «Восстановить покупки».
enum StoreSyncOutcome: Equatable {
    case ok
    case cancelled
    case failed
}

/// Итог «Восстановить покупки» — его видит человек.
enum RestoreResult: Equatable {
    case restored
    case nothingToRestore
    case cancelled
    case appStoreFailed
    case serverUnavailable
    case otherAccount
    /// Сервер ответил, но покупку не принял.
    case refused
}

enum StoreOffers {
    /// Сколько ждём предложения (сервер + App Store), прежде чем показать «Не удалось загрузить…» и «Повторить».
    static let timeout: TimeInterval = 15
    /// Сколько ждём ответ сервера со списком товаров; не ответил — спрашиваем App Store по встроенному списку.
    static let serverTimeout: TimeInterval = 8

    /// Если сервер не ответил или не прислал список: что продаётся сейчас (server/src/billing.js — PRODUCTS без
    /// HIDDEN_PRODUCTS). Скрытые там подписки, 1500 кредитов, «Ремонт квартиры» и снятые с продажи пакеты (RETIRED_PACKS)
    /// сюда не входят: проверяющий должен видеть только то, что можно купить.
    static let fallbackIDs = [
        "smetapro.v2.credits.100",
        "smetapro.v2.credits.500",
        "smetapro.v2.pack.smeta",
    ]

    /// Какие ID спросить у App Store: присланные сервером (без пустых и повторов), а если их нет — встроенный список.
    static func productIDs(fromServer ids: [String]?) -> [String] {
        var seen = Set<String>()
        let server = (ids ?? []).filter { !$0.isEmpty && seen.insert($0).inserted }
        return server.isEmpty ? fallbackIDs : server
    }

    /// Спрашивать ли App Store заново. Пустой результат не запоминаем: пока предложений нет — спрашиваем при каждом
    /// открытии экрана; сервер прислал другой список (например, после встроенного) — тоже заново.
    static func needsFetch(wanted: [String], fetched: [String]?, loadedCount: Int) -> Bool {
        guard loadedCount > 0, let fetched else { return true }
        return Set(wanted) != Set(fetched)
    }

    /// Состояние после ответа App Store: nil — ошибка; пустой список — тоже «не удалось» (а не вечная загрузка).
    static func state(afterFetch count: Int?) -> StoreOffersState {
        guard let count, count > 0 else { return .failed }
        return .loaded
    }

    /// Состояние, когда вышло время ожидания: ещё грузится — «не удалось»; уже есть ответ — без изменений.
    static func state(afterTimeout current: StoreOffersState) -> StoreOffersState {
        current == .loading ? .failed : current
    }

    /// Оплата прошла, а сервер о ней ещё не знает: через сколько секунд дослать снова. Человек ждёт на экране — первые две минуты раз в
    /// 5 секунд, потом ещё десять минут раз в полминуты; дальше nil — до возвращения связи или в приложение.
    static func resendPause(after attempts: Int) -> TimeInterval? {
        switch attempts {
        case ..<24: return 5
        case ..<44: return 30
        default: return nil
        }
    }

    /// Итог «Восстановить покупки». `found` — сколько покупок нашлось у Apple (подписки, пакеты, недоставленные).
    static func restoreResult(sync: StoreSyncOutcome, found: Int, notDelivered: Bool, otherAccount: Bool, refused: Bool = false) -> RestoreResult {
        if found == 0 {
            switch sync {
            case .ok: return .nothingToRestore
            case .cancelled: return .cancelled
            case .failed: return .appStoreFailed
            }
        }
        if notDelivered { return .serverUnavailable }
        if otherAccount { return .otherAccount }
        if refused { return .refused }
        return .restored
    }
}
