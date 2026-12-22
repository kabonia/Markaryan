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
        /// Подписанный акт приёмки или новая приёмка.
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
    }

    let open: Open
    /// Название: своё у сметы и акта, у остальных — ключ каталога строк (экран переводит через `.tr`).
    let title: String
    let note: String
    /// Метка формата; пусто — значок `symbol`.
    var badge = ""
    let symbol: String
    /// Почему недоступен (ключ каталога строк).
    var problem: String? = nil

    var id: Open { open }
}

enum ObjectDocs {
    enum Section: String, CaseIterable, Identifiable {
        case drawings, estimates, acts, contract, proposals, programs

        var id: String { rawValue }

        /// Ключ каталога строк.
        var title: String {
            switch self {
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

    struct Input {
        var context = SendContext()
        /// Сметы по документам, свежие первыми.
        var estimates: [Item<String>] = []
        /// Подписанные акты приёмки комнат.
        var acts: [Item<UUID>] = []
        /// Договоры с мастерами, свежие первыми.
        var contracts: [Item<UUID>] = []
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
        case .drawings:
            return [file(.drawings, .drawings, title: "Чертежи", note: "планы, развёртки, электрика и трубы — посмотреть и отправить")]
        case .estimates:
            let ready = input.estimates.map { ObjectDoc(open: .estimate($0.id), title: $0.title, note: $0.note, badge: "PDF", symbol: "doc.text") }
            return ready + [file(.smeta, .preview(.smeta), title: "Смета", note: input.context.docEstimate ? "по документам — посмотреть и отправить" : "комнаты, материалы и бюджет — посмотреть и отправить"),
                            file(.csv, .send(.csv), note: "смета таблицей, с ценами — только себе"),
                            ObjectDoc(open: .newEstimate, title: "Смета по документам", note: "загрузите чертежи или задание — ИИ посчитает объёмы и цены", symbol: "doc.on.doc"),
                            ObjectDoc(open: .quoteCheck, title: "Проверить смету мастера", note: "по фото или PDF", symbol: "doc.text.magnifyingglass")]
        case .acts:
            let signed = input.acts.map { ObjectDoc(open: .act($0.id), title: $0.title, note: $0.note, badge: "PDF", symbol: "checkmark.shield") }
            return signed + [ObjectDoc(open: .acceptance, title: "Акт приёмки", note: "проверка по строительным нормам и подпись", symbol: "checkmark.shield"),
                             file(.act, .preview(.act), title: "Акт скрытых работ")]
        case .contract:
            return input.contracts.map { ObjectDoc(open: .contract($0.id), title: $0.title, note: $0.note, badge: "PDF", symbol: "signature") }
                + [ObjectDoc(open: .contracts, title: "Договор с мастером", note: "работы, цена, сроки и платежи — на бумаге", symbol: "doc.badge.plus"),
                   ObjectDoc(open: .payments, title: "Платежи по договору", note: "этапы, суммы и сроки", symbol: "banknote")]
        case .proposals:
            return input.proposals.map { ObjectDoc(open: .proposal($0.id), title: $0.title, note: $0.note, badge: "PDF", symbol: "doc.richtext") }
                + input.presentations.map { ObjectDoc(open: .presentation($0.id), title: $0.title, note: $0.note, badge: "PDF", symbol: "photo.on.rectangle") }
                + [ObjectDoc(open: .newProposal, title: "Предложение заказчику", note: "смета с вашими реквизитами", symbol: "doc.badge.plus")]
        case .programs:
            return [file(.dxf, .send(.dxf), title: "Чертёж для проектировщика"),
                    ObjectDoc(open: .programs, title: "Модели и другие форматы", note: "IFC, STEP и 3D‑модель", symbol: "cube")]
        }
    }

    /// Экран целиком: разделы со строками.
    static func sections(_ input: Input) -> [(section: Section, rows: [ObjectDoc])] {
        Section.allCases.map { ($0, rows($0, input)) }
    }
}
