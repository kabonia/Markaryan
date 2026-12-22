import Foundation

// MARK: - «Отправить»: что уйдёт
// Один лист на всё приложение. Кому — `SendRecipient`; здесь — файлы, что отмечено сразу, почему плитка серая и какими
// словами сказано, что уйдёт. Ход сборки — `SendRunner`. Чистая логика, проверяется тестами на Linux (Tests/SendKit).

/// Что отправляем. `rawValue` — прежние ключи листа отправки и новые.
enum SendFormat: String, CaseIterable, Identifiable, Codable, Hashable {
    case drawings, smeta, act, csv, picture, model, kit, report
    case dxf, ifc, glb, obj, stl

    var id: String { rawValue }

    /// Плитки листа. «Всё одним файлом» — когда есть смета по документам: без неё такой файл и есть «Смета PDF».
    static func everyday(_ context: SendContext) -> [SendFormat] {
        [.drawings, .smeta, .act, .csv, .picture, .model, .report] + (context.docEstimate ? [.kit] : [])
    }

    /// Под «Для программ»: чертёжные программы и 3D.
    static let programs: [SendFormat] = [.dxf, .ifc, .glb, .obj, .stl]

    /// Обычное название первым, формат — вторым (ключ каталога строк).
    var title: String {
        switch self {
        case .drawings: return "Чертежи PDF"
        case .smeta: return "Смета PDF"
        case .act: return "Акт скрытых работ PDF"
        case .csv: return "Таблица для Excel"
        case .picture: return "План картинкой"
        case .model: return "3D‑модель"
        case .kit: return "Всё одним файлом"
        case .report: return "Отчёт сообщением"
        case .dxf: return "Чертёж для проектировщика (DXF)"
        case .ifc: return "Модель для архитектора (IFC)"
        case .glb: return "3D‑модель для программ (GLB)"
        case .obj: return "3D‑модель для SketchUp (OBJ)"
        case .stl: return "Макет для 3D‑печати (STL)"
        }
    }

    /// Что внутри и чем открыть (ключ каталога строк).
    func note(_ context: SendContext) -> String {
        switch self {
        case .drawings: return "листы с размерами — посмотреть, распечатать, отдать мастеру"
        case .smeta: return context.docEstimate ? "работы и материалы по документам" : "комнаты, материалы и этапы одним файлом"
        case .act: return "фото труб и проводов до закрытия стен"
        case .csv: return "смета таблицей, с ценами"
        case .picture: return "план сверху с размерами"
        case .model: return "откроется на iPhone, iPad и Mac"
        case .kit: return "картинки, планы, материалы и этапы одним PDF"
        case .report: return "что готово и что дальше — текстом"
        case .dxf: return "откроется в чертёжной программе, на iPhone — нет"
        case .ifc: return "стены, окна, двери, помещения — для ArchiCAD и Revit"
        case .glb: return "Blender, сайты, Android"
        case .obj: return "SketchUp, ArchiCAD и другие"
        case .stl: return "напечатать макет на 3D‑принтере"
        }
    }

    /// Метка на строке документа.
    var badge: String {
        switch self {
        case .drawings, .smeta, .act, .kit: return "PDF"
        case .csv: return "CSV"
        case .picture: return "JPG"
        case .model: return "3D"
        case .report: return ""
        case .dxf, .ifc, .glb, .obj, .stl: return rawValue.uppercased()
        }
    }

    var symbol: String {
        switch self {
        case .drawings: return "doc.text"
        case .smeta: return "rublesign.circle"
        case .act: return "checkmark.seal"
        case .csv: return "tablecells"
        case .picture: return "photo"
        case .model: return "cube"
        case .kit: return "doc.richtext"
        case .report: return "text.bubble"
        case .dxf: return "pencil.and.ruler"
        case .ifc: return "building.2"
        case .glb, .obj: return "cube.transparent"
        case .stl: return "printer"
        }
    }

    /// Файл рисуется по комнатам — без них его нет.
    var needsRooms: Bool {
        switch self {
        case .drawings, .picture, .model, .dxf, .ifc, .glb, .obj, .stl: return true
        case .smeta, .act, .csv, .kit, .report: return false
        }
    }

    /// Что происходит, пока файл собирается (ключ каталога строк).
    var working: String {
        switch self {
        case .drawings: return "Готовим чертежи…"
        case .smeta: return "Готовим смету…"
        case .act: return "Готовим акт…"
        case .csv: return "Готовим таблицу…"
        case .picture: return "Рисуем план…"
        case .model, .glb, .obj, .stl: return "Готовим 3D‑модель…"
        case .kit: return "Собираем всё в один файл…"
        case .report: return "Пишем отчёт…"
        case .dxf: return "Готовим файл DXF…"
        case .ifc: return "Готовим файл IFC…"
        }
    }
}

/// Откуда открыли «Отправить»: из планов и комнаты ждут чертежи, из сметы — смету.
enum SendPlace: Hashable {
    case object, plan, room, networks, estimate, hiddenWorks
    /// Конкретный документ: из «Документов» или из паспорта объекта (отчёт).
    case document(SendFormat)
}

/// Что есть в выбранном — в комнате, на этаже или во всём объекте.
struct SendContext: Equatable {
    var rooms = 0
    /// Фото труб и проводов до закрытия стен.
    var hiddenPhotos = 0
    /// Смета по документам, привязанная к объекту.
    var docEstimate = false
    /// Статьи бюджета с суммой.
    var budgetLines = 0

    var hasPrices: Bool { docEstimate || budgetLines > 0 }
}

/// «Что отправить»: весь объект, этаж или комната.
enum SendScope: Hashable {
    case all, level(Int), room(UUID)

    /// Выбор вверху листа: этажи — когда их больше одного, комната — когда открыли из неё. Выбирать не из чего — пусто.
    static func options(levels: [Int], room: UUID?) -> [SendScope] {
        let storeys = Set(levels).sorted()
        let list = (room.map { [.room($0)] } ?? []) + [.all] + (storeys.count > 1 ? storeys.map(SendScope.level) : [])
        return list.count > 1 ? list : []
    }

    /// Подпись: «Весь объект», «2 этаж», имя комнаты. Уже переведено.
    func title(room: String) -> String {
        switch self {
        case .all: return ScreenText.tr("Весь объект")
        case .level(let index): return ScreenText.fill("%@ этаж", String(index + 1))
        case .room: return room
        }
    }

    func includes(room id: UUID, level: Int) -> Bool {
        switch self {
        case .all: return true
        case .level(let index): return index == level
        case .room(let own): return own == id
        }
    }
}

enum SendKit {
    // MARK: Что отмечено сразу

    /// Набор файлов по умолчанию — одна функция на все входы. Файл, который этому человеку не отправить или которого ещё
    /// нет, не отмечается.
    static func defaults(for recipient: SendRecipient, from place: SendPlace = .object, in context: SendContext) -> Set<SendFormat> {
        let wanted: Set<SendFormat>
        switch place {
        case .plan, .room, .networks: wanted = [.drawings]
        case .estimate: wanted = [.smeta]
        case .hiddenWorks: wanted = [.act]
        case .document(let format): wanted = [format]
        case .object:
            switch recipient {
            case .master, .contractor, .client: wanted = [.drawings, .smeta]
            case .electrician, .plumber, .tiler, .heating, .furniture, .approval: wanted = [.drawings]
            case .designer: wanted = [.drawings, .dxf]
            case .architect: wanted = [.drawings, .dxf, .ifc]
            case .me: wanted = [.drawings, .smeta, .act]
            }
        }
        return wanted.filter { problem($0, for: recipient, in: context) == nil }
    }

    /// Кого подставить сразу. Обычно — никого: сначала вопрос «Кому», иначе цены уходят случайно. Исключение — таблица
    /// с ценами из «Документов»: она только себе.
    static func recipient(from place: SendPlace) -> SendRecipient? {
        place == .document(.csv) ? .me : nil
    }

    /// Почему плитка серая (ключ каталога строк); nil — файл можно отметить.
    static func problem(_ format: SendFormat, for recipient: SendRecipient, in context: SendContext) -> String? {
        if format.needsRooms { return context.rooms == 0 ? "появится, когда будет хотя бы одна комната" : nil }
        switch format {
        case .csv:
            switch recipient.money {
            case .none, .payments: return "там цены — только себе"
            case .prices: return context.docEstimate ? nil : "появится, когда будет смета по документам"
            case .all: return context.hasPrices ? nil : "появится, когда будет смета"
            }
        case .act:
            return context.hiddenPhotos == 0 ? "появится, когда снимете трубы и провода до закрытия стен" : nil
        default:
            return context.rooms == 0 && !context.hasPrices ? "появится, когда будет комната или смета" : nil
        }
    }

    /// Сменили «Кому»: если набор не трогали руками — новый набор по умолчанию; трогали — остаётся своё, кроме того, что
    /// новому человеку не отправить.
    static func picks(_ picked: Set<SendFormat>, from old: SendRecipient?, to new: SendRecipient, place: SendPlace, in context: SendContext) -> Set<SendFormat> {
        guard let old, picked != defaults(for: old, from: place, in: context) else { return defaults(for: new, from: place, in: context) }
        let kept = picked.filter { problem($0, for: new, in: context) == nil }
        return kept.isEmpty ? defaults(for: new, from: place, in: context) : kept
    }

    // MARK: Слова

    /// «Чертежи и смета без цен» — что уйдёт, строкой над кнопкой. Уже переведено; ничего не отмечено — nil.
    static func summary(_ picked: Set<SendFormat>, for recipient: SendRecipient, in context: SendContext) -> String? {
        let parts = SendFormat.allCases.filter(picked.contains).map { phrase($0, for: recipient, in: context) }
        return parts.isEmpty ? nil : ScreenText.sentence(ScreenText.list(parts))
    }

    /// Файл внутри фразы: «чертежи по электрике», «смета без цен». Уже переведено.
    static func phrase(_ format: SendFormat, for recipient: SendRecipient, in context: SendContext) -> String {
        let key: String
        switch format {
        case .drawings:
            switch recipient {
            case .electrician: key = "чертежи по электрике"
            case .plumber: key = "чертежи по воде и канализации"
            case .heating: key = "чертежи по отоплению и вентиляции"
            case .tiler: key = "раскладка плитки и развёртки стен"
            case .furniture: key = "чертежи кухни и ниш"
            case .client: key = "дизайн‑проект"
            case .approval: key = "чертежи для согласования"
            case .me, .master, .contractor, .designer, .architect: key = "чертежи"
            }
        case .smeta:
            switch recipient.money {
            case .all: key = context.docEstimate ? "смета с ценами" : "смета с бюджетом и тратами"
            case .prices: key = context.docEstimate ? "смета с ценами" : "смета без цен"
            case .payments, .none: key = "смета без цен"
            }
        case .act: key = "акт скрытых работ"
        case .csv: key = "таблица с ценами"
        case .picture: key = "план картинкой"
        case .model: key = "3D‑модель"
        case .kit: key = recipient.money == .all ? "всё об объекте с бюджетом" : "всё об объекте без бюджета"
        case .report: key = recipient.money == .all ? "отчёт с бюджетом" : "отчёт без бюджета"
        case .dxf: key = "чертёж в DXF"
        case .ifc: key = "модель в IFC"
        case .glb: key = "3D‑модель для программ"
        case .obj: key = "3D‑модель в OBJ"
        case .stl: key = "макет для 3D‑печати"
        }
        return ScreenText.tr(key)
    }

    /// Сообщение, с которым уходят файлы: «Иван, здравствуйте! По объекту «Квартира на Лесной»: чертежи по электрике.
    /// Проводка и трубы — расчётные…». Уже переведено; себе — без сообщения.
    static func message(_ picked: Set<SendFormat>, for recipient: SendRecipient, name: String = "", object: String, in context: SendContext) -> String? {
        guard recipient != .me, !picked.isEmpty else { return nil }
        let person = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let hello = person.isEmpty ? ScreenText.tr("Здравствуйте!") : ScreenText.fill("%@, здравствуйте!", person)
        let what = ScreenText.list(SendFormat.allCases.filter(picked.contains).map { phrase($0, for: recipient, in: context) })
        var text = hello + " " + ScreenText.fill("По объекту «%@»: %@.", object, what)
        if picked.contains(.drawings) && recipient.getsNetworks {
            text += " " + ScreenText.tr("Проводка и трубы на листах — расчёт приложения: проверьте места и размеры на объекте.")
        }
        return text
    }
}

// MARK: - Ссылкой вместо файлов

/// Ссылка открывается в браузере без приложения и живёт 30 дней.
enum SendLink: String, CaseIterable, Identifiable {
    /// 3D‑модель: покрутить и поставить у себя в комнате.
    case model
    /// Страница объекта: размеры, материалы, этапы и задачи.
    case page

    var id: String { rawValue }

    /// Ключ каталога строк.
    var title: String {
        switch self {
        case .model: return "Ссылка на 3D"
        case .page: return "Страница объекта"
        }
    }

    /// Что откроется (ключ каталога строк): платежи по договору видят только те, кто его подписал.
    func note(for recipient: SendRecipient) -> String {
        guard self == .page else { return "модель откроется в браузере, 30 дней" }
        switch recipient.money {
        case .prices, .payments: return "размеры, материалы, этапы и платежи по договору — в браузере, 30 дней"
        case .all, .none: return "размеры, материалы и этапы без цен — в браузере, 30 дней"
        }
    }

    var symbol: String { self == .model ? "cube.transparent" : "link" }

    /// Что в модели, если она не всего объекта: «только Кухня» — пока общую модель не собрать. Уже переведено.
    static func only(_ room: String) -> String { ScreenText.fill("только %@", room) }

    /// Почему недоступна (ключ каталога строк); nil — можно.
    func problem(in context: SendContext) -> String? { context.rooms == 0 ? "появится, когда будет хотя бы одна комната" : nil }

    /// Чья страница: бюджет и сметы в неё не попадают никогда — ссылку легко переслать дальше. `own` — комплект этого
    /// человека (`SendPerson.kit`): исполнителю — только его задачи.
    static func page(for own: KitAudience) -> KitAudience { own == .owner ? .master : own }
}

// MARK: - «Для программ (CAD)»

/// Строки экрана «Для программ» и раздела в конце «Отправить». Бесплатное — первым; у платного цена — на строке, а после
/// оплаты вместо неё «готовится» и «готов · открыть» (`CADJobBook`).
enum ProgramFile: String, CaseIterable, Identifiable {
    case dxf, ifc, ifcFull, step, model, canopy

    var id: String { rawValue }

    /// Ключ каталога строк.
    var title: String {
        switch self {
        case .dxf: return SendFormat.dxf.title
        case .ifc: return SendFormat.ifc.title
        case .ifcFull: return "То же с мебелью и сантехникой"
        case .step: return "Для цеха и станков (STEP)"
        case .model: return "3D‑модель"
        case .canopy: return "Навес с раскроем"
        }
    }

    /// Ключ каталога строк.
    var note: String {
        switch self {
        case .dxf: return "откроется в чертёжной программе, на iPhone — нет"
        case .ifc: return "стены, окна, двери, помещения — для ArchiCAD и Revit"
        case .ifcFull: return "полная модель IFC для проектировщика"
        case .step: return "точная 3D‑форма помещения — заказать мебель по размеру"
        case .model: return "для iPhone, Blender, SketchUp и 3D‑печати"
        case .canopy: return "металлокаркас: стойки, фермы и раскрой по хлыстам"
        }
    }

    var symbol: String {
        switch self {
        case .dxf: return "pencil.and.ruler"
        case .ifc, .ifcFull: return "building.2"
        case .step: return "gearshape"
        case .model: return "cube"
        case .canopy: return "tent"
        }
    }

    /// Собирает сервер за кредиты: формат задачи (`CADExport.Format`), по нему же строка ищет готовый файл.
    var server: String? {
        switch self {
        case .ifcFull, .canopy: return "ifc"
        case .step: return "step"
        case .dxf, .ifc, .model: return nil
        }
    }

    /// Файлы внутри строки «3D‑модель»: для iPhone, для программ, для печати.
    static let models: [SendFormat] = [.model, .glb, .obj, .stl]

    /// Навес не из комнат: он доступен всегда.
    func problem(in context: SendContext) -> String? {
        self != .canopy && context.rooms == 0 ? "появится, когда будет хотя бы одна комната" : nil
    }
}
