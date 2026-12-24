import Foundation

// MARK: - «Документы» объекта: один экран
// Чертежи, сметы, акты, договор, предложения — всё готовое и подписанное, по разделам. Строка открывает документ
// посмотреть, отправляют — кнопкой внутри: раньше «Чертежи» и «Смета» открывали форму отправки. Файлы, которые iPhone не
// покажет, — последними. Чистая логика, проверяется тестами на Linux (Tests/SendKit).

/// Строка экрана «Документы».
struct ObjectDoc: Identifiable, Hashable {
    /// Что сделать по нажатию.
    enum Open: Hashable {
        /// Просмотр листов.
        case drawings
        /// Собрать PDF и показать; «Отправить» — внутри просмотра.
        case preview(SendFormat)
        /// Посмотреть на iPhone нельзя — сразу «Отправить» с этим файлом.
        case send(SendFormat)
        /// Готовая смета по документам.
        case estimate(String)
        /// Загрузить чертежи или ТЗ — ИИ составит смету.
        case newEstimate
        case quoteCheck
        /// Акт приёмки: подписанный — посмотреть, с одной подписью — сразу на подпись. Или новая приёмка.
        case act(UUID)
        case acceptance
        /// Договор с мастером: готовый или новый.
        case contract(UUID)
        case contracts
        case payments
        /// Выданное предложение заказчику или новое.
        case proposal(UUID)
        case newProposal
        /// Презентация дизайна комнаты.
        case presentation(UUID)
        /// «Для программ (CAD)» — нижняя часть «Отправить».
        case programs
        /// Чертежи, смета, акты и фото скрытых работ — одним PDF.
        case whole
    }

    /// Чего ждёт бумага: вашей подписи или чужой.
    enum Waits: Hashable { case you, them }

    let open: Open
    /// Название: своё у сметы и акта, у остальных — ключ каталога строк (экран переводит через `.tr`).
    let title: String
    let note: String
    /// Метка формата; пусто — значок `symbol`.
    var badge = ""
    let symbol: String
    /// Почему недоступен (ключ каталога строк).
    var problem: String? = nil
    var waits: Waits? = nil

    var id: Open { open }
}

enum ObjectDocs {
    enum Section: String, CaseIterable, Identifiable {
        case waiting, drawings, estimates, acts, contract, proposals, programs

        var id: String { rawValue }

        /// Ключ каталога строк.
        var title: String {
            switch self {
            case .waiting: return "Ждут подписи"
            case .drawings: return "Чертежи"
            case .estimates: return "Сметы"
            case .acts: return "Акты"
            case .contract: return "Договор"
            case .proposals: return "Предложения и презентации"
            case .programs: return "Для программ (CAD)"
            }
        }
    }

    /// Готовый документ объекта: смета, акт, договор, предложение, презентация. Название и подпись — уже словами человека.
    struct Item<ID: Hashable> {
        var id: ID
        var title: String
        var note: String
    }

    /// Акт приёмки комнаты. Подписали не оба — он первый в списке: пока подписи нет, работа не принята.
    struct Act {
        enum State: Int { case waitsMaster, waitsOwner, refused, signed }

        var id: UUID
        /// Комната, словами человека.
        var title: String
        /// У подписанного — «принято 12 декабря» (уже переведено).
        var note: String
        var state: State

        /// Из записи приёмки: чьи подписи есть и не отказались ли принять; ни одной подписи — акта ещё нет.
        static func state(owner: Bool, master: Bool, refused: Bool) -> State? {
            if refused { return .refused }
            switch (owner, master) {
            case (true, true): return .signed
            case (true, false): return .waitsMaster
            case (false, true): return .waitsOwner
            case (false, false): return nil
            }
        }
    }

    struct Input {
        var context = SendContext()
        /// Сметы по документам, свежие первыми.
        var estimates: [Item<String>] = []
        /// Акты приёмки комнат, свежие первыми.
        var acts: [Act] = []
        /// Договоры с мастерами, свежие первыми (`store.contractDocs`).
        var contracts: [Item<UUID>] = []
        /// Какие из них отправили и ждут подписанными.
        var sentContracts: Set<UUID> = []
        /// Этапы оплаты уже записаны.
        var payments = false
        /// Предложения, которые выдали заказчику.
        var proposals: [Item<UUID>] = []
        /// Собранные презентации дизайна.
        var presentations: [Item<UUID>] = []
    }

    static func rows(_ section: Section, _ input: Input) -> [ObjectDoc] {
        /// Собственный файл приложения; недоступен — с причиной.
        func file(_ format: SendFormat, _ open: ObjectDoc.Open, title: String? = nil, note: String? = nil) -> ObjectDoc {
            ObjectDoc(open: open, title: title ?? format.title, note: note ?? format.note(input.context), badge: format.badge, symbol: format.symbol,
                      problem: SendKit.problem(format, for: .me, in: input.context))
        }
        switch section {
        case .waiting:
            // Сначала то, что решаете вы.
            let acts = input.acts.filter { $0.state == .waitsOwner } + input.acts.filter { $0.state == .waitsMaster }
            return acts.map { act in
                let yours = act.state == .waitsOwner
                return ObjectDoc(open: .act(act.id), title: act.title, note: yours ? "мастер уже подписал" : "ждёт подписи мастера", symbol: "signature", waits: yours ? .you : .them)
            } + input.contracts.filter { input.sentContracts.contains($0.id) }.map {
                ObjectDoc(open: .contract($0.id), title: $0.title, note: $0.note, symbol: "signature", waits: .them)
            }
        case .drawings:
            return [file(.drawings, .drawings, title: "Чертежи", note: "планы, развёртки, электрика и трубы — посмотреть и отправить")]
        case .estimates:
            let ready = input.estimates.map { ObjectDoc(open: .estimate($0.id), title: $0.title, note: $0.note, badge: "PDF", symbol: "doc.text") }
            return ready + [file(.smeta, .preview(.smeta), title: "Смета", note: input.context.docEstimate ? "по документам — посмотреть и отправить" : "комнаты, материалы и бюджет — посмотреть и отправить"),
                            file(.csv, .send(.csv), note: "смета таблицей, с ценами — только себе"),
                            ObjectDoc(open: .newEstimate, title: "Смета по документам", note: "загрузите чертежи или задание — ИИ посчитает объёмы и цены", symbol: "doc.on.doc"),
                            ObjectDoc(open: .quoteCheck, title: "Проверить смету мастера", note: "по фото или PDF", symbol: "doc.text.magnifyingglass")]
        case .acts:
            let done = input.acts.filter { $0.state == .refused } + input.acts.filter { $0.state == .signed }
            return done.map { act in
                ObjectDoc(open: .act(act.id), title: act.title, note: act.state == .refused ? "не принято" : act.note, badge: act.state == .signed ? "PDF" : "",
                          symbol: act.state == .refused ? "exclamationmark.shield" : "checkmark.shield")
            } + [ObjectDoc(open: .acceptance, title: "Принять работу", note: "проверить и подписать на этом телефоне", symbol: "checkmark.shield"),
                 file(.act, .preview(.act), title: "Акт скрытых работ")]
        case .contract:
            return input.contracts.filter { !input.sentContracts.contains($0.id) }.map { ObjectDoc(open: .contract($0.id), title: $0.title, note: $0.note, badge: "PDF", symbol: "signature") }
                + [ObjectDoc(open: .contracts, title: "Договор с мастером", note: "работы, цена, сроки и платежи — на бумаге", symbol: "doc.badge.plus")]
                // Договора ещё нет — и платить по нему нечего: одна понятная строка.
                + (input.contracts.isEmpty && !input.payments ? [] : [ObjectDoc(open: .payments, title: "Платежи по договору", note: "этапы, суммы и сроки", symbol: "banknote")])
        case .proposals:
            return input.proposals.map { ObjectDoc(open: .proposal($0.id), title: $0.title, note: $0.note, badge: "PDF", symbol: "doc.richtext") }
                + input.presentations.map { ObjectDoc(open: .presentation($0.id), title: $0.title, note: $0.note, badge: "PDF", symbol: "photo.on.rectangle") }
                + [ObjectDoc(open: .newProposal, title: "Предложение заказчику", note: "смета с вашими реквизитами", symbol: "doc.badge.plus")]
        case .programs:
            return [file(.dxf, .send(.dxf), title: "Чертёж для проектировщика"),
                    ObjectDoc(open: .programs, title: "Модели и другие форматы", note: "IFC, STEP и 3D‑модель", symbol: "cube")]
        }
    }

    /// Предложение — этого объекта? `source` — из какой сметы его сделали; у старых записей его нет — узнаём по названию
    /// сметы. Чужое на экран не попадёт: все выданные лежат в «Предложении заказчику».
    static func owns(source: String?, title: String, keys: Set<String>, titles: Set<String>) -> Bool {
        if let source { return keys.contains(source) }
        return !title.isEmpty && titles.contains(title)
    }

    /// Экран целиком: разделы со строками. Ждать нечего — раздела «Ждут подписи» нет.
    static func sections(_ input: Input) -> [(section: Section, rows: [ObjectDoc])] {
        Section.allCases.map { ($0, rows($0, input)) }.filter { !$0.rows.isEmpty }
    }

    /// «Всё одним файлом»: что в него войдёт сейчас; пусто — собирать нечего.
    static func whole(_ input: Input) -> [Part] {
        var parts: [Part] = []
        if input.context.rooms > 0 { parts.append(.drawings) }
        if SendKit.problem(.smeta, for: .me, in: input.context) == nil { parts.append(.estimate) }
        if input.acts.contains(where: { $0.state == .signed }) { parts.append(.acts) }
        if input.context.hiddenPhotos > 0 { parts.append(.hidden) }
        return parts
    }

    enum Part: Hashable {
        case drawings, estimate, acts, hidden

        /// Ключ каталога строк.
        var title: String {
            switch self {
            case .drawings: return "чертежи"
            case .estimate: return "смета"
            case .acts: return "акты"
            case .hidden: return "фото скрытых работ"
            }
        }
    }
}
