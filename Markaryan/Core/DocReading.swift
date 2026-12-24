import Foundation

// MARK: - «Как читать документ»: тип по имени и тексту, что читать и что пропустить, пометки в тексте, словарь.
// Без сети и без ИИ: работает на тексте PDF, Excel или Word, который уже извлёк экран загрузки.
// Тексты — русские ключи каталога строк; экран переводит их через `.tr`.

/// Текст для экрана: формат с `%@` и подстановки. Ядро не знает о переводе — экран вызывает `render(_:)` с `.tr`.
struct SmetaText: Hashable {
    var format: String
    var args: [String] = []
    init(_ format: String, _ args: String...) { self.format = format; self.args = args }
    /// Подставляет значения по порядку в формат, переведённый `translate`. Значения тоже проходят через `translate`:
    /// ключ каталога («Отделка», «заказчик») переводится, остальное (название, число, сумма) возвращается как есть.
    func render(_ translate: (String) -> String = { $0 }) -> String {
        var out = translate(format)
        for arg in args {
            guard let range = out.range(of: "%@") else { break }
            out.replaceSubrange(range, with: translate(arg))
        }
        return out
    }
}

enum SmetaMatch {
    /// Нижний регистр и «ё» → «е»: так пометки и названия сравниваются без разночтений.
    static func normalize(_ text: String) -> String { text.lowercased().replacingOccurrences(of: "ё", with: "е") }
    static func has(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
    static func count(_ text: String, _ pattern: String, limit: Int = 12) -> Int {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return 0 }
        let ns = text as NSString
        return min(limit, re.numberOfMatches(in: text, range: NSRange(location: 0, length: ns.length)))
    }
}

/// Тип документа — подробнее, чем `DocKind` (тот решает, как документ читает сервер).
enum DocReadingType: String, CaseIterable, Codable, Identifiable {
    case ar, kr, ov, vk, eom, design, estimate, scope, spec, finishes, contract, act, photo, other
    var id: String { rawValue }

    /// Короткая метка на плашке.
    var code: String {
        switch self {
        case .ar: return "АР"
        case .kr: return "КР"
        case .ov: return "ОВ"
        case .vk: return "ВК"
        case .eom: return "ЭОМ"
        case .design: return "ДП"
        case .estimate: return "Смета"
        case .scope: return "ВОР"
        case .spec: return "Спец."
        case .finishes: return "Отделка"
        case .contract: return "Договор"
        case .act: return "КС‑2"
        case .photo: return "Фото"
        case .other: return "Документ"
        }
    }

    var title: String {
        switch self {
        case .ar: return "Архитектурные решения"
        case .kr: return "Конструктивные решения (КЖ, КМ, КД)"
        case .ov: return "Отопление, вентиляция, кондиционирование"
        case .vk: return "Водопровод и канализация"
        case .eom: return "Электрооборудование и освещение"
        case .design: return "Дизайн‑проект"
        case .estimate: return "Смета (локальный сметный расчёт)"
        case .scope: return "Ведомость объёмов работ"
        case .spec: return "Спецификация оборудования и материалов"
        case .finishes: return "Ведомость отделки помещений"
        case .contract: return "Договор подряда или КП"
        case .act: return "Акт КС‑2 или справка КС‑3"
        case .photo: return "Фото или скан листа"
        case .other: return "Документ без явного типа"
        }
    }

    /// Как этот тип читает сервер сметы (`DocKind.rawValue`): ar, kr, tz, smeta, other.
    var serverKind: String {
        switch self {
        case .ar, .design, .finishes: return "ar"
        case .kr: return "kr"
        case .estimate, .scope, .spec, .act: return "smeta"
        case .contract: return "tz"
        case .ov, .vk, .eom, .photo, .other: return "other"
        }
    }
}

struct DocReadingGuide: Hashable {
    /// Что это за документ, одной фразой.
    var what: String
    /// Что читать обязательно — по важности.
    var read: [String]
    /// Что можно пропустить.
    var skip: [String]
    /// Типичные ловушки.
    var traps: [String]
    /// Что из документа идёт в смету.
    var toEstimate: [String]
}

/// Пометка, найденная в тексте: «давальческий», «или аналог», «по факту», «не входит», «неустойка»…
struct DocMark: Hashable, Identifiable {
    enum Level: String, Hashable { case client, contractor, high, medium, low }
    var level: Level
    var label: String
    /// Текст до найденного слова, само слово и текст после — экран подсвечивает середину.
    var before: String
    var hit: String
    var after: String
    var id: String { label + "|" + before + hit + after }
}

struct DocGlossaryTerm: Hashable, Identifiable {
    var term: String
    var meaning: String
    var id: String { term }
}

enum DocReading {
    enum Confidence: String { case high, medium, low, none
        var title: String {
            switch self {
            case .high: return "уверенно"
            case .medium: return "скорее всего"
            case .low: return "предположительно"
            case .none: return "не определён"
            }
        }
    }

    // MARK: Тип документа

    /// Тип по имени файла (вес 3) и словам в тексте (до 7 за признак). Предмет — кабель, перегородки, арматура — есть
    /// в любой смете, поэтому по тексту он даёт не больше 2,4 и имя не перебивает; графы и итоги сметы («Ед. изм.»,
    /// «Кол-во», «Цена», «Сумма», «Итого») говорят за смету. Нет ни того ни другого — `.other`.
    static func classify(name: String, text: String) -> (type: DocReadingType, confidence: Confidence) {
        let n = SmetaMatch.normalize(name)
        let t = SmetaMatch.normalize(String(text.prefix(60_000)))
        var score: [DocReadingType: Double] = [:]
        // Метка раздела в имени: «АР», «КЖ», «ЭОМ» — отдельным словом, не внутри другого.
        let word = { (codes: String) in "(^|[^а-яa-z])(\(codes))([^а-яa-z]|$)" }
        let byName: [(DocReadingType, String)] = [
            (.ar, word("ар|аи") + "|архитект"), (.kr, word("кр|кж|км|кд|кмд") + "|конструк|фундамент"),
            (.ov, word("ов|овик|ив") + "|отоплен|вентиляц"), (.vk, word("вк|нвк") + "|водопровод|канализ"),
            (.eom, word("эом|эм|эо|эс") + "|электр"), (.design, word("дп") + "|дизайн"),
            (.estimate, "смет|" + word("лср")), (.scope, word("вор") + "|объем\\w* работ"),
            (.spec, "специфик"), (.finishes, "ведомост\\w* отделк"), (.contract, "договор|" + word("кп") + "|коммерческ|оферт"),
            // КС-2 — акт о приёмке: графы «Количество», «Цена», «Итого» в нём не делают его сметой.
            (.act, word("акт|кс-?2") + "|кс-?3"),
        ]
        for (type, pattern) in byName where SmetaMatch.has(n, pattern) { score[type, default: 0] += 3 }
        let byText: [(DocReadingType, String)] = [
            (.estimate, "локальн\\w* сметн|сметн\\w* расчет|гэсн|фер\\s?\\d|тер\\s?\\d|фсбц|сметная стоимость|сметная прибыль|накладные расходы"),
            (.act, "акт о при[её]мке выполненных|кс-2|кс-3|справка о стоимости"),
            (.contract, "договор\\w* подряда|именуем\\w*|предмет договора|в лице|неустойк|реквизиты сторон"),
            (.scope, "ведомость объем\\w* работ"),
            (.spec, "спецификация оборудования|код продукции|завод-изготовитель|обозначение документа"),
            (.finishes, "ведомость отделки|вид отделки"),
            (.ar, "экспликация помещений|план \\d+ этажа|кладочн|перегородк|ведомость заполнения проемов|фасад"),
            (.kr, "армирован|арматур|класс бетона|бетон класс|защитный слой|опалубк|монолит"),
            (.ov, "воздуховод|радиатор|отопительн|приточн|вытяжн|теплоносител"),
            (.vk, "стояк|водомер|канализационн|сантехнич"),
            (.eom, "кабел|автомат|(^|[^а-я])узо([^а-я]|$)|(?<!за)щит|освещени|розетк|ввгнг"),
            (.design, "дизайн-проект|визуализац|развертк|раскладка плитки|артикул"),
        ]
        let subject: Set<DocReadingType> = [.ar, .kr, .ov, .vk, .eom, .design]
        for (type, pattern) in byText {
            let hits = SmetaMatch.count(t, pattern, limit: subject.contains(type) ? 4 : 12)
            if hits > 0 { score[type, default: 0] += Double(hits) * 0.6 }
        }
        // Форма сметы: каждая графа — по разу, так смета без ГЭСН («Смета.pdf» со списком электрики) остаётся сметой.
        let form = ["(^|[^а-я])ед\\.?\\s*изм", "кол-?во|количеств", "цен[аы]", "сумм[аы]", "итого", "(^|[^а-я])смет[аеуы]([^а-я]|$)"]
        let cues = form.filter { SmetaMatch.has(t, $0) }.count
        if cues > 0 { score[.estimate, default: 0] += Double(cues) * 0.6 }
        guard let best = score.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key.rawValue > $1.key.rawValue) }) else {
            return (.other, .none)
        }
        let confidence: Confidence = best.value >= 4 ? .high : best.value >= 2 ? .medium : .low
        return (best.key, confidence)
    }

    // MARK: Как читать

    static func guide(_ type: DocReadingType) -> DocReadingGuide {
        switch type {
        case .ar:
            return DocReadingGuide(
                what: "Планы, разрезы, экспликация помещений, ведомость отделки, двери и окна.",
                read: ["Общие данные (лист 1): состав комплекта и общие указания к материалам",
                       "Экспликация помещений: площади — база для полов и потолков",
                       "Ведомость отделки: готовые объёмы стен, полов и потолков",
                       "Планы перегородок: материал, толщина, проёмы",
                       "Разрезы и узлы пола: высота помещений и слои пола"],
                skip: ["Фасады и 3D‑виды — для внутренней отделки почти не нужны",
                       "Повторяющиеся типовые этажи — читайте один, на остальных ищите отличия"],
                traps: ["Графа «Изм.» в штампе не пустая — лист перевыпускали, сверьте версию с подрядчиком",
                        "Стадия «П» — проект, объёмы ориентировочные; для сметы нужна «Р»",
                        "«Или аналог», «уточнить по месту» — цена может уйти вверх",
                        "Высота помещений больше 3 м — нужны леса или вышка"],
                toEstimate: ["Полы и потолки — м² из экспликации", "Стены — периметр × высота − проёмы", "Двери и окна — шт"])
        case .kr:
            return DocReadingGuide(
                what: "Несущие конструкции: фундаменты, плиты, стены, колонны, лестницы, металл.",
                read: ["Общие данные: класс бетона, арматура, защитный слой",
                       "Спецификация арматуры и ведомость расхода стали — тонны по маркам",
                       "Ведомость объёмов бетона по элементам",
                       "Узлы примыканий и анкеровки"],
                skip: ["Расчёты и нагрузки — для сметы не нужны",
                       "Повторяющиеся сечения — берите итог из спецификаций"],
                traps: ["Новые проёмы в несущих стенах и плитах — только по проекту усиления",
                        "Масса металла в спецификации обычно без сварки и отходов — добавьте 2–5 %",
                        "Огнезащита металла — отдельная статья, её часто забывают",
                        "Опалубка и зимний прогрев бетона — отдельные позиции"],
                toEstimate: ["Бетон — м³ по классам", "Арматура — т по классам", "Опалубка — м², металл — т"])
        case .ov:
            return DocReadingGuide(
                what: "Трассы труб и воздуховодов, оборудование отопления и вентиляции.",
                read: ["Спецификация оборудования, изделий и материалов — главный источник позиций",
                       "Планы с трассами — проверить длины", "Таблица характеристик оборудования"],
                skip: ["Теплотехнический и аэродинамический расчёт"],
                traps: ["Позиции «комплект» без расшифровки",
                        "Изоляция труб и воздуховодов часто не попадает в спецификацию",
                        "Пусконаладка — отдельная работа",
                        "Оборудование обычно покупает заказчик, монтаж — подрядчик"],
                toEstimate: ["Трубы и воздуховоды — м", "Оборудование — шт"])
        case .vk:
            return DocReadingGuide(
                what: "Разводка воды и канализации, стояки, сантехприборы.",
                read: ["Спецификация", "Схемы стояков", "Планы разводки", "Перечень сантехприборов"],
                skip: ["Гидравлический расчёт"],
                traps: ["Сантехприборы и смесители чаще всего давальческие",
                        "Гидроиспытания и промывка — отдельные работы",
                        "Тип труб (PPR, PEX, нержавейка) сильно меняет цену"],
                toEstimate: ["Точки воды и канализации — шт", "Трубы — м", "Приборы — шт"])
        case .eom:
            return DocReadingGuide(
                what: "Щиты, кабельные линии, розетки, освещение.",
                read: ["Однолинейная схема щита: автоматы, УЗО, сечения",
                       "Планы розеток и освещения — количество точек",
                       "Кабельный журнал — длины по маркам"],
                skip: ["Расчёт нагрузок, если мощность не меняется"],
                traps: ["Длины по плану без опусков к розеткам — добавьте 10–15 %",
                        "Светильники и фурнитура обычно давальческие",
                        "Замеры сопротивления изоляции и протокол — отдельная работа"],
                toEstimate: ["Кабель — м по маркам", "Точки — шт", "Щит — компл"])
        case .design:
            return DocReadingGuide(
                what: "Обмерный план, демонтаж и монтаж, полы, потолки, развёртки, ведомости материалов.",
                read: ["Обмерный план и план демонтажа", "План полов и потолков с отметками",
                       "Развёртки стен с раскладкой плитки",
                       "Ведомость материалов с артикулами — основа давальческого списка"],
                skip: ["Визуализации — объёмы по ним не считают", "Мебель и декор, если не входят в работы"],
                traps: ["Крупный формат плитки, запил 45°, эпоксидная затирка — дороже",
                        "Скрытые двери, теневые профили, ниши — отдельные расценки",
                        "Артикулы с пометкой «аналог» — цена плавает"],
                toEstimate: ["Объёмы — с развёрток и планов", "Чистовые материалы — в давальческий список"])
        case .estimate:
            return DocReadingGuide(
                what: "Позиции по расценкам (ГЭСН, ФЕР, ТЕР), материалы, начисления и итог.",
                read: ["Шапку: на основании каких чертежей и в каких ценах (базисные 2001 г. или текущие)",
                       "Позиции: обоснование, единица, количество",
                       "Материалы с пометкой «прайс» и «по факту»",
                       "Начисления: накладные, сметная прибыль, непредвиденные, НДС"],
                skip: ["Ресурсы внутри расценок (ОЗП, ЭМ, трудозатраты) — нужны только для экспертизы",
                       "Коэффициенты 1,00"],
                traps: ["Одна работа в двух разделах",
                        "Материал заложен и в расценке, и отдельной строкой",
                        "Коэффициенты стеснённости и ремонта (1,15; 1,25) — проверьте основание",
                        "Давальческие материалы должны быть исключены из цены или выделены, работы с ними остаются",
                        "Непредвиденные больше 2–3 % для ремонта — повод спросить"],
                toEstimate: ["Позиции идут в смету как есть, цены сверяются с рынком"])
        case .scope:
            return DocReadingGuide(
                what: "Перечень работ и объёмов без цен — основа сметы и тендера.",
                read: ["Объёмы по разделам", "Формулы подсчёта", "Ссылки на листы чертежей"],
                skip: ["Пояснения к оформлению"],
                traps: ["Единицы: м² или погонные метры", "Объём без ссылки на чертёж — проверьте по чертежу",
                        "Работы «по факту» — договоритесь о порядке замера"],
                toEstimate: ["Все строки — в смету, цены подбираются"])
        case .spec:
            return DocReadingGuide(
                what: "Таблица по ГОСТ 21.110: позиция, наименование, тип, код, завод, единица, количество, примечание.",
                read: ["Наименование и тип или марка", "Количество и единица",
                       "Графа «Примечание» — там часто пишут «поставка заказчика»"],
                skip: ["Коды и заводы, если не ищете точный аналог"],
                traps: ["«Или аналог» — согласуйте аналог до закупки", "Нет крепежа, изоляции и расходников"],
                toEstimate: ["Материалы и оборудование — по строкам"])
        case .finishes:
            return DocReadingGuide(
                what: "По каждому помещению: виды отделки полов, стен, потолков и площади.",
                read: ["Площади по помещениям и видам отделки", "Тип отделки: покраска, плитка, обои"],
                skip: ["Повторяющиеся типовые помещения"],
                traps: ["Площади стен с проёмами или без — уточните", "Отделка откосов часто не входит"],
                toEstimate: ["Каждая строка — работа и материалы к ней"])
        case .contract:
            return DocReadingGuide(
                what: "Предмет, цена, сроки, оплата, ответственность, материалы.",
                read: ["Предмет и состав работ (приложение со сметой)",
                       "Цена: твёрдая или приблизительная",
                       "Сроки: начало, окончание, этапы",
                       "Кто поставляет материалы и как передаются давальческие",
                       "Неустойка за просрочку и её предел", "Аванс и порядок оплаты"],
                skip: ["Реквизиты и стандартные общие положения"],
                traps: ["«Приблизительная цена» может вырасти — нужен порядок согласования",
                        "Не прописано, кто принимает и хранит давальческий материал",
                        "Неустойка без предела или только для одной стороны",
                        "Срок не привязан к поставкам заказчика — споры о просрочке",
                        "Дополнительные работы без письменного согласования"],
                toEstimate: ["Сроки и неустойка — в «График и риски»"])
        case .act:
            return DocReadingGuide(
                what: "Выполненные работы за период и их стоимость.",
                read: ["Позиции и объёмы против сметы", "Нарастающий итог", "Период"],
                skip: ["Реквизиты"],
                traps: ["Объём больше, чем в смете", "Новые позиции без дополнительного соглашения",
                        "Давальческие материалы не входят в оплату подрядчику"],
                toEstimate: ["Сверка со сметой"])
        case .photo:
            return DocReadingGuide(
                what: "Фото листа, фото объекта или скан документа.",
                read: ["Штамп листа: шифр, стадия, номер изменения", "Выноски и условные обозначения"],
                skip: [],
                traps: ["Лист должен быть виден целиком и резко — иначе цифры прочитаются с ошибками"],
                toEstimate: ["Объёмы посчитает смета по документам"])
        case .other:
            return DocReadingGuide(
                what: "Тип не определён — выберите его вручную.",
                read: ["Шапку и назначение документа"], skip: [], traps: [], toEstimate: [])
        }
    }

    // MARK: Пометки в тексте

    private static let markRules: [(pattern: String, label: String, level: DocMark.Level)] = [
        ("давальч[а-яё]*|материал[а-яё]* заказчика|поставк[а-яё]* заказчика|силами заказчика|предоставля[а-яё]* заказчик[а-яё]*|приобрета[а-яё]* заказчик[а-яё]*",
         "Давальческое: закупает заказчик", .client),
        ("материал[а-яё]* подрядчика|поставк[а-яё]* подрядчика|силами подрядчика", "Поставка подрядчика", .contractor),
        ("не входит|не входят|не учтен[а-яё]*|не учтён[а-яё]*|не включ[а-яё]*", "Что‑то не входит в цену", .high),
        ("приблизительн[а-яё]*", "Приблизительная цена может вырасти", .high),
        // «Пени» отдельным словом: не «степени», «ступени», «Пенетрон»; «пене» не ищем — это «на монтажной пене».
        ("неустойк[а-яё]*|штраф[а-яё]*|(?<![а-яё])пен(?:я|и|ю|ей|ям|ями|ях)(?![а-яё])", "Санкции", .high),
        ("взамен|аннулир[а-яё]*", "Документ менялся — проверьте версию", .high),
        ("усилени[а-яё]*|несущ[а-яё]+ стен[а-яё]*", "Несущие конструкции — нужен проект", .high),
        ("или аналог[а-яё]*|или эквивалент[а-яё]*", "Допускается замена — цена может плавать", .medium),
        ("по месту|уточн[а-яё]*|по факту|ориентировочн[а-яё]*", "Объём или цена уточняются", .medium),
        ("дополнительн[а-яё]* работ[а-яё]*", "Дополнительные работы", .medium),
        ("огнезащит[а-яё]*", "Огнезащита — отдельная статья", .medium),
        ("непредвиденн[а-яё]*|зимн[а-яё]+ удорожан[а-яё]*", "Начисление сверх работ", .medium),
        ("гидроизол[а-яё]*", "Гидроизоляция", .low),
        ("аванс[а-яё]*|предоплат[а-яё]*", "Условия оплаты", .low),
    ]

    /// Пометки в тексте: не больше `perRule` на правило и `limit` всего; важные — первыми.
    static func marks(in text: String, perRule: Int = 3, limit: Int = 24) -> [DocMark] {
        guard !text.isEmpty else { return [] }
        let ns = text as NSString
        var out: [DocMark] = []
        for rule in markRules {
            guard let re = try? NSRegularExpression(pattern: rule.pattern, options: [.caseInsensitive]) else { continue }
            for match in re.matches(in: text, range: NSRange(location: 0, length: ns.length)).prefix(perRule) where match.range.length > 0 {
                let start = max(0, match.range.location - 70)
                let end = min(ns.length, match.range.location + match.range.length + 80)
                func clean(_ s: String) -> String { s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression) }
                out.append(DocMark(level: rule.level, label: rule.label,
                                   before: clean(ns.substring(with: NSRange(location: start, length: match.range.location - start))),
                                   hit: ns.substring(with: match.range),
                                   after: clean(ns.substring(with: NSRange(location: match.range.location + match.range.length,
                                                                            length: end - match.range.location - match.range.length)))))
            }
        }
        let order: [DocMark.Level] = [.client, .contractor, .high, .medium, .low]
        return Array(out.enumerated().sorted {
            let a = order.firstIndex(of: $0.element.level) ?? 9, b = order.firstIndex(of: $1.element.level) ?? 9
            return a == b ? $0.offset < $1.offset : a < b
        }.map(\.element).prefix(limit))
    }

    // MARK: Словарь

    static let glossary: [DocGlossaryTerm] = [
        ("АР", "Архитектурные решения: планы, разрезы, отделка"), ("КР", "Конструктивные решения: несущие конструкции"),
        ("КЖ", "Конструкции железобетонные"), ("КМ", "Конструкции металлические"), ("КМД", "Деталировочные чертежи металлоконструкций для завода"),
        ("ОВ", "Отопление и вентиляция"), ("ВК", "Водопровод и канализация"), ("ЭОМ", "Электрооборудование и освещение"),
        ("СС", "Слаботочные системы"), ("АПС", "Автоматическая пожарная сигнализация"), ("ППР", "Проект производства работ"),
        ("ПОС", "Проект организации строительства"), ("РД", "Рабочая документация (стадия «Р»), по ней строят"),
        ("ПД", "Проектная документация (стадия «П»), для экспертизы"), ("ВОР", "Ведомость объёмов работ"),
        ("ЛСР", "Локальный сметный расчёт"), ("ССР", "Сводный сметный расчёт"),
        ("ГЭСН", "Государственные элементные сметные нормы: труд, машины и материалы на единицу работы"),
        ("ФЕР", "Федеральные единичные расценки в базисных ценах 2001 г."), ("ТЕР", "Территориальные (региональные) единичные расценки"),
        ("ФСБЦ", "Федеральная сметная база цен на материалы и оборудование"), ("ФССЦ", "Федеральный сборник сметных цен на материалы"),
        ("НР", "Накладные расходы"), ("СП", "Сметная прибыль; в нормативах — свод правил"), ("ОЗП", "Основная зарплата рабочих"),
        ("ЗСР", "Заготовительно‑складские расходы, обычно 2 % к материалам"), ("КС-2", "Акт о приёмке выполненных работ"),
        ("КС-3", "Справка о стоимости выполненных работ"), ("АОСР", "Акт освидетельствования скрытых работ"),
        ("ИД", "Исполнительная документация"), ("ГПР", "График производства работ"), ("ГКЛ", "Гипсокартонный лист"),
        ("ГКЛВ", "Влагостойкий гипсокартон"), ("ГВЛ", "Гипсоволокнистый лист"), ("ЦПС", "Цементно‑песчаная смесь"),
        ("ПГП", "Пазогребневая плита"), ("PEX", "Трубы из сшитого полиэтилена"), ("PPR", "Полипропиленовые трубы"),
        ("ВВГнг(А)-LS", "Медный кабель, не распространяет горение, мало дыма"), ("УЗО", "Устройство защитного отключения от утечки тока"),
        ("АВДТ", "Автомат с защитой от утечки тока (дифавтомат)"), ("ЩР", "Щит распределительный"),
        ("Изм.", "Номер изменения листа: не пусто — лист перевыпускали"), ("Кол.уч", "Графа штампа: сколько участков изменено"),
        ("отм.", "Отметка: высота от условного нуля, обычно чистого пола 1‑го этажа"), ("±0,000", "Условный ноль высот, обычно чистый пол"),
        ("В25", "Класс бетона по прочности, 25 МПа"), ("W6", "Марка бетона по водонепроницаемости"),
        ("F150", "Марка бетона по морозостойкости (циклы)"), ("А500С", "Рифлёная свариваемая арматура, 500 МПа"),
        ("давальческий", "Материал заказчика, переданный подрядчику для работы; подрядчик за него не платит, но отвечает за сохранность"),
        ("аналог", "Допускается замена на равноценный материал — согласуйте до закупки"), ("м.п.", "Метр погонный"),
        ("экспликация", "Таблица помещений с площадями"), ("развёртка", "Стена «в разложенном» виде: раскладка плитки, розетки"),
        ("узел", "Увеличенный фрагмент конструкции"), ("в осях", "Участок между осями здания, например 1–3/А–В"),
        ("ц/п", "Цементно‑песчаная: обычная стяжка или раствор из мешков"), ("ППС", "Пенополистирол: плотный пенопласт, утепляет пол и стены"),
        ("ЭППС", "Экструдированный пенополистирол: твёрдый утеплитель, не боится воды"),
        ("демпф.", "Демпферная: мягкая лента по краю стяжки, чтобы пол не треснул"),
        ("ГВС", "Горячая вода"), ("ХВС", "Холодная вода"), ("с/у", "Санузел"), ("п.м.", "Погонный метр: длина, ширина не важна"),
        ("ЛДСП", "Плита с готовым покрытием: шкафы и полки"), ("МДФ", "Плотная древесная плита: фасады, двери, плинтус"),
        ("ОСП", "Плита из щепы: черновой пол, крыша, перегородки"), ("ПВХ", "Пластик: окна, трубы, плинтус"),
    ].map { DocGlossaryTerm(term: $0.0, meaning: $0.1) }

    /// Слова словаря — по основе, в любой форме: «давальческие», «экспликации», «развертки», «узлы», «без аналогов»
    /// («аналогично», «аналоговый выход» — не аналог).
    private static let stems: [String: String] = [
        "давальческий": "давальческ[а-я]*", "аналог": "аналог(?!ичн|ов[аеоыу])[а-я]*", "экспликация": "экспликац[а-я]*",
        "развёртка": "развертк[а-я]*|разверток", "узел": "узел|узл[а-я]*",
    ]
    /// С учётом регистра, хотя длиннее 3 знаков: «Изм.» — не графа «ед. изм.», «м.п.» — не «М.П.» (место печати).
    private static let exactCase: Set<String> = ["Изм.", "м.п."]
    /// Латиница, похожая на кириллицу: в документах «B25», «A500C» — это «В25», «А500С» словаря.
    private static let lookalikes: [Unicode.Scalar: Unicode.Scalar] = [
        "A": "А", "B": "В", "C": "С", "E": "Е", "H": "Н", "K": "К", "M": "М", "O": "О", "P": "Р", "T": "Т", "X": "Х",
        "a": "а", "b": "в", "c": "с", "e": "е", "h": "н", "k": "к", "m": "м", "o": "о", "p": "р", "t": "т", "x": "х",
    ]
    private static func cyrillic(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars { out.append(lookalikes[scalar] ?? scalar) }
        return String(out)
    }

    /// Текст, в котором ищем: «ё» = «е», длина та же, поэтому место находки верно и в исходном тексте.
    private static func plain(_ text: String) -> String { text.replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "Ё", with: "Е") }

    /// Где термин стоит в тексте. Короткие метки (до 3 знаков) — с учётом регистра, чтобы «СП» не находилось внутри «спасибо».
    /// Коды с цифрой или знаком (B25, A500C, KC-2) сравниваются и в латинском написании, буквенные метки — нет: латинское «AP» —
    /// не «АР»; слова — по основе.
    private static func places(_ item: DocGlossaryTerm, sample: String, coded: String, first: Bool) -> [NSRange] {
        let term = plain(item.term)
        let code = term.contains { $0.isNumber || !$0.isLetter } && term.contains { $0.isUppercase || $0.isNumber }
        let source = code ? coded : sample
        let body = stems[item.term] ?? NSRegularExpression.escapedPattern(for: code ? cyrillic(term) : term)
        let exact = item.term.count <= 3 || exactCase.contains(item.term)
        // «Ед. изм.» — графа почти каждой сметы, а не «Изм.» штампа.
        let before = item.term == "Изм." ? "(?<![Ее][Дд])(?<![Ее][Дд]\\.)(?<![Ее][Дд]\\s)(?<![Ее][Дд]\\.\\s)" : ""
        let pattern = before + "(?<![А-Яа-яЁёA-Za-z])(?:" + body + ")(?![А-Яа-яЁёA-Za-z])"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: exact ? [] : [.caseInsensitive]) else { return [] }
        let whole = NSRange(location: 0, length: (source as NSString).length)
        if first { return regex.firstMatch(in: source, range: whole).map { [$0.range] } ?? [] }
        return regex.matches(in: source, range: whole).map(\.range)
    }

    /// Термины словаря, которые встречаются в тексте.
    static func terms(in text: String) -> [DocGlossaryTerm] {
        guard !text.isEmpty else { return [] }
        let sample = plain(String(text.prefix(200_000))), coded = cyrillic(sample)
        return glossary.filter { !places($0, sample: sample, coded: coded, first: true).isEmpty }
    }

    /// Кусок текста: слово или сокращение, которое можно нажать.
    struct Piece: Hashable, Identifiable {
        var id: Int
        var text: String
        var term: DocGlossaryTerm?
        /// Знак сразу после сокращения: стоит при нём и не переезжает на новую строку один.
        var tail = ""
    }

    /// Текст словами: сокращения из словаря — отдельными кусками. Длинный документ — только предложения с сокращениями.
    static func pieces(of text: String, limit: Int = 160) -> [Piece] {
        let flat = String(text.prefix(20_000)).replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        var words = split(flat)
        if words.count > limit {
            let sentences = flat.replacingOccurrences(of: "([.;!?]) (?=[А-ЯA-Z0-9])", with: "$1\n", options: .regularExpression).components(separatedBy: "\n")
            words = Array(sentences.map(split).filter { $0.contains { $0.term != nil } }.joined().prefix(limit))
        }
        return words.enumerated().map { index, piece in
            var piece = piece
            piece.id = index
            return piece
        }
    }

    private static func split(_ flat: String) -> [Piece] {
        let sample = plain(flat), coded = cyrillic(sample), whole = flat as NSString
        var found = glossary.flatMap { item in places(item, sample: sample, coded: coded, first: false).map { (range: $0, term: item) } }
        // Длинное важнее: «ЭППС», а не «ППС»; одно место — один термин.
        found.sort { $0.range.location != $1.range.location ? $0.range.location < $1.range.location : $0.range.length > $1.range.length }
        var out: [Piece] = [], at = 0
        func words(to end: Int) {
            guard end > at else { return }
            var rest = whole.substring(with: NSRange(location: at, length: end - at))
            if let last = out.indices.last, out[last].term != nil {
                let mark = String(rest.prefix { ",.;:)!?»".contains($0) })
                out[last].tail = mark
                rest.removeFirst(mark.count)
            }
            out += rest.split(separator: " ").map { Piece(id: 0, text: String($0), term: nil) }
        }
        for item in found where item.range.location >= at {
            words(to: item.range.location)
            out.append(Piece(id: 0, text: whole.substring(with: item.range), term: item.term))
            at = NSMaxRange(item.range)
        }
        words(to: whole.length)
        return out
    }

    /// Поиск по словарю: по метке или по смыслу.
    static func search(_ query: String) -> [DocGlossaryTerm] {
        let q = SmetaMatch.normalize(query.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return glossary }
        return glossary.filter { SmetaMatch.normalize($0.term).contains(q) || SmetaMatch.normalize($0.meaning).contains(q) }
    }
}
