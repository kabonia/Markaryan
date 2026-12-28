import Foundation

// MARK: - «Записать Нике» с закрытым телефоном
// Кнопка «Действие» и Siri: сказали — записано, iPhone не разблокируют. Поэтому здесь можно только добавить своё — задачу, покупку,
// замечание, работу в график или запись в дневник: прочитать объект и потратить деньги отсюда нельзя. Разбирает телефон, без сети
// и кредитов; слова не пропадают никогда: не поняли — это запись в дневнике. Проверка — Tests/NikaDeed.

enum NikaPocket: Equatable, Sendable {
    /// Дело, которое только добавляет.
    case deed(NikaDeed)
    /// Записать словами. `money` — назвали трату или бюджет: их подтверждают в приложении.
    case note(String, money: Bool)

    static func read(_ raw: String, context: AssistantContext, now: Date = Date(), calendar: Calendar = .current) -> NikaPocket? {
        let said = clean(raw)
        guard !said.isEmpty else { return nil }
        var context = context
        context.deeds = true
        // «Купить два мешка клея» — в список покупок: здесь надиктовали напоминание себе, а не задачу бригаде.
        if let what = shopping(said, now, calendar), let buy = AssistantParser.parse("Добавь в закупку " + what, context: context, now: now, calendar: calendar).steps.first?.deed, case .buy = buy {
            return .deed(buy)
        }
        let plan = AssistantParser.parse(said, context: context, now: now, calendar: calendar)
        if plan.steps.count == 1, plan.confidence >= 0.5, let step = plan.steps.first {
            if let deed = step.deed, adds(deed) { return .deed(deed) }
            switch step.command {
            case .task(let text) where step.deed == nil: return .deed(.task(text, when: nil, who: nil))
            case .note(let text): return .note(text, money: false)
            case .spend, .budget: return .note(said, money: true)
            default: break
            }
        }
        return .note(said, money: false)
    }

    private static func adds(_ deed: NikaDeed) -> Bool {
        switch deed {
        case .task, .buy, .remark, .work: return true
        case .move, .mark, .like, .reach, .photo, .recall: return false
        }
    }

    /// «Купить ещё…», «докупить…» → что именно; со сроком («купить завтра») — это задача.
    private static func shopping(_ said: String, _ now: Date, _ calendar: Calendar) -> String? {
        let text = said.lowercased()
        guard let lead = ["купить ещё ", "купить еще ", "купить ", "докупить "].first(where: text.hasPrefix), NikaWhen.find(in: said, now: now, calendar: calendar) == nil else { return nil }
        return String(said.dropFirst(lead.count))
    }

    /// «Запиши: купить клей», «Ника, запиши что…» — сами слова просьбы не записываем.
    private static func clean(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for lead in ["ника", "запиши", "запишите", "запомни", "добавь запись", "write down", "note", "anota", "记下", "记录"] {
            guard text.lowercased().hasPrefix(lead) else { continue }
            let rest = text.dropFirst(lead.count)
            // «Записка мастеру», «note» внутри слова — не просьба.
            guard let next = rest.first, !next.isLetter || lead.unicodeScalars.contains(where: { $0.value > 0x3000 }) else { continue }
            text = rest.trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;—–-"))
        }
        if text.lowercased().hasPrefix("что ") { text = String(text.dropFirst(4)) }
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}
