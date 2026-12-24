import Foundation

// MARK: - «Что мне сейчас нужно?»: два вопроса — три функции
// Ответы — таблицей, без ИИ и сети. Имена функций берём из каталога (Core/AppCatalog). Проверка — Tests/Search.

enum FunctionAdvice {
    /// Где вы сейчас.
    enum Stage: Int, CaseIterable, Identifiable {
        case bought, choosing, repair, finishing

        var id: Int { rawValue }
        /// Русский ключ.
        var title: String {
            switch self {
            case .bought: return "Только купили"
            case .choosing: return "Выбираю, как будет"
            case .repair: return "Идёт ремонт"
            case .finishing: return "Почти закончили"
            }
        }
    }

    /// Что беспокоит.
    enum Worry: Int, CaseIterable, Identifiable {
        case cost, look, trust, forget

        var id: Int { rawValue }
        /// Русский ключ.
        var title: String {
            switch self {
            case .cost: return "Сколько это стоит"
            case .look: return "Как это будет выглядеть"
            case .trust: return "Не обманут ли"
            case .forget: return "Ничего не забыть"
            }
        }
    }

    /// Первая функция — от того, где человек сейчас, следующие две — от того, что беспокоит. Без повторов.
    static func places(_ stage: Stage, _ worry: Worry, pro: Bool) -> [AppSpot] {
        let first: [AppSpot]
        switch stage {
        // Без комнаты с размерами ни сметы, ни дизайна: на обычном iPhone размеры — по фото.
        case .bought: first = [pro ? .scanRoom : .roomByPhotos]
        case .choosing: first = [.materials]
        case .repair: first = [.remarks]
        case .finishing: first = [.acceptance]
        }
        let next: [AppSpot]
        switch worry {
        case .cost: next = [.price, .calculators, .shopping]
        case .look: next = [.designPhoto, .studio, .walk]
        case .trust: next = [.quoteCheck, .contracts, .acceptance]
        case .forget: next = [.schedule, .reports, .passport]
        }
        var out: [AppSpot] = []
        for spot in first + next where !out.contains(spot) { out.append(spot) }
        return Array(out.prefix(3))
    }

    static func functions(_ stage: Stage, _ worry: Worry, pro: Bool) -> [AppFunction] {
        places(stage, worry, pro: pro).compactMap { AppCatalog.function($0) }
    }
}
