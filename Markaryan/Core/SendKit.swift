import Foundation

// MARK: - «Отправить»: что уйдёт
// Один лист на всё приложение. Кому — `SendRecipient`; здесь — файлы, что отмечено сразу, почему плитка серая и какими
// словами сказано, что уйдёт. Ход сборки — `SendRunner`. Чистая логика, проверяется тестами на Linux (Tests/SendKit).

/// Что отправляем. `rawValue` — прежние ключи листа отправки и новые.
enum SendFormat: String, CaseIterable, Identifiable, Codable, Hashable {
    case drawings, smeta, act, csv, picture, renders, model, kit, report
    case dxf, ifc, glb, obj, stl

    var id: String { rawValue }

    /// Плитки листа. «Всё одним файлом» — когда есть смета по документам: без неё такой файл и есть «Смета PDF».
    /// Близкому — посмотреть: рендеры первыми, а смета или акт — только если лист открыли ради них.
    static func everyday(_ context: SendContext, for recipient: SendRecipient = .me, from place: SendPlace = .object) -> [SendFormat] {
        let usual: [SendFormat] = recipient == .family ? [.renders, .picture, .model, .drawings, .report]
            : [.drawings, .smeta, .act, .csv, .picture, .renders, .model, .report] + (context.docEstimate ? [.kit] : [])
        let asked = SendKit.wanted(for: recipient, from: place).subtracting(usual + programs)
        return usual + allCases.filter(asked.contains)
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
        case .renders: return "Рендеры"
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

    /// Собирается только по всему объекту — выбрали комнату или этаж, а смета и отчёт всё равно общие.
    var wholeObject: Bool {
        switch self {
        case .smeta, .csv, .kit, .report: return true
        case .drawings, .act, .picture, .renders, .model, .dxf, .ifc, .glb, .obj, .stl: return false
        }
    }

    /// Что внутри и чем открыть (ключ каталога строк).
    func note(_ context: SendContext) -> String {
        if wholeObject && context.part { return "по всему объекту, а не только по выбранному" }
        switch self {
        case .drawings: return "листы с размерами — посмотреть, распечатать, отдать мастеру"
        case .smeta: return context.docEstimate ? "работы и материалы по документам" : "комнаты, материалы и этапы одним файлом"
        case .act: return "фото труб и проводов до закрытия стен"
        case .csv: return "смета таблицей, с ценами"
        case .picture: return "план сверху с размерами"
        case .renders: return context.renders > SendKit.maxRenders ? "последние десять картинок, похожих на фото" : "картинки, похожие на фото"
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
        case .picture, .renders: return "JPG"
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
        case .renders: return "photo.stack"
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
        case .smeta, .act, .csv, .renders, .kit, .report: return false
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
        case .renders: return "Готовим рендеры…"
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
    /// Рендеры выбранного и прогулки с кадрами ИИ; прогулок нет — ссылка покажет виды из 3D (`SendLink.walk`).
    var renders = 0
    var walks = 0
    /// Есть интернет: ссылки и модели IFC и STEP делает сервер.
    var online = true
    /// Выбраны комната или этаж, а не всё: смета и отчёт всё равно по всему объекту — об этом говорим.
    var part = false
    /// На плане есть сантехника (`SendKit.plumbing`): без неё у сантехника нет ни одного листа.
    var plumbing = true

    var hasPrices: Bool { docEstimate || budgetLines > 0 }
}

/// «Что отправить»: вся квартира, этаж или комната.
enum SendScope: Hashable {
    case all, level(Int), room(UUID)

    /// Выбор вверху листа: этажи — когда их больше одного, комната — когда открыли из неё. Выбирать не из чего — пусто.
    static func options(levels: [Int], room: UUID?) -> [SendScope] {
        let storeys = Set(levels).sorted()
        let list = (room.map { [.room($0)] } ?? []) + [.all] + (storeys.count > 1 ? storeys.map(SendScope.level) : [])
        return list.count > 1 ? list : []
    }

    /// Подпись: «Вся квартира» или «Весь дом», «2 этаж», имя комнаты. Уже переведено.
    func title(_ kind: ProjectKind, room: String) -> String {
        switch self {
        case .all: return ScreenText.tr(kind.wholeTitle)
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
    /// нет, не отмечается; рендеров ещё нет — близкому план картинкой.
    static func defaults(for recipient: SendRecipient, from place: SendPlace = .object, in context: SendContext) -> Set<SendFormat> {
        let wanted = wanted(for: recipient, from: place)
        let ready = wanted.filter { problem($0, for: recipient, in: context) == nil }
        return ready.isEmpty && wanted == [.renders] && problem(.picture, for: recipient, in: context) == nil ? [.picture] : ready
    }

    /// За чем пришли: из планов — чертежи, из сметы — смета, а с «Дома» — по человеку. Близкому и из комнаты — рендеры.
    fileprivate static func wanted(for recipient: SendRecipient, from place: SendPlace) -> Set<SendFormat> {
        switch place {
        case .plan, .room, .networks: return recipient == .family && place != .networks ? [.renders] : [.drawings]
        case .estimate: return [.smeta]
        case .hiddenWorks: return [.act]
        case .document(let format): return [format]
        case .object:
            switch recipient {
            case .family: return [.renders]
            case .master, .contractor, .client: return [.drawings, .smeta]
            case .electrician, .plumber, .tiler, .heating, .furniture, .approval: return [.drawings]
            case .designer: return [.drawings, .dxf]
            case .architect: return [.drawings, .dxf, .ifc]
            case .me: return [.drawings, .smeta, .act]
            }
        }
    }

    /// Кого подставить сразу. Обычно — никого: сначала вопрос «Кому», иначе цены уходят случайно. Исключение — таблица
    /// с ценами из «Документов»: она только себе.
    static func recipient(from place: SendPlace) -> SendRecipient? {
        place == .document(.csv) ? .me : nil
    }

    /// Почему плитка серая (ключ каталога строк); nil — файл можно отметить.
    static func problem(_ format: SendFormat, for recipient: SendRecipient, in context: SendContext) -> String? {
        if format.needsRooms && context.rooms == 0 { return "появится, когда будет хотя бы одна комната" }
        switch format {
        case .drawings:
            return recipient.drawings == .plumber && !context.plumbing ? "появится, когда на плане будет сантехника: сделайте дизайн санузла" : nil
        case .smeta:
            // Без сметы по документам это комплект объекта; без комнат в нём один бюджет, а он — только себе.
            let filled = context.docEstimate || context.rooms > 0 || (recipient.money == .all && context.hasPrices)
            return filled ? nil : "появится, когда будет комната или смета"
        case .renders:
            return context.renders == 0 ? "появится, когда сделаете первый рендер" : nil
        case .csv:
            switch recipient.money {
            case .none, .payments: return "там цены — только себе"
            case .prices: return context.docEstimate ? nil : "появится, когда будет смета по документам"
            case .all: return context.hasPrices ? nil : "появится, когда в смете будут цены"
            }
        case .act:
            return context.hiddenPhotos == 0 ? "появится, когда снимете трубы и провода до закрытия стен" : nil
        case .kit, .report:
            return context.rooms == 0 && !context.hasPrices ? "появится, когда будет комната или смета" : nil
        case .picture, .model, .dxf, .ifc, .glb, .obj, .stl:
            return nil
        }
    }

    /// Есть ли на планах сантехника: листы воды и канализации рисуются от приборов дизайна.
    static func plumbing(_ plans: [FloorPlan]) -> Bool {
        plans.contains { plan in
            let design = plan.proposals.last
            return !MEPPlumbing.fixtures(design?.furniture ?? [], room: RoomKind.detect(plan: plan, proposal: design)).isEmpty
        }
    }

    /// Больше картинок сразу не отправляем: письмо не уйдёт, а в мессенджере их не досмотрят. Берём последние.
    static let maxRenders = 10

    /// Сменили «Кому»: если набор не трогали руками — новый набор по умолчанию; трогали — остаётся своё, кроме того, что
    /// новому человеку не отправить или чего нет среди его плиток.
    static func picks(_ picked: Set<SendFormat>, from old: SendRecipient?, to new: SendRecipient, place: SendPlace, in context: SendContext) -> Set<SendFormat> {
        guard let old, picked != defaults(for: old, from: place, in: context) else { return defaults(for: new, from: place, in: context) }
        let shown = Set(SendFormat.everyday(context, for: new, from: place) + SendFormat.programs)
        let kept = picked.filter { shown.contains($0) && problem($0, for: new, in: context) == nil }
        return kept.isEmpty ? defaults(for: new, from: place, in: context) : kept
    }

    /// Какие ссылки отмечены сразу: близкому — прогулка. Рендеров ещё нет — рядом с ней план картинкой.
    static func links(for recipient: SendRecipient, from place: SendPlace = .object, in context: SendContext) -> Set<SendLink> {
        wanted(for: recipient, from: place) == [.renders] && recipient == .family && SendLink.walk.problem(in: context) == nil ? [.walk] : []
    }

    /// Чьи листы уйдут. Открыли из «Электрики и труб», а в наборе этого человека их нет (заказчик, плиточник) — листы для
    /// стройки: в них есть и проводка, и трубы.
    static func sheets(for recipient: SendRecipient, from place: SendPlace = .object) -> DrawingAudience {
        place == .networks && !networks(in: recipient.drawings) ? .foreman : recipient.drawings
    }

    private static func networks(in audience: DrawingAudience) -> Bool { !audience.sections.isDisjoint(with: [.electric, .water, .heating]) }

    // MARK: Слова

    /// «Чертежи и смета без цен» — что уйдёт, строкой над кнопкой. Уже переведено; ничего не отмечено — nil.
    static func summary(_ picked: Set<SendFormat>, links: Set<SendLink> = [], for recipient: SendRecipient, from place: SendPlace = .object,
                        in context: SendContext) -> String? {
        contents(picked, links: links, for: recipient, from: place, in: context).map(ScreenText.sentence)
    }

    /// «рендеры и ссылка на прогулку» — файлы, потом ссылки.
    private static func contents(_ picked: Set<SendFormat>, links: Set<SendLink>, for recipient: SendRecipient, from place: SendPlace, in context: SendContext) -> String? {
        let parts = SendFormat.allCases.filter(picked.contains).map { phrase($0, for: recipient, from: place, in: context) }
            + SendLink.allCases.filter(links.contains).map { ScreenText.tr($0.phrase) }
        return parts.isEmpty ? nil : ScreenText.list(parts)
    }

    /// Файл внутри фразы: «чертежи по электрике», «смета без цен (по всему объекту)». Уже переведено.
    static func phrase(_ format: SendFormat, for recipient: SendRecipient, from place: SendPlace = .object, in context: SendContext) -> String {
        let text = ScreenText.tr(words(format, for: recipient, from: place, in: context))
        // «Всё об объекте» и так говорит, о чём файл.
        return context.part && format.wholeObject && format != .kit ? ScreenText.fill("%@ (по всему объекту)", text) : text
    }

    private static func words(_ format: SendFormat, for recipient: SendRecipient, from place: SendPlace, in context: SendContext) -> String {
        let key: String
        switch format {
        case .drawings:
            switch sheets(for: recipient, from: place) {
            case .electrician: key = "чертежи по электрике"
            case .plumber: key = "чертежи по воде и канализации"
            case .hvac: key = "чертежи по отоплению и вентиляции"
            case .tiler: key = "раскладка плитки и развёртки стен"
            case .furniture: key = "чертежи кухни и ниш"
            case .client: key = "дизайн‑проект"
            case .permit: key = "чертежи для согласования"
            case .full, .foreman, .cad: key = "чертежи"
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
        case .renders: key = "рендеры"
        case .model: key = "3D‑модель"
        case .kit: key = recipient.money == .all ? "всё об объекте с бюджетом" : "всё об объекте без бюджета"
        case .report: key = recipient.money == .all ? "отчёт с бюджетом" : "отчёт без бюджета"
        case .dxf: key = "чертёж в DXF"
        case .ifc: key = "модель в IFC"
        case .glb: key = "3D‑модель для программ"
        case .obj: key = "3D‑модель в OBJ"
        case .stl: key = "макет для 3D‑печати"
        }
        return key
    }

    /// Сообщение, с которым уходят файлы: «Иван, здравствуйте! По объекту «Квартира на Лесной»: чертежи по электрике.
    /// Проводка и трубы — расчётные…», ссылки — каждая своей строкой. Близкому — без «здравствуйте». Уже переведено; себе
    /// уходят одни ссылки, а без них сообщения нет.
    static func message(_ picked: Set<SendFormat>, links: [SendLink: URL] = [:], for recipient: SendRecipient, from place: SendPlace = .object, name: String = "",
                        object: String, in context: SendContext) -> String? {
        let addresses = SendLink.allCases.compactMap { link in links[link].map { ScreenText.tr(link.title) + ": " + $0.absoluteString } }
        guard recipient != .me else { return addresses.isEmpty ? nil : addresses.joined(separator: "\n") }
        guard let what = contents(picked, links: Set(links.keys), for: recipient, from: place, in: context) else { return nil }
        var text = recipient == .family ? ScreenText.fill("«%@»: %@.", object, what) : greeting(name) + " " + ScreenText.fill("По объекту «%@»: %@.", object, what)
        if picked.contains(.drawings) && networks(in: sheets(for: recipient, from: place)) {
            text += " " + ScreenText.tr("Проводка и трубы на листах — расчёт приложения: проверьте места и размеры на объекте.")
        }
        return ([text] + addresses).joined(separator: "\n")
    }

    private static func greeting(_ name: String) -> String {
        let person = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return person.isEmpty ? ScreenText.tr("Здравствуйте!") : ScreenText.fill("%@, здравствуйте!", person)
    }
}

// MARK: - Ссылкой вместо файлов

/// Ссылка открывается в браузере без приложения и живёт 30 дней, прогулка — 60.
enum SendLink: String, CaseIterable, Identifiable {
    /// Прогулка по комнатам: кадры друг за другом.
    case walk
    /// 3D‑модель: покрутить и поставить у себя в комнате.
    case model
    /// Страница объекта: размеры, материалы, этапы и задачи.
    case page

    var id: String { rawValue }

    /// Что предложить: близкому — посмотреть; заказчику, дизайнеру и себе — всё; мастерам — размеры и модель.
    static func offered(to recipient: SendRecipient) -> [SendLink] {
        switch recipient {
        case .family: return [.walk, .model]
        case .client, .designer, .architect, .me: return [.page, .model, .walk]
        case .master, .electrician, .plumber, .tiler, .heating, .furniture, .contractor, .approval: return [.page, .model]
        }
    }

    /// Ключ каталога строк.
    var title: String {
        switch self {
        case .walk: return "Прогулка"
        case .model: return "Ссылка на 3D"
        case .page: return "Страница объекта"
        }
    }

    /// Внутри фразы «что уйдёт» (ключ каталога строк).
    var phrase: String {
        switch self {
        case .walk: return "ссылка на прогулку"
        case .model: return "ссылка на 3D‑модель"
        case .page: return "ссылка на страницу объекта"
        }
    }

    /// Что откроется (ключ каталога строк): платежи по договору видят только те, кто его подписал, чужие работы и задачи — те, кто
    /// строит. Прогулку ИИ ещё не рисовали — показываем виды из 3D: кредиты за них не нужны.
    func note(for recipient: SendRecipient, in context: SendContext) -> String {
        switch self {
        case .walk: return context.walks == 0 ? "виды из 3D · бесплатно" : "пройти по комнатам в браузере, 60 дней"
        case .model: return "модель откроется в браузере, 30 дней"
        case .page:
            switch recipient.kit {
            case .client: return "размеры, материалы, этапы и платежи по договору — в браузере, 30 дней"
            case .contractor: return "размеры, работы, задачи и платежи по договору — в браузере, 30 дней"
            case .designer: return "размеры, материалы и этапы без цен — в браузере, 30 дней"
            case .owner, .master, .assignee: return "размеры, работы и задачи без цен — в браузере, 30 дней"
            }
        }
    }

    var symbol: String {
        switch self {
        case .walk: return "figure.walk"
        case .model: return "cube.transparent"
        case .page: return "link"
        }
    }

    /// Что в модели, если она не всего объекта: «только Кухня» — пока общую модель не собрать. Уже переведено.
    static func only(_ room: String) -> String { ScreenText.fill("только %@", room) }

    /// Почему недоступна (ключ каталога строк); nil — можно. Для прогулки хватает комнат: кадров ИИ нет — будут виды из 3D.
    func problem(in context: SendContext) -> String? {
        if context.rooms == 0 && (self != .walk || context.walks == 0) { return "появится, когда будет хотя бы одна комната" }
        return context.online ? nil : "нужен интернет"
    }

    /// Что сейчас происходит (ключ каталога строк).
    var working: String {
        switch self {
        case .walk: return "Готовим прогулку…"
        case .model: return "Готовим ссылку на 3D…"
        case .page: return "Готовим страницу объекта…"
        }
    }

    /// Чья страница: бюджет и сметы в неё не попадают никогда — ссылку легко переслать дальше. `own` — комплект этого
    /// человека (`SendPerson.kit`): исполнителю — только его задачи.
    static func page(for own: KitAudience) -> KitAudience { own == .owner ? .master : own }
}

// MARK: - «Для программ (CAD)»

/// Строки свёрнутого раздела в конце «Отправить» (он же — место «Для программ (CAD)»). Бесплатное — первым; у платного
/// цена — на строке, а после оплаты вместо неё «готовится» и «готов · открыть» (`CADJobBook`). Раскрой навеса — в расчёте
/// навеса: он не из комнат.
enum ProgramFile: String, CaseIterable, Identifiable {
    case dxf, ifc, ifcFull, step, model

    var id: String { rawValue }

    /// Ключ каталога строк.
    var title: String {
        switch self {
        case .dxf: return SendFormat.dxf.title
        case .ifc: return SendFormat.ifc.title
        case .ifcFull: return "То же с мебелью и сантехникой"
        case .step: return "Для цеха и станков (STEP)"
        case .model: return "3D‑модель"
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
        }
    }

    var symbol: String {
        switch self {
        case .dxf: return "pencil.and.ruler"
        case .ifc, .ifcFull: return "building.2"
        case .step: return "gearshape"
        case .model: return "cube"
        }
    }

    /// Собирает сервер за кредиты: формат задачи (`CADExport.Format`), по нему же строка ищет готовый файл.
    var server: String? {
        switch self {
        case .ifcFull: return "ifc"
        case .step: return "step"
        case .dxf, .ifc, .model: return nil
        }
    }

    /// Файлы внутри строки «3D‑модель»: для iPhone, для программ, для печати.
    static let models: [SendFormat] = [.model, .glb, .obj, .stl]

    /// Цена на строке (уже переведено). `credits` — что ответил сервер (`CADExport.quote`): 0 — бесплатно; nil — ещё не узнали.
    /// `count` — «15 кредитов» (`CreditsText.count`).
    func price(_ credits: Int?, count: (Int) -> String) -> String {
        guard server != nil else { return ScreenText.tr("бесплатно") }
        guard let credits else { return ScreenText.tr("цену покажем до оплаты") }
        return credits > 0 ? count(credits) : ScreenText.tr("бесплатно")
    }

    /// Почему строка серая (ключ каталога строк); nil — можно. `on` — сервер сейчас собирает такие файлы (`cadExport` в его возможностях).
    func problem(in context: SendContext, on: Bool = true) -> String? {
        if context.rooms == 0 { return "появится, когда будет хотя бы одна комната" }
        guard server != nil else { return nil }
        return on ? (context.online ? nil : "нужен интернет") : "временно не работает"
    }
}
