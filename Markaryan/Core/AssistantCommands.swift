import Foundation

// MARK: - Голосовой помощник: фраза → план шагов
// Чистый Foundation (без SwiftUI/UIKit/Combine): разбор проверяется тестами на Linux (Tests/Assistant).
// Выполняет план экран помощника (Views/VoiceAssistant.swift); студийные шаги идут в открытую студию через AssistantBus.

/// Вкладка внизу экрана: home «Главная», objects «Объекты» (начатое, комнаты), money «Деньги», works «Мастера», search «Чем помочь?» за шаром;
/// profile — окно профиля, design — дизайн последней комнаты: своей вкладки у него больше нет.
enum AssistantTab: String, CaseIterable, Equatable, Sendable { case home, design, money, works, search, profile, objects }

/// Вкладка страницы комнаты: размеры, дизайн, смета, работы, фото.
enum AssistantRoomPart: String, CaseIterable, Equatable, Sendable { case dims, design, estimate, works, photos }

/// Что отсканировать.
enum AssistantScan: String, Equatable, Sendable { case room, house, ar, photo }

/// Поверхность для отделки в студии.
enum AssistantSurface: String, Equatable, Sendable { case floor, walls, ceiling, skirting }

/// Режим студии: план 2D, комната в 3D, дом снаружи.
enum AssistantStudioMode: String, Equatable, Sendable { case plan, inside, outside }

/// Ракурс камеры в 3D.
enum AssistantCamera: String, Equatable, Sendable { case top, corner, door }

/// Команды для открытой 2D/3D‑студии.
enum StudioCommand: Equatable, Sendable {
    case mode(AssistantStudioMode)
    /// kind — вид мебели из каталога: "sofa", "bed", "table", "chair", "storage", "kitchen", "appliance", "toilet", "sink",
    /// "shower", "bathtub", "washer", "mirror", "decor", "plant", "light", "desk", "tv";
    /// room — часть названия комнаты («гостин», «спальн»), nil — текущая; near — у чего: "window", "door", "wall", "center".
    case add(kind: String, room: String?, near: String?)
    case deleteSelected
    case duplicateSelected
    case rotateSelected(degrees: Double)
    /// query — слово про материал или цвет: «дуб», «мрамор», «серый», «бетон».
    case finish(surface: AssistantSurface, query: String, room: String?)
    /// Время суток для света в 3D, часы 0…24.
    case daylight(hour: Double)
    case camera(AssistantCamera)
    /// Этаж, с 1.
    case level(Int)
    case undo
    case redo
    case measure
    case render
    case walk
    case cineTour

    // Предметы по названию. name — как предмет назвали («ковёр», «большой шкаф», «sofa»); найти его —
    // `FurnitureEditor.match`. nil (где можно) — выбранный предмет. room — часть названия комнаты, nil — текущая.
    case removeItem(name: String, room: String?)
    case selectItem(name: String, room: String?)
    /// Сдвинуть предмет. direction: "left"/"right" — по плану влево/вправо (−x/+x), "forward"/"back" — вперёд
    /// (куда предмет смотрит) или назад, "center" — в середину комнаты, "wall" — спиной к ближайшей стене;
    /// meters — на сколько (nil — 0,5 м или «до места»); toward — к чему: «окно», «дверь», «стена», «угол»
    /// или название другого предмета («диван»). Помощь в расчёте места — `FurnitureEditor.moved`.
    case moveItem(name: String?, direction: String?, meters: Double?, toward: String?)
    case rotateItem(name: String?, degrees: Double)
    /// Новые размеры предмета в метрах — итоговые, а не «на сколько»; nil — этот размер не меняется.
    case resizeItem(name: String?, width: Double?, depth: Double?, height: Double?)
    /// color — #RRGGBB (`AssistantColors.hex(for:)`).
    case recolorItem(name: String?, color: String)
    /// Заменить предмет другим из каталога: kind — вид ("table") или слова для поиска в каталоге («круглый стол»);
    /// запись каталога — `FurnitureEditor.catalogEntry(for:replacing:)`.
    case replaceItem(name: String, kind: String)

    // Стены, проёмы и потолок плана комнаты.
    /// Перегородка поперёк комнаты (`PlanEditor.partition`): axis — "x" (стена идёт вдоль оси x), "y" (вдоль y),
    /// "along" (вдоль длинной стороны), "across" или nil — поперёк длинной стороны (делит комнату на две части);
    /// at — где: доля 0…1 по комнате (nil — 0,5, посередине).
    case addWall(room: String?, axis: String?, at: Double?)
    /// number — номер стены (`PlanWalls.numbered`), nil — последняя добавленная перегородка или выбранная стена.
    case removeWall(room: String?, number: Int?)
    case setWallLength(room: String?, number: Int, meters: Double)
    case setCeilingHeight(room: String?, meters: Double)
    /// kind: "door", "window", "arch", "opening"; wall — номер стены, nil — подходящая свободная; width — метры.
    case addOpening(kind: String, room: String?, wall: Int?, width: Double?)
    /// kind nil — любой проём; wall nil — на любой стене (если такой один или выбран).
    case removeOpening(kind: String?, room: String?, wall: Int?)
    /// Назвать, что стоит в комнате (ответ — словами).
    case listItems(room: String?)
    /// Назвать детали помещения, которые нашёл скан (`FloorPlan.features`).
    case listDetails(room: String?)

    // Экран студии: листы, вид и привязки, снимок, комнаты, каталог.
    /// Открыть что‑то в студии — словарь `ProStudioController.openRequest` (`AssistantVocabulary.studioRequests`):
    /// "estimate", "settings" (лист «Вид и привязки»), "sheet-rooms" / "sheet-walls" / "sheet-furniture" / "sheet-finish" /
    /// "sheet-search" / "sheet-full" / "sheet-close", "share", "share-plan", "fit", "ai-design", "render", "draft", "hd",
    /// "360" (открывает прогулку — живой 360° там), "cine", "camera-eye", "camera-top", "object-size", "object-look", "mode-2d" / "mode-3d" /
    /// "mode-outside", "undo", "redo", "catalog-search:<что>".
    case open(String)
    /// «Вид и привязки»: имя — "snapWalls", "snapObjects", "snapGrid", "lockWalls", "hideFurniture", "dimsInside", "dimsOutside";
    /// true — включить (у hideFurniture — спрятать мебель).
    case viewPref(String, Bool)
    /// Единицы размеров студии: "cm", "m", "mm".
    case units(String)
    /// Отразить предмет зеркально, на месте; nil — выбранный.
    case mirrorItem(name: String?)
    /// Высота низа предмета над полом, метры — итоговая, а не «на сколько»; 0 — на пол. nil — выбранный.
    case elevateItem(name: String?, meters: Double)
    /// Переименовать комнату: room — часть названия, nil — текущая; name — новое название («Детская»).
    case renameRoom(room: String?, name: String)
    /// Прямоугольная комната рядом с остальными: name nil — название по умолчанию; ширина и длина — метры, nil — по умолчанию.
    case addRoom(name: String?, width: Double?, depth: Double?)
    /// Удалить комнату (отменяется, как другие правки): nil — текущую.
    case deleteRoom(room: String?)
    /// Найти в каталоге мебели студии: «диван», «серый диван», «торшер».
    case searchCatalog(String)
    /// Формат кадра снимка: "4:3", "16:9", "9:16".
    case aspect(String)
}

/// Один шаг плана помощника.
enum AssistantCommand: Equatable, Sendable {
    case openTab(AssistantTab)
    /// Место приложения по id из карты (`AppGuide`): функция витрины ("design", "docs", "acceptance") или список и настройка,
    /// которых в витрине нет ("schedule", "payments", "credits").
    case openFeature(String)
    /// Страница комнаты по названию (или её основе: «гостин») — на нужной вкладке; назвали другой объект — открыть его.
    case openRoom(String, part: AssistantRoomPart?)
    /// Открыть студию: project — часть названия проекта или комнаты, nil — текущий проект или демо «Дом в соснах».
    case openStudio(project: String?, mode: AssistantStudioMode?)
    case studio(StudioCommand)
    case scan(AssistantScan)
    /// Калькулятор: kind = CalculationKind.rawValue ("tiles", "paint", "screed", "plaster", "slab", …);
    /// values — названные величины: "area", "length", "width", "height", "thickness", "count".
    case calculator(kind: String, values: [String: Double])
    /// Демо‑проект «Дом в соснах»: прогулка, мебель, отделка, смета — бесплатно.
    case openDemo
    case budget(Double)
    /// Трата: item — статья бюджета, если названа.
    case spend(Double, item: String?)
    case task(String)
    case note(String)
    /// Тип объекта: kind — "apartment" / "house" / "premises", floor — этаж, если назван.
    case objectKind(kind: String, floor: Int?)
    /// Связаться с человеком из команды объекта или «Моих мастеров»: role — ContactRole.rawValue ("foreman", "designer",
    /// "management", "store", "supplier", "brigade", "master"), trade — Trade.rawValue ("electrician", "plumber", "tiler"…);
    /// message — написать, а не позвонить. Звонок — только после подтверждения на экране, никогда сам.
    case contact(role: String?, trade: String?, message: Bool)
    /// Магазины рядом с объектом: query — что искать на карте («магазин плитки»), nil — строительные магазины.
    case stores(query: String?)
    /// Справка: topic — о чём («скан», «смета»), nil — центр помощи.
    case help(String?)
    /// Вопрос, а не команда: ответит помощник (сервер), ответ читается вслух.
    case ask(String)
    case cancel
    /// Поддержка приложения: operator == true — позвать живого оператора, false — открыть чат поддержки.
    case support(operator: Bool)
    /// Экскурсия по приложению: что где и как этим пользоваться.
    case tour
    /// «Как добавить чек?» — показать пальцем: на экране загорается нужная кнопка (`FingerPath`), id — место `AppGuide`.
    case point(String)
}

struct AssistantStep: Equatable, Sendable {
    var command: AssistantCommand
    /// Подпись шага на экране: «Открываю гостиную», «Ставлю диван у окна».
    var title: String
    /// То же дело точнее, чем умеет команда: задача со сроком, замечание словами, отметка оплаты. Есть — делаем его (`NikaDesk`), а
    /// `command` — ближайшее, что умеет приложение без него.
    var deed: NikaDeed? = nil
}

struct AssistantPlan: Equatable, Sendable {
    var said: String
    var steps: [AssistantStep]
    /// 0…1: ниже 0,5 — переспросить или отдать фразу помощнику.
    var confidence: Double

    var isEmpty: Bool { steps.isEmpty }
}

/// Предмет открытой студии — чтобы без сети понять «сделай стол шире на 20 см» (размеры в метрах).
struct AssistantItem: Equatable, Sendable {
    var name: String
    var kind: String
    var width: Double
    var depth: Double
    var height: Double?
    var room: String?
    var selected: Bool
    /// Высота низа над полом, метры (nil — стоит на полу): для «подними полку ещё на 20 см».
    var elevation: Double?

    init(name: String, kind: String = "", width: Double, depth: Double, height: Double? = nil, room: String? = nil, selected: Bool = false,
         elevation: Double? = nil) {
        self.name = name
        self.kind = kind
        self.width = width
        self.depth = depth
        self.height = height
        self.room = room
        self.selected = selected
        self.elevation = elevation
    }
}

/// Что сейчас на экране — чтобы понимать «здесь», «эту комнату», «сюда».
struct AssistantContext: Equatable, Sendable {
    var screen: String
    var studioOpen: Bool
    var studioMode: AssistantStudioMode?
    var currentRoom: String?
    var roomNames: [String]
    var projectNames: [String]
    var english: Bool
    /// В профиле выбраны футы и дюймы: подписи шагов — в футах, сами команды остаются в метрах.
    var imperial = false
    /// Функции витрины: ShowcaseItem.id → название (для каталога инструментов помощника). Пусто — известные по умолчанию.
    var features: [String: String]
    /// Предметы открытой студии (текущей комнаты или всех): без них «шире на 20 см» уходит помощнику.
    var items: [AssistantItem]
    /// В студии включено «Скрыть мебель»: тогда «покажи мебель» возвращает мебель, а не открывает каталог.
    var furnitureHidden: Bool
    /// Как зовут помощника: «Ника, открой смету» — просьба, а не чьё‑то имя. Пусто — его обычные имена.
    var assistantName = ""
    /// Приложение умеет дела (`NikaDeed`): их инструменты уходят на сервер. Без признака сервер вернул бы действие, которое некому сделать.
    var deeds = false
    /// Открытый калькулятор (`CalculationKind.rawValue`): «а если толщина пятнадцать?» — про него.
    var calculator: String?
    /// Что человек сказал: «где нельзя сверлить на кухне» — комната и слой схемы нужны и тогда, когда экран открывает ответ сервера.
    var said = ""

    init(screen: String = "", studioOpen: Bool = false, studioMode: AssistantStudioMode? = nil, currentRoom: String? = nil,
         roomNames: [String] = [], projectNames: [String] = [], english: Bool = false, features: [String: String] = [:],
         items: [AssistantItem] = [], furnitureHidden: Bool = false) {
        self.screen = screen
        self.studioOpen = studioOpen
        self.studioMode = studioMode
        self.currentRoom = currentRoom
        self.roomNames = roomNames
        self.projectNames = projectNames
        self.english = english
        self.features = features
        self.items = items
        self.furnitureHidden = furnitureHidden
    }
}


enum AssistantParser {
    /// Разобрать фразу в план. Непонятное — один шаг `.ask` с низкой уверенностью (ответит помощник).
    /// Многошаговые фразы («поставь диван у окна в гостиной и покажи в 3D») делятся на шаги по «и», «потом», «затем», запятым;
    /// студийные шаги при закрытой студии идут после `.openStudio`.
    /// «Сейчас» — для сроков: «завтра», «в пятницу».
    static func parse(_ text: String, context: AssistantContext = AssistantContext(), now: Date = Date(), calendar: Calendar = .current) -> AssistantPlan {
        // «Abre el presupuesto», «打开预算» — простые просьбы на других двух языках приложения.
        if var plan = NikaTongues.plan(AssistantText.withoutName(text, context.assistantName), context: context, now: now, calendar: calendar) {
            plan.said = text
            return plan
        }
        return known(text, context: context, now: now, calendar: calendar)
    }

    /// Русский и английский.
    static func known(_ text: String, context: AssistantContext, now: Date, calendar: Calendar) -> AssistantPlan {
        var plan = parseSteps(AssistantText.withoutName(text, context.assistantName), context: context, now: now, calendar: calendar)
        plan.said = text
        // «сири и виджеты» — одна функция, а не два одинаковых шага подряд.
        var steps: [AssistantStep] = []
        for step in plan.steps where steps.last?.command != step.command { steps.append(step) }
        plan.steps = steps
        return plan
    }

    private static func parseSteps(_ text: String, context: AssistantContext, now: Date, calendar: Calendar) -> AssistantPlan {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return AssistantPlan(said: text, steps: [], confidence: 0) }
        let en = context.english, imperial = context.imperial
        let normalized = AssistantText.normalize(clean)
        let all = AssistantWords(AssistantText.tokens(normalized).filter { $0 != "," })
        func single(_ command: AssistantCommand, _ confidence: Double) -> AssistantPlan {
            AssistantPlan(said: clean, steps: [AssistantStep(command: command, title: AssistantTitles.title(command, en: en, imperial: imperial))], confidence: confidence)
        }
        func made(_ deed: NikaDeed) -> AssistantPlan {
            let command = AssistantRules.fallback(deed, clean, all)
            var asks = false
            if case .ask = command { asks = !context.deeds }
            var plan = single(command, asks ? 0.3 : 0.9)
            plan.steps[0].deed = deed
            return plan
        }
        if all.t.isEmpty { return single(.ask(clean), 0.3) }
        if AssistantRules.isCancel(all) || !context.studioOpen && (all.t == ["отмени"] || all.t == ["undo"]) { return single(.cancel, 0.95) }
        // «Позови оператора», «служба поддержки», «проведи экскурсию по приложению» — раньше связи, справки и вопросов.
        if let support = AssistantRules.support(all) { return single(support, 0.9) }
        if AssistantRules.isTour(all) { return single(.tour, 0.9) }
        // «Как добавить чек?» — не рассказ, а сама кнопка: светится, нажали — следующая.
        if !context.studioOpen, let id = FingerPath.asked(clean) { return single(.point(id), 0.9) }
        // «Добавь замечание: дверь не закрывается», «отметь оплату аванса», «напомни завтра…» — раньше «закрой», разделов и студии.
        if let deed = AssistantRules.deed(clean, all, context, now: now, calendar: calendar) { return made(deed) }
        // «Закрой приёмку», «выйди из сметы» — закрыть, а не открыть: названное не открываем.
        switch AssistantRules.closing(all, context) {
        case .then(let rest)?:
            var plan = parseSteps(rest, context: context, now: now, calendar: calendar)
            plan.said = clean
            return plan
        case .command(let command)?: return single(command, 0.9)
        case .ask?: return single(.ask(clean), 0.3)
        case nil: break
        }
        // «Чеки», «открой график», «где мои файлы» — место приложения, названное целиком: раньше задач, заметок и вопросов
        // («отчёт за день» — не свет в студии, «чек‑лист» — не чек, «проверить смету» — не задача).
        // Свои комнаты и объекты — тут же: «открой дом у озера» — объект, а не «Главная».
        if let place = AssistantRules.destination(all, context, studio: context.studioOpen) ?? AssistantRules.whole(all, context) { return single(place, 0.9) }
        // «Что в комнате?», «какие детали нашёл скан?» — это про студию, а не вопрос помощнику.
        if let listing = AssistantRules.listing(all, context) {
            let commands = AssistantRules.finish([listing], context)
            return AssistantPlan(said: clean, steps: commands.map { AssistantStep(command: $0, title: AssistantTitles.title($0, en: en, imperial: imperial)) }, confidence: 0.85)
        }
        // «Позвони прорабу», «напиши электрику», «найди магазин плитки рядом», «где купить ламинат» — раньше задач и вопросов.
        if let reach = AssistantRules.contact(all) ?? AssistantRules.craftsman(all) ?? AssistantRules.stores(all) { return single(reach, 0.9) }
        if let objects = AssistantRules.objects(clean, all, normalized: normalized), !objects.isEmpty {
            // «Напомни завтра» — а о чём, не сказали.
            if case .task(let title) = objects[0], NikaWhen.find(in: title, now: now, calendar: calendar)?.rest.isEmpty == true { return single(.ask(clean), 0.3) }
            if objects.count == 1 { return single(objects[0], 0.9) }
            return AssistantPlan(said: clean, steps: objects.map { AssistantStep(command: $0, title: AssistantTitles.title($0, en: en, imperial: imperial)) }, confidence: 0.9)
        }
        // «Купил 20 мешков цемента» — отчёт о покупке без суммы, а не расчёт на 20 м³: пусть переспросят, сколько заплатили.
        if AssistantRules.spendWithoutMoney(all) || AssistantRules.aboutMoney(all) { return single(.ask(clean), 0.3) }
        if let topic = AssistantRules.help(all) { return single(.help(topic), 0.9) }
        // «Куда лучше поставить теплицу?» — «Участок» покажет место и объяснит почему.
        if !context.studioOpen, let kind = ParcelAsk.kind(in: clean) {
            ParcelAsk.pending = (kind, Date())
            return single(.openFeature("parcel"), 0.9)
        }
        // «Покажи проводку на кухне», «где трубы в ванной», «где нельзя сверлить» — экран «Инженерные сети» со слоем и комнатой.
        if let request = AssistantRules.engineering(all, context) {
            AssistantEngineering.pending = request
            return single(.openFeature("engineering"), 0.9)
        }
        if let special = AssistantRules.questionFeature(all) { return single(AppGuide.command(special), 0.85) }
        if AssistantRules.isQuestion(all) { return single(.ask(clean), 0.3) }

        // «Дверь в ванной не закрывается», «трещина на стене» — замечание, а не новая дверь и стена на плане.
        if let remark = AssistantRules.complaint(clean, all, context) { return made(remark) }
        // «Скан предметов и участка» — название раздела целиком: «и» здесь не делит фразу на два шага.
        if all.t.count <= 6, all.has(["скан", "сканир", "отскан"]), all.has(["предмет"]), all.has(["участ", "территор", "двор"]) {
            return single(.scan(.photo), 0.9)
        }
        // Деление на части; часть, которая сама по себе не команда, приклеивается к предыдущей.
        let parts = AssistantText.split(normalized)
        var groups: [AssistantGroup] = []
        var state = AssistantState(studioActive: context.studioOpen)
        var pending = ""
        for part in parts {
            let text = pending.isEmpty ? part : pending + " " + part
            let words = AssistantWords(AssistantText.tokens(text))
            if let result = AssistantRules.checkedSegment(words, context, state) {
                groups.append(AssistantGroup(text: text, before: state, result: result)); state = result.after; pending = ""
            } else if AssistantRules.deletes(words) {
                // «Удали рендер», «убери вещи с дивана» — не удаление предмета: разберёт помощник. Склеить с соседней частью
                // нельзя — «поставь диван и убери рулетку» стало бы «убери диван». «Убери, пожалуйста, диван» — ждём, что убрать.
                if AssistantRules.segment(words, context, state) != nil { return single(.ask(clean), 0.3) }
                pending = text
            } else if let last = groups.last, let repeated = AssistantRules.repeatInRoom(AssistantWords(AssistantText.tokens(part)), last, context) {
                // «Положи паркет в гостиной и в кабинете» — тот же шаг для другой комнаты.
                groups.append(repeated); state = repeated.result.after
            } else if let last = groups.last {
                let merged = last.text + " и " + part
                if let result = AssistantRules.checkedSegment(AssistantWords(AssistantText.tokens(merged)), context, last.before) {
                    groups[groups.count - 1] = AssistantGroup(text: merged, before: last.before, result: result); state = result.after
                }
            } else {
                pending = text
            }
        }
        // «Поставь диван и убери» — что убрать, не сказано: не угадываем.
        if !pending.isEmpty, AssistantRules.deletes(AssistantWords(AssistantText.tokens(pending))) { return single(.ask(clean), 0.3) }
        if groups.isEmpty {
            if let task = AssistantRules.fallbackTask(clean, all) { return single(task, 0.7) }
            return single(.ask(clean), AssistantRules.looksLikeQuestion(all, raw: clean) ? 0.3 : 0.2)
        }
        var commands = groups.flatMap { $0.result.commands }
        let confidence = groups.map { $0.result.confidence }.min() ?? 0.3
        // «Верни», «развернись», «удали это» при закрытой студии: ни правок, ни выбранного предмета в ней нет — ради этого её не
        // открываем, чтобы человек не потерял экран.
        if !context.studioOpen, let first = commands.first, AssistantRules.needsOpenStudio(first) { return single(.ask(clean), 0.3) }
        commands = AssistantRules.finish(commands, context)
        let steps = commands.map { command in
            var title = AssistantTitles.title(command, en: en, imperial: imperial)
            // «Обои на 15 квадратов»: этому калькулятору нужны периметр и высота — говорим, а не показываем чужие числа как свои.
            if case .calculator(let kind, let values) = command, values.isEmpty, !AssistantText.quantities(all.t).isEmpty { title += AssistantTitles.missing(kind, en: en) }
            return AssistantStep(command: command, title: title)
        }
        return AssistantPlan(said: clean, steps: steps, confidence: confidence)
    }
}

extension AssistantParser {
    /// «Купил 20 мешков цемента», «купил плитку» — трата без суммы: без сети не записываем, а просим назвать, сколько заплатили.
    static func spendWithoutAmount(_ text: String) -> Bool {
        AssistantRules.spendWithoutMoney(AssistantWords(AssistantText.tokens(AssistantText.normalize(text)).filter { $0 != "," }))
    }
}

extension AssistantRules {
    /// Глаголы удаления целыми словами: «удались», «убраться», «выкинул» — не просьба удалить.
    static let deleteWords: Set<String> = ["удали", "удалить", "удалите", "удаляй", "удаляйте", "удалим", "убери", "уберите", "убрать", "убирай",
                                           "убирайте", "уберем", "унеси", "унесите", "унести", "выкинь", "выкиньте", "выкини", "выкинуть", "выкинем",
                                           "выброси", "выбрось", "выбросите", "выбросьте", "выбросить", "выбросим", "снеси", "снесите", "снести",
                                           "снесем", "сломай", "сломайте", "сломать", "delete", "remove", "demolish", "erase"]
    /// «Заложи окно», «заделай проём» — удаление, только если назван проём: «заложить фундамент», «заделать стены»,
    /// «заложи окна в смету» — не удаление.
    static let fillWords: Set<String> = ["заложи", "заложите", "заложить", "заложим", "заделай", "заделайте", "заделать", "заделаем"]
    static let openingStems = ["окн", "окош", "двер", "проем", "арк", "window", "door", "opening", "arch"]
    /// Перед тем, что убирают, нет предлога: «убери вещи с дивана», «мусор у стены» — диван и стена остаются.
    static let deleteAround: Set<String> = ["с", "со", "у", "за", "под", "над", "около", "возле", "из", "от", "на", "в", "во", "к", "по", "между",
                                            "from", "near", "under", "behind", "off", "on", "in", "at", "by", "beside", "next", "to", "between"]
    /// Между предлогом и предметом: «с моего дивана», «from the sofa».
    static let deleteDeterminers: Set<String> = ["the", "a", "an", "this", "that", "my", "our", "your", "его", "ее", "их", "этот", "эту", "это",
                                                 "этого", "этой", "мой", "мою", "моего", "моей", "наш", "нашу", "нашего", "нашей", "твой",
                                                 "твою", "твоего", "твоей", "той", "того"]

    /// Команда о последней правке или о выбранном предмете: в закрытой студии нет ни того ни другого.
    static func needsOpenStudio(_ command: AssistantCommand) -> Bool {
        guard case .studio(let step) = command else { return false }
        switch step {
        case .undo, .redo, .deleteSelected, .duplicateSelected, .rotateSelected: return true
        default: return false
        }
    }

    static func deletes(_ w: AssistantWords) -> Bool {
        if w.t.contains(where: { deleteWords.contains($0) || $0.hasPrefix("демонтир") }) { return true }
        return w.t.contains(where: fillWords.contains) && w.has(openingStems) && !w.has(["смет", "бюджет", "estimate", "budget"])
    }

    /// Часть фразы с глаголом удаления — только удаление: выбранного, предмета, стены или проёма. «Удали рендер», «убери
    /// рулетку», «убери обои», «удали смету», «удали копию» — не рендер, не рулетка, не отделка и не копия: такое разберёт
    /// помощник (без сети — переспросит). И наоборот: удаление без такого глагола («обои удались») — не удаление.
    static func checkedSegment(_ w: AssistantWords, _ ctx: AssistantContext, _ state: AssistantState) -> AssistantSegment? {
        guard let result = segment(w, ctx, state) else { return nil }
        let deleting = deletes(w)
        for command in result.commands {
            let removal: Bool
            switch command {
            // «Удали комнату», «удали гостиную» — удаление комнаты плана (студия): тоже удаление.
            case .studio(.deleteSelected), .studio(.deleteRoom): removal = true
            case .studio(.removeItem) where !deleting && state.lastVerb == "remove":
                continue   // «Убери диван и стол»: глагол сказан в прошлой части.
            case .studio(.removeItem), .studio(.removeWall), .studio(.removeOpening):
                guard !deleting || removalTargetFree(w, command) else { return nil }
                removal = true
            default: removal = false
            }
            if removal != deleting { return nil }
        }
        return result
    }

    /// То, что убирают, названо само, а не через предлог: «убери ковёр» — да; «убери вещи с дивана», «мусор у стены» — нет.
    static func removalTargetFree(_ w: AssistantWords, _ command: AssistantCommand) -> Bool {
        let t = w.t
        let target: Int?
        switch command {
        case .studio(.removeItem): target = mentions(w).first { !isToward(w, $0) }?.start
        case .studio(.removeWall): target = t.firstIndex { word in ["стен", "перегородк", "wall", "partition"].contains { word.hasPrefix($0) } }
        default: return true
        }
        guard var k = target.map({ $0 - 1 }) else { return true }
        while k >= 0, deleteDeterminers.contains(t[k]) { k -= 1 }
        return k < 0 || !deleteAround.contains(t[k])
    }
}

// MARK: - Состояние разбора между частями фразы

private struct AssistantState {
    var studioActive: Bool
    var lastVerb: String? = nil
    var lastRoom: String? = nil
}

private struct AssistantGroup {
    var text: String
    var before: AssistantState
    var result: AssistantSegment
}

private struct AssistantSegment {
    var commands: [AssistantCommand]
    var confidence: Double
    var after: AssistantState
}

// MARK: - Слова фразы

private struct AssistantWords {
    let t: [String]
    init(_ t: [String]) { self.t = t }

    var text: String { t.joined(separator: " ") }
    func has(_ prefixes: [String]) -> Bool { t.contains { w in prefixes.contains { w.hasPrefix($0) } } }
    func word(_ list: [String]) -> Bool { t.contains { list.contains($0) } }
    func index(_ prefixes: [String], from: Int = 0) -> Int? {
        guard from < t.count else { return nil }
        return (from..<t.count).first { i in prefixes.contains { t[i].hasPrefix($0) } }
    }
    func wordIndex(_ list: [String]) -> Int? { t.firstIndex { list.contains($0) } }
    /// Все префиксы встречаются во фразе (порядок любой).
    func all(_ prefixes: [String]) -> Bool { prefixes.allSatisfy { p in t.contains { $0.hasPrefix(p) } } }
    func phrase(_ p: String) -> Bool { (" " + text + " ").contains(" " + p + " ") }
    func starts(_ p: String) -> Bool { (text + " ").hasPrefix(p + " ") }
}

// MARK: - Нормализация, числа, основы слов

private enum AssistantText {
    static func re(_ s: String, _ pattern: String, _ template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return s }
        return regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }

    static let fillers: [String] = [
        "пожалуйста", "слушай", "слушайте", "а можешь", "можешь", "можете", "не мог бы ты", "не могла бы ты",
        "мне нужно", "мне надо", "я хочу", "хочу", "хочется", "давай", "давайте", "ну", "эй", "окей", "ок", "короче", "так",
        "будь добр", "будь добра", "привет", "здравствуй", "здравствуйте", "добрый день", "добрый вечер", "доброе утро",
        "please", "can you", "could you", "would you", "i want to", "i'd like to", "i would like to", "let's", "lets",
        "hey", "ok", "okay", "pls", "i want", "for me", "ой", "вообще", "ка",
    ]
    /// Слова в начале фразы, которые ничего не меняют: «а покажи…», «и сколько…», «ой нет, отмена», «спасибо, теперь открой смету».
    static let leading: Set<String> = ["а", "и", "ой", "вот", "ну", "ах", "спасибо", "ладно", "хорошо", "отлично", "теперь", "тогда", "so", "and", "oh", "thanks", "now", ","]

    /// «Ника, открой смету», «открой смету, Ника» — без обращения: разбору оно мешает узнать место по названию. Имя в самой просьбе
    /// («напомни позвонить Нике», «запиши: Ника приедет в среду») остаётся.
    static func withoutName(_ raw: String, _ name: String) -> String {
        func fold(_ s: Substring) -> String { s.lowercased().replacingOccurrences(of: "ё", with: "е").trimmingCharacters(in: .punctuationCharacters.union(.symbols)) }
        let own = name.split(separator: " ").map(fold).filter { !$0.isEmpty }
        let names = own.isEmpty ? [["ника"], ["макс"], ["nika"], ["max"]] : [own]
        var words = raw.split(whereSeparator: \.isWhitespace)
        for name in names where words.count > name.count {
            let hello = ["привет", "эй", "слушай", "окей", "ок", "hey", "hi", "ok", "okay"].contains(fold(words[0])) ? 1 : 0
            // «Nika 的声音» — «голос Ники», а не обращение к ней.
            if words.count > name.count + hello, words[hello..<(hello + name.count)].map(fold) == name, !words[hello + name.count].hasPrefix("的") {
                words.removeFirst(name.count + hello)
            }
            // В конце — только у просьбы открыть или закрыть: «запиши, звонила Ника» — о ком‑то.
            if words.count > name.count, words.suffix(name.count).map(fold) == name,
               ["откр", "закр", "покаж", "перейд", "зайд", "найд", "сверн", "запуст", "open", "close", "show", "go", "find"].contains(where: { fold(words[0]).hasPrefix($0) }) {
                words.removeLast(name.count)
            }
        }
        return words.joined(separator: " ")
    }

    /// Частые ошибки распознавания речи и слитные написания.
    static let slips: [String: String] = [
        "гостинная": "гостиная", "гостинной": "гостиной", "гостинную": "гостиную", "гостинои": "гостиной",
        "сметту": "смету", "сметта": "смета", "сметы": "сметы", "отскануй": "отсканируй", "отсканирую": "отсканируй",
        "отсканировать": "отсканируй", "сканирнуть": "сканируй", "кравать": "кровать", "кравате": "кровать", "дивон": "диван",
        "калкулятор": "калькулятор", "кулькулятор": "калькулятор", "стяшка": "стяжка", "стяшку": "стяжку", "ламенат": "ламинат",
        "студио": "студия", "студея": "студия", "рендр": "рендер", "рендор": "рендер", "этож": "этаж",
        "этажь": "этаж", "егэрн": "егрн", "егрэн": "егрн", "покаж": "покажи", "постав": "поставь", "поставте": "поставь",
        "поставьте": "поставь", "добавте": "добавь", "добавьте": "добавь", "откройте": "открой", "открои": "открой",
        "посчитаите": "посчитай", "посчитаи": "посчитай", "посчитайте": "посчитай", "рассчитайте": "рассчитай", "расчитай": "рассчитай",
        "щитай": "считай", "плидку": "плитку", "плидка": "плитка", "шкав": "шкаф", "холодилник": "холодильник",
        "телик": "телевизор", "телек": "телевизор", "стиралку": "стиралка", "стиралки": "стиралка", "ванную": "ванную",
        "туалетe": "туалете", "сасуз": "санузел", "обьем": "объем", "обем": "объем", "кино-тур": "кинотур",
        "триде": "3d", "тридэ": "3d", "3д": "3d", "2д": "2d", "3-d": "3d", "дизаин": "дизайн", "дезайн": "дизайн",
        "колькулятор": "калькулятор", "прогуляйсь": "прогуляйся", "рулетко": "рулетка",
        "убраться": "прибраться", "убираться": "прибираться", "уберусь": "приберусь", "уберемся": "приберемся",
    ]

    static func normalize(_ raw: String) -> String {
        var s = raw.lowercased().replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "\u{00a0}", with: " ")
        s = clockTimes(s)
        // «200 ft²», «200 ft.²», «200 ft2», «3 yd³» — площадь и объём, а не футы и ярды; «8 ft 2 in» — футы и дюймы.
        s = re(s, #"(?<!\p{L})(?:(?:ft|feet|foot)\.?\s?²|ft\.?2(?![\d.,]|\s*(?:in|inch|inches)\b))"#, " sqft ")
        s = re(s, #"(?<!\p{L})(?:(?:yd|yards?)\.?\s?³|yd\.?3(?![\d.,]))"#, " cuyd ")
        s = s.replacingOccurrences(of: "²", with: "2").replacingOccurrences(of: "³", with: "3")
        for dash in ["‑", "–", "—", "-", "‐", "_", "/"] { s = s.replacingOccurrences(of: dash, with: " ") }
        s = s.replacingOccurrences(of: "°", with: " градусов ").replacingOccurrences(of: "%", with: " процентов ")
            .replacingOccurrences(of: "₽", with: " руб ").replacingOccurrences(of: "’", with: "'")
        s = AssistantNumber.ungroup(s)
        s = re(s, #"(\d)[,](\d)"#, "$1.$2")
        s = re(s, #"(\d)\s*[xх×\*]\s*(\d)"#, "$1 на $2")
        s = re(s, #"(\d)([^\d\s.,])"#, "$1 $2")
        s = re(s, #"([^\d\s.,])(\d)"#, "$1 $2")
        s = re(s, #"(?<!\d)\.|\.(?!\d)"#, " ")
        s = s.replacingOccurrences(of: ",", with: " , ")
        s = re(s, #"[!?;:()«»"„“”\[\]{}…+=#@*]"#, " ")
        s = re(s, #"\s+"#, " ").trimmingCharacters(in: .whitespaces)
        var padded = " " + s + " "
        let phrases: [(String, String)] = [
            ("3 d", "3d"), ("3 д", "3d"), ("три д", "3d"), ("тре д", "3d"), ("три de", "3d"), ("2 d", "2d"), ("2 д", "2d"), ("два д", "2d"),
            ("кв м", "м2"), ("кв метров", "м2"), ("кв метра", "м2"), ("кв метр", "м2"), ("квадратных метров", "м2"),
            ("квадратных метра", "м2"), ("квадратный метр", "м2"), ("метров квадратных", "м2"), ("метра квадратных", "м2"),
            ("м 2", "м2"), ("m 2", "м2"), ("м кв", "м2"), ("square meters", "м2"), ("square metres", "м2"), ("square meter", "м2"),
            ("sq m", "м2"), ("sq meters", "м2"), ("sqm", "м2"), ("м 3", "м3"), ("m 3", "м3"), ("кубических метров", "м3"),
            ("кубических метра", "м3"), ("кубометров", "м3"), ("кубометра", "м3"), ("кубометр", "м3"), ("кубов", "м3"),
            ("куба", "м3"), ("куб", "м3"), ("cubic meters", "м3"), ("cubic metres", "м3"),
            ("square feet", "ft2"), ("square foot", "ft2"), ("sq feet", "ft2"), ("sq ft", "ft2"), ("sqft", "ft2"), ("квадратных футов", "ft2"),
            ("cubic yards", "yd3"), ("cubic yard", "yd3"), ("cuyd", "yd3"),
            ("кино тур", "кинотур"), ("кино прогулка", "кинопрогулка"), ("кино прогулку", "кинопрогулка"), ("кино прогулки", "кинопрогулка"),
            ("фасад и участок", "фасадиучасток"), ("а также", "и"), ("а еще", "и"), ("и еще", "и"), ("после этого", "потом"),
            ("и потом", "потом"), ("а потом", "потом"), ("and then", "then"), ("after that", "then"),
            ("o'clock", "oclock"), ("т в", "тв"),
        ]
        for (from, to) in phrases { padded = padded.replacingOccurrences(of: " " + from + " ", with: " " + to + " ") }
        for filler in fillers.sorted(by: { $0.count > $1.count }) {
            while padded.contains(" " + filler + " ") { padded = padded.replacingOccurrences(of: " " + filler + " ", with: " ") }
        }
        var words = padded.split(separator: " ").map { slips[String($0)] ?? String($0) }
        while words.count > 1, leading.contains(words[0]) { words.removeFirst() }
        return words.joined(separator: " ")
    }

    /// «14:00» → «14 часов», «7:30» → «7.5 часов» (время суток, а не два числа).
    static func clockTimes(_ s: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"(?<![\d.,:])(\d{1,2}):(\d{2})(?![\d:])"#) else { return s }
        let out = NSMutableString(string: s)
        for m in regex.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
            guard let h = Double(out.substring(with: m.range(at: 1))), let mins = Double(out.substring(with: m.range(at: 2))), h <= 24, mins < 60 else { continue }
            let value = h + mins / 60
            let text = value.rounded() == value ? String(Int(value)) : String(format: "%.2f", value).replacingOccurrences(of: "0+$", with: "", options: .regularExpression)
            out.replaceCharacters(in: m.range, with: " " + text + " часов ")
        }
        return out as String
    }

    static func tokens(_ s: String) -> [String] { s.split(separator: " ").map(String.init).filter { !$0.isEmpty } }

    /// Делит на части по «и», «потом», «затем», запятой (и английским and / then).
    static func split(_ s: String) -> [String] {
        let separators: Set<String> = [",", "и", "потом", "затем", "then", "and", "плюс"]
        var parts: [String] = [], current: [String] = []
        for w in tokens(s) {
            if separators.contains(w) { if !current.isEmpty { parts.append(current.joined(separator: " ")); current = [] } }
            else { current.append(w) }
        }
        if !current.isEmpty { parts.append(current.joined(separator: " ")) }
        return parts
    }

    /// Основа русского слова: «гостиной» → «гостин», «диваном» → «диван».
    static func stem(_ w: String) -> String {
        let ends = ["иями", "ями", "ами", "ого", "его", "ому", "ему", "ыми", "ими", "ой", "ей", "ую", "юю", "ая", "яя", "ое", "ее", "ые",
                    "ие", "ый", "ий", "ом", "ем", "ам", "ям", "ах", "ях", "ов", "ев", "ью", "а", "я", "о", "е", "у", "ю", "ы", "и", "ь", "й"]
        for e in ends where w.hasSuffix(e) && w.count - e.count >= 3 { return String(w.dropLast(e.count)) }
        return w
    }

    // Числа словами
    static let small: [String: Double] = {
        var map: [String: Double] = [
            "ноль": 0, "нуль": 0, "один": 1, "одна": 1, "одно": 1, "одну": 1, "одного": 1, "одной": 1, "два": 2, "две": 2, "двух": 2,
            "три": 3, "трех": 3, "четыре": 4, "четырех": 4, "пять": 5, "пяти": 5, "шесть": 6, "шести": 6, "семь": 7, "семи": 7,
            "восемь": 8, "восьми": 8, "девять": 9, "девяти": 9, "десять": 10, "десяти": 10, "одиннадцать": 11, "двенадцать": 12,
            "тринадцать": 13, "четырнадцать": 14, "пятнадцать": 15, "шестнадцать": 16, "семнадцать": 17, "восемнадцать": 18,
            "девятнадцать": 19, "двадцать": 20, "двадцати": 20, "тридцать": 30, "тридцати": 30, "сорок": 40, "сорока": 40,
            "пятьдесят": 50, "пятидесяти": 50, "шестьдесят": 60, "шестидесяти": 60, "семьдесят": 70, "семидесяти": 70,
            "восемьдесят": 80, "восьмидесяти": 80, "девяносто": 90, "сто": 100, "ста": 100, "двести": 200, "двухсот": 200,
            "триста": 300, "трехсот": 300, "четыреста": 400, "пятьсот": 500, "шестьсот": 600, "семьсот": 700, "восемьсот": 800,
            "девятьсот": 900, "полтора": 1.5, "полторы": 1.5, "полутора": 1.5,
            "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
            "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18,
            "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
        ]
        for (w, v) in map where w.hasSuffix("надцать") { map[String(w.dropLast(1)) + "и"] = v }
        return map
    }()
    static let multipliers: [String: Double] = [
        "тысяча": 1000, "тысячи": 1000, "тысяч": 1000, "тысячу": 1000, "тыс": 1000, "тыщ": 1000, "тыщи": 1000, "тысячами": 1000,
        "thousand": 1000, "thousands": 1000, "миллион": 1_000_000, "миллиона": 1_000_000, "миллионов": 1_000_000, "млн": 1_000_000,
        "million": 1_000_000, "millions": 1_000_000, "лям": 1_000_000, "ляма": 1_000_000,
        "лямов": 1_000_000, "лямы": 1_000_000, "тыщу": 1000, "косарь": 1000, "косаря": 1000, "косарей": 1000, "полмиллиона": 500_000,
        "миллиард": 1_000_000_000, "миллиарда": 1_000_000_000, "миллиардов": 1_000_000_000, "млрд": 1_000_000_000, "billion": 1_000_000_000,
    ]

    static func isDigits(_ w: String) -> Bool { w.first?.isNumber == true && Double(w) != nil }

    /// Читает число с позиции i: «20», «20 000», «двадцать пять», «полтора миллиона», «две с половиной тысячи», «20 к».
    static func readNumber(_ t: [String], _ i: Int) -> (value: Double, next: Int)? {
        var j = i, total = 0.0, current = 0.0, any = false, lastDigits = 0, lastMultiplier = 0.0
        while j < t.count {
            let w = t[j]
            if isDigits(w), let d = Double(w) {
                if any {
                    if lastDigits > 0 && lastDigits <= 3 && w.count == 3 && !w.contains(".") { current = current * 1000 + d; lastDigits = 3; j += 1; continue }
                    // «7 тыщ 500» — хвост после множителя.
                    if lastDigits == 0, current == 0, lastMultiplier > 0, d < lastMultiplier, d.rounded() == d {
                        current = d; lastDigits = w.count; j += 1; continue
                    }
                    break
                }
                current = d; any = true; lastDigits = w.contains(".") ? 99 : w.count; j += 1; continue
            }
            if let v = small[w] {
                if any && (lastDigits > 0 || (current.truncatingRemainder(dividingBy: 10) != 0 && v < 10) || v >= 100 && current >= 100) { break }
                current += v; any = true; lastDigits = 0; j += 1; continue
            }
            if w == "hundred" && any { current = max(current, 1) * 100; lastDigits = 0; j += 1; continue }
            if let m = multipliers[w] ?? ((w == "к" || w == "k") && lastDigits > 0 ? 1000 : nil) {
                if !any && (w == "к" || w == "k") { break }
                if lastMultiplier > 0, m >= lastMultiplier { break }
                total += (current == 0 ? 1 : current) * m; current = 0; any = true; lastDigits = 0; lastMultiplier = m; j += 1; continue
            }
            if any, w == "с" || w == "and", j + 1 < t.count {
                if t[j + 1].hasPrefix("половин") { current += 0.5; j += 2; continue }
                if w == "and", j + 2 < t.count, t[j + 1] == "a", t[j + 2] == "half" { current += 0.5; j += 3; continue }
            }
            break
        }
        // «миллион двести» — в разговоре это 1,2 млн (тысячи подразумеваются).
        if lastMultiplier >= 1_000_000, current > 0, current < 1000 { current *= 1000 }
        return any ? (total + current, j) : nil
    }

    static func unit(_ w: String) -> String? {
        switch w {
        case "м", "м.", "метр", "метра", "метров", "метре", "метрах", "метрами", "m", "meter", "meters", "metre", "metres": return "m"
        case "м2", "квадрат", "квадрата", "квадратов", "квадратах", "квадратами", "квадратных", "квадратные", "кв", "square": return "m2"
        case "м3", "кубы", "кубах", "кубами", "cubic": return "m3"
        case "см", "сантиметр", "сантиметра", "сантиметров", "cm", "centimeter", "centimeters", "centimetres": return "cm"
        case "мм", "миллиметр", "миллиметра", "миллиметров", "mm", "millimeter", "millimeters", "millimetres": return "mm"
        case "ft", "feet", "foot", "фут", "фута", "футов": return "ft"
        case "inch", "inches", "дюйм", "дюйма", "дюймов": return "in"
        case "yd", "yard", "yards", "ярд", "ярда", "ярдов": return "yd"
        case "ft2": return "ft2"
        case "yd3": return "yd3"
        case "л", "литр", "литра", "литров", "liter", "liters", "litre", "litres", "l": return "l"
        case "градус", "градуса", "градусов", "degree", "degrees", "deg": return "deg"
        case "час", "часа", "часов", "hour", "hours", "oclock", "h": return "hour"
        case "шт", "штук", "штуки", "штука", "pcs", "pieces", "piece", "свай", "сваи", "сваю", "стержней", "стержня", "стержень",
             "прутков", "прутка", "pile", "piles", "bars", "bar": return "pcs"
        case "слой", "слоя", "слоев", "слоях", "layer", "layers", "coat", "coats": return "layer"
        case "руб", "рубль", "рубля", "рублей", "р", "rub", "rubles", "roubles": return "rub"
        case "процентов", "процента", "процент", "percent": return "pct"
        default: return nil
        }
    }

    static func label(_ w: String) -> String? {
        let map: [(String, String)] = [("длин", "length"), ("length", "length"), ("long", "length"), ("ширин", "width"), ("width", "width"),
                                       ("wide", "width"), ("высот", "height"), ("height", "height"), ("high", "height"), ("tall", "height"),
                                       ("толщин", "thickness"), ("толщ", "thickness"), ("thick", "thickness"), ("диаметр", "diameter"),
                                       ("diameter", "diameter"), ("угол", "angle"), ("угл", "angle"), ("уклон", "angle"), ("наклон", "angle"),
                                       ("angle", "angle"), ("pitch", "angle"), ("площад", "area"), ("area", "area"), ("объем", "volume"),
                                       ("volume", "volume")]
        return map.first { w.hasPrefix($0.0) }?.1
    }

    /// Американские единицы → множитель до метрических и метрическая единица.
    /// После «8 ft 2 in»: «long», «to the left», «from the wall» — «in» значит дюймы, а не «в».
    static let afterInches: Set<String> = ["long", "wide", "high", "tall", "deep", "thick", "and", "by", "на", "to", "toward", "towards",
                                           "left", "right", "forward", "back", "closer", "away", "from", "up", "down", "off"]
    static let imperialUnits: [String: (Double, String)] = ["ft": (0.3048, "m"), "in": (0.0254, "m"), "yd": (0.9144, "m"),
                                                            "ft2": (0.09290304, "m2"), "yd3": (0.764554857984, "m3")]

    struct Quantity {
        var value: Double
        var unit: String?
        var label: String?
        var second: Double?
        var start: Int
        var end: Int
    }

    static func quantities(_ t: [String]) -> [Quantity] {
        var result: [Quantity] = []
        var i = 0
        while i < t.count {
            guard let (value, next) = readNumber(t, i) else { i += 1; continue }
            var q = Quantity(value: value, unit: nil, label: nil, second: nil, start: i, end: next)
            var j = next
            if j < t.count, let u = unit(t[j]) {
                q.unit = u; j += 1
                if u == "m", j < t.count, unit(t[j]) == "m2" { q.unit = "m2"; j += 1 }
                // «12 feet 6 inches» — одна длина.
                // «12 feet 6 inches»; «8 ft 2 in», «2 ft 6 in to the left» — «in» здесь дюймы, если дальше конец фразы, размер или куда.
                if u == "ft", j < t.count, let (inches, n) = readNumber(t, j), n < t.count,
                   unit(t[n]) == "in" || t[n] == "in" && (n + 1 == t.count || AssistantText.afterInches.contains(t[n + 1])) {
                    q.value += inches / 12; j = n + 1
                }
            }
            if j + 1 < t.count, ["на", "x", "х", "by"].contains(t[j]), let (v2, n2) = readNumber(t, j + 1) {
                q.second = v2; j = n2
                if j < t.count, let u = unit(t[j]) { if q.unit == nil { q.unit = u }; j += 1 }
            }
            for back in [i - 1, i - 2, i - 3] where back >= 0 {
                if let l = label(t[back]) { q.label = l; break }
                if !["в", "на", "с", "of", "is", "в", "по", "-", "for", "about", "около", "примерно", "где", "то"].contains(t[back]) && unit(t[back]) == nil { break }
            }
            if q.label == nil, j < t.count, let l = label(t[j]), j + 1 >= t.count || readNumber(t, j + 1) == nil { q.label = l; j += 1 }
            // Футы, дюймы, ярды → метры: дальше всё считается в метрах.
            if let u = q.unit, let (factor, metric) = imperialUnits[u] {
                q.value *= factor
                q.second = q.second.map { $0 * factor }
                q.unit = metric
            }
            q.end = j
            result.append(q)
            i = max(j, i + 1)
        }
        return result
    }

    static func money(_ v: Double, en: Bool) -> String {
        let n = number(v, en: en)
        return en ? "₽\(n)" : "\(n) ₽"
    }

    static func number(_ v: Double, en: Bool) -> String {
        if v.rounded() == v, abs(v) < 1e15 {
            let digits = String(Int(abs(v)))
            var out = ""
            for (k, ch) in digits.enumerated() {
                if k > 0 && (digits.count - k) % 3 == 0 { out.append(en ? "," : " ") }
                out.append(ch)
            }
            return (v < 0 ? "-" : "") + out
        }
        var s = String(format: "%.2f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return en ? s : s.replacingOccurrences(of: ".", with: ",")
    }
}

// MARK: - Правила

/// Стена, названная буквой: «стена Б» — сторона контура 1 → номер 101. Какая это стена плана, знает открытая комната (`WallNames`).
enum WallLetters {
    static let base = 100
    private static let ru = ["А", "Б", "В", "Г", "Д", "Е", "Ж", "З", "И", "К", "Л", "М", "Н", "О", "П", "Р"]
    private static let en = ["A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O", "P"]

    /// Номер сказанной буквы: «б» → 1, «c» → 2; nil — не буква стены.
    static func index(_ word: String) -> Int? {
        let letter = word.uppercased()
        return ru.firstIndex(of: letter) ?? en.firstIndex(of: letter)
    }

    /// Как назвать стену человеку: «Б» по коду буквы, «2» — по номеру.
    static func name(_ number: Int, en english: Bool) -> String {
        let list = english ? en : ru
        return list.indices.contains(number - base) ? list[number - base] : String(number)
    }
}

private enum AssistantRules {
    // Глаголы и словари
    static let openVerbs = ["открой", "открыть", "откро", "покажи", "показать", "перейди", "перейти", "зайди", "зайти", "иди", "запусти",
                            "запустить", "включи", "давай", "вернись", "вернуться", "переключи", "open", "show", "go", "launch", "start", "switch"]
    static let addVerbs = ["поставь", "постави", "добав", "размест", "положи", "повес", "установ", "постав", "вставь", "put", "add", "place", "insert"]
    static let calcVerbs = ["посчита", "подсчита", "рассчита", "просчита", "сосчита", "расчет", "расчит", "калькулятор", "сколько", "считай",
                            "calculat", "compute", "estimate", "how"]

    static func isCancel(_ w: AssistantWords) -> Bool {
        let vocabulary: Set<String> = ["стоп", "отмена", "хватит", "не", "надо", "нужно", "все", "прекрати", "останови", "остановись", "замолчи",
                                       "stop", "cancel", "never", "mind", "nevermind", "enough", "quit", "забудь", "отбой", "передумал", "передумала", "нет", "no"]
        guard w.t.count <= 3, w.t.allSatisfy({ vocabulary.contains($0) }) else { return false }
        return w.word(["стоп", "отмена", "хватит", "прекрати", "останови", "остановись", "замолчи", "stop", "cancel", "never", "nevermind",
                       "enough", "quit", "забудь", "отбой", "передумал", "передумала"]) || w.text == "не надо" || w.text == "не нужно"
    }

    // MARK: Объект: бюджет, трата, задача, запись (как VoiceAction)

    static let spendItems: [(String, [String])] = [
        ("Отделка", ["плитк", "плиток", "плиточ", "клей", "краск", "обо", "ламинат", "штукатур", "отделк", "шпакл", "tile", "paint", "wallpaper", "laminate"]),
        ("Кровля", ["кровл", "крыш", "черепиц", "roof"]), ("Фундамент", ["фундамент", "бетон", "арматур", "concrete", "foundation", "rebar"]),
        ("Инженерия", ["электрик", "кабел", "труб", "сантех", "котел", "wiring", "plumb", "pipe", "boiler"]), ("Фасад", ["фасад", "сайдинг", "facade", "siding"]),
        ("Коробка", ["коробк", "кирпич", "газобетон", "блок", "брус", "brick", "block", "timber"]),
        ("Доставка и техника", ["доставк", "техник", "кран", "экскаватор", "delivery", "crane", "excavator"]),
    ]

    /// Только прошедшее: «потратил», «заплатили», «купила». «Хочу потратить», «надо купить» — не трата.
    static let spendVerbs = ["потратил", "потрачен", "оплатил", "заплатил", "купил", "отдал", "spent", "paid", "bought", "purchased"]

    /// Слова сразу после суммы: «4500 на плитку», «20 тысяч за окна», «3500 сегодня». После количества — «20 мешков», «3 банки».
    static let afterMoney: Set<String> = [",", "на", "за", "в", "во", "у", "с", "со", "из", "от", "для", "под", "и", "а", "но", "уже", "всего",
                                          "итого", "сегодня", "вчера", "позавчера", "утром", "днем", "вечером", "наличными", "наличкой", "налом",
                                          "картой", "переводом", "потом", "затем", "плюс", "on", "for", "at", "in", "to", "from", "by", "with",
                                          "and", "then", "today", "yesterday", "already", "total", "cash", "card"]
    /// То, что считают штуками, а не рублями: «20 мешков цемента», «3 банки краски», «2 тысячи кирпичей».
    static let countStems = ["мешк", "мешок", "мешоч", "банк", "банок", "рулон", "лист", "пачк", "пачек", "упаков", "ведр", "ведер", "штук",
                             "кирпич", "блок", "доск", "досок", "плитк", "плиток", "панел", "тонн", "кг", "килограм", "грамм", "бутыл", "канистр",
                             "паллет", "поддон", "комплект", "набор", "секци", "радиатор", "светильник", "розет", "выключател",
                             "bag", "cans", "roll", "sheet", "pack", "box", "bucket", "brick", "block", "board", "plank", "tile", "panel",
                             "tons", "tonne", "kg", "kilo", "bottle", "pallet", "piece", "per", "each", "apiece"]
    /// После числа — дата, срок, этаж, комнаты: «в 2024 году», «за 3 дня», «5 декабря», «на 2 этаж», «на 3 комнаты» — не деньги.
    static let notMoneyStems = ["год", "месяц", "минут", "секунд", "январ", "феврал", "апрел", "июн", "июл",
                                "август", "сентябр", "октябр", "ноябр", "декабр", "этаж", "комнат", "спал", "квартир", "year",
                                "day", "week", "month", "minute", "januar", "februar", "april", "june", "july", "august", "septemb", "octob",
                                "novemb", "decemb", "floor", "storey", "room", "bedroom", "people", "person"]
    /// Целые слова, не основы: «5000 человеку», «5000 летом», «5000 неделю назад» — это деньги.
    static let notMoneyWords: Set<String> = ["лет", "неделя", "недели", "недель", "неделе", "неделях", "человек", "человека",
                                             "день", "дня", "дней", "дню", "дни", "днях", "марта", "март", "мая", "май", "раз", "раза", "time",
                                             "times", "march", "may", "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    /// «500 рублей за мешок», «за штуку», «за квадрат» — цена одной штуки, а не сколько заплатили.
    static let perUnit: Set<String> = ["штуку", "шт", "мешок", "банку", "рулон", "лист", "пачку", "упаковку", "ведро", "квадрат", "метр", "м",
                                       "м2", "м3", "кубометр", "тонну", "кг", "килограмм", "доску", "единицу", "каждый", "каждую", "каждое",
                                       "каждая", "each", "piece", "unit", "bag", "can", "roll", "sheet", "pack", "box", "bucket"]

    /// Суммы денег: с «руб» и «₽» или без единицы — но не количество («купил 20 мешков») и не цена штуки («по 500»).
    /// Голое число без «тысяч» меньше 1000 перед словом («заплатил 800 сантехнику») — тоже не сумма: переспросит помощник.
    static func moneyAmounts(_ w: AssistantWords) -> [AssistantText.Quantity] {
        let t = w.t
        return AssistantText.quantities(t).filter { q in
            guard q.value > 0, q.unit == nil || q.unit == "rub" else { return false }
            if q.start > 0, ["по", "per", "each", "at"].contains(t[q.start - 1]) { return false }
            // «Пол миллиона», «пару тысяч» — сумма не названа точно: переспросит помощник. «На пол 50 тысяч» — это пол, сумма названа.
            let head = t[q.start] == "a" && q.start + 1 < t.count ? q.start + 1 : q.start   // “a million”
            var before = q.start - 1
            if before > 0, t[before] == "a" { before -= 1 }                                 // “half a million”
            if before >= 0, AssistantText.multipliers[t[head]] != nil,
               ["пол", "пару", "пара", "несколько", "много", "half", "couple", "few", "several"].contains(t[before]) { return false }
            guard let number = AssistantText.readNumber(t, q.start) else { return false }
            let next = number.next + (q.unit == "rub" ? 1 : 0)
            guard next < t.count else { return true }
            let word = t[next]
            if countStems.contains(where: { word.hasPrefix($0) }) { return false }
            if notMoneyWords.contains(word) || notMoneyStems.contains(where: { word.hasPrefix($0) }) {
                // «Заплатил 5000 месяц назад» — когда заплатили, а не сколько месяцев («50 тысяч 2 недели назад» — не угадываем).
                guard next + 1 < t.count, ["месяц", "год", "день"].contains(word), t[next + 1] == "назад" else { return false }
            }
            if word == "за" || word == "for", next + 1 < t.count, perUnit.contains(t[next + 1]) { return false }
            if q.unit == "rub" || afterMoney.contains(word) { return true }
            let spoken = t[q.start..<number.next].contains { AssistantText.multipliers[$0] != nil || $0 == "к" || $0 == "k" }
            return spoken || q.value >= 1000
        }
    }

    static func spendItem(_ w: AssistantWords) -> String? { spendItems.first { _, stems in w.has(stems) }?.0 }

    /// «Купил 20 мешков цемента», «купил плитку» — покупка без суммы и без другой команды («…посчитай, сколько ещё нужно» — расчёт).
    static func spendWithoutMoney(_ w: AssistantWords) -> Bool {
        w.has(spendVerbs) && !w.has(["бюджет", "budget"]) && spendAmount(w) == nil && !w.has(openVerbs) && !w.has(calcVerbs) && !w.has(addVerbs)
    }

    /// Вопрос о деньгах, а не запись: «сколько я потратил за 3 дня», «что я купил вчера», «какой у меня бюджет?».
    static func moneyQuestion(_ w: AssistantWords, raw: String) -> Bool {
        looksLikeQuestion(w, raw: raw) || w.t.first == "сколько" || w.t.starts(with: ["how", "much"]) || w.t.starts(with: ["how", "many"])
    }

    /// Сколько заплатили: «4500 на плитку», «20 тысяч за окна»; «20 мешков по 450» — 9 000. nil — суммы нет (переспросят).
    static func spendAmount(_ w: AssistantWords) -> Double? {
        if let first = moneyAmounts(w).first { return first.value }
        let t = w.t
        var count: Double?
        var price: Double?
        for q in AssistantText.quantities(t) where q.value > 0 {
            guard let number = AssistantText.readNumber(t, q.start) else { continue }
            let next = number.next < t.count ? t[number.next] : ""
            if q.start > 0, ["по", "at"].contains(t[q.start - 1]) {
                // «По 450», «по 450 рублей» — цена штуки; «по 50 кг», «по 3 метра» — не цена.
                guard q.unit == nil || q.unit == "rub", !countStems.contains(where: { next.hasPrefix($0) }), price == nil else { return nil }
                // «Мешки по 50», «банки по 10» без «рублей» — скорее килограммы и литры, чем цена: пусть переспросят.
                let spoken = t[q.start..<number.next].contains { AssistantText.multipliers[$0] != nil || $0 == "к" || $0 == "k" }
                guard q.unit == "rub" || spoken || q.value >= 100 else { return nil }
                price = q.value
            } else if q.unit == "pcs" || q.unit == nil && countStems.contains(where: { next.hasPrefix($0) }) {
                guard count == nil else { return nil }
                count = q.value
            }
        }
        guard let count, let price else { return nil }
        return count * price
    }

    static let budgetNouns: Set<String> = ["бюджет", "бюджета", "бюджете", "бюджету", "бюджетом", "budget"]
    /// Перед словом «бюджет» — не новый бюджет: «из бюджета», «вышли за бюджет», «в рамках бюджета», «сверх бюджета».
    static let budgetBefore: Set<String> = ["из", "от", "за", "сверх", "в", "во", "по", "вне", "без", "рамках", "пределах", "from", "over", "of",
                                            "beyond", "within", "in", "under", "out", "above"]
    /// Изменение или остаток, а не новый бюджет: «увеличь бюджет на 100 тысяч», «превысили бюджет», «осталось от бюджета».
    static let budgetChanges = ["увелич", "уменьш", "добав", "прибав", "убав", "сократ", "урез", "подним", "подня", "сниз", "сниж", "вышл", "выход",
                                "выйд", "превыс", "превыш", "перерасход", "остал", "остат", "increas", "decreas", "rais", "lower", "exceed",
                                "overspen", "remain"]
    /// Новая цель «до N»: подними, увеличь, уменьши, сократи бюджет до…
    static let budgetMoves = ["увелич", "уменьш", "подним", "подня", "сниз", "сниж", "сократ", "урез", "increas", "decreas", "rais", "lower"]
    /// Остаток и перерасход — не цель: «осталось до…», «превысили…».
    static let budgetLeft = ["вышл", "выход", "выйд", "превыс", "превыш", "перерасход", "остал", "остат", "exceed", "overspen", "remain",
                             "добав", "прибав", "убав"]

    /// «Бюджет 2 миллиона», «поставь бюджет 3 млн», «лимит бюджета 500 тысяч» — новый бюджет объекта (наибольшая сумма фразы).
    /// Не бюджет: трата («заплатил из бюджета 20 тысяч»), «вышли за бюджет», «увеличь бюджет на…», «бюджетная плитка».
    static func budgetValue(_ w: AssistantWords) -> Double? {
        let t = w.t
        guard let at = t.firstIndex(where: budgetNouns.contains), !w.has(spendVerbs) else { return nil }
        if at > 0, budgetBefore.contains(t[at - 1]) { return nil }
        let amounts = moneyAmounts(w)
        guard w.has(budgetChanges) || w.word(["over", "left", "cut", "плюс", "минус", "plus", "minus"]) else { return amounts.map(\.value).max() }
        // «Подними бюджет до 3 миллионов», “cut the budget to 2 million” — новая цель; «увеличь на 100 тысяч» — нет.
        guard w.has(budgetMoves) || w.word(["cut"]), !w.has(budgetLeft), !w.word(["over", "left", "плюс", "минус", "plus", "minus"]),
              amounts.count == 1, let target = amounts.first, target.start > 0, ["до", "to"].contains(t[target.start - 1]) else { return nil }
        return target.value
    }

    /// О деньгах, но правилами не записать: «хочу потратить 50 тысяч», «увеличь бюджет на 100 тысяч», «бюджет пол миллиона».
    /// Не калькулятор и не студия — разберёт помощник (без сети — переспросит).
    static func aboutMoney(_ w: AssistantWords) -> Bool {
        guard !AssistantText.quantities(w.t).isEmpty, !w.has(openVerbs), !w.has(calcVerbs), !w.has(addVerbs) else { return false }
        return w.has(spendVerbs) || w.has(["потрат", "трат", "spend"]) || w.t.contains(where: budgetNouns.contains)
    }

    /// «Потратил 20 тысяч на плитку и 5 тысяч на клей» — по трате на каждую часть, где есть своя сумма.
    static func objects(_ raw: String, _ w: AssistantWords, normalized: String) -> [AssistantCommand]? {
        if w.has(spendVerbs), !w.has(["бюджет", "budget"]), !moneyQuestion(w, raw: raw) {
            let parts = AssistantText.split(normalized).map { AssistantWords(AssistantText.tokens($0)) }
            if parts.count > 1, parts.allSatisfy({ spendAmount($0) != nil }) {
                return parts.compactMap { part in spendAmount(part).map { .spend($0, item: spendItem(part) ?? spendItem(w)) } }
            }
        }
        return object(raw, w).map { [$0] }
    }

    /// «Это квартира на 7 этаже», «у меня дом», «это офис», «this is an apartment on the 7th floor» — тип объекта.
    /// Тип строкой (apartment / house / premises): тест помощника собирает только этот файл.
    static func objectKind(_ w: AssistantWords) -> AssistantCommand? {
        let t = w.t
        guard !t.isEmpty, t.count <= 10 else { return nil }
        let names: [(String, Set<String>)] = [
            ("apartment", ["квартира", "однушка", "двушка", "трешка", "студия", "apartment", "flat", "condo"]),
            ("house", ["дом", "дача", "коттедж", "таунхаус", "дуплекс", "house", "cottage", "townhouse"]),
            ("premises", ["офис", "магазин", "кафе", "помещение", "салон", "ресторан", "office", "shop", "store", "cafe", "premises"])
        ]
        guard let at = t.firstIndex(where: { token in names.contains { $0.1.contains(token) } }),
              let kind = names.first(where: { $0.1.contains(t[at]) })?.0 else { return nil }
        let ordinals: [(String, Int)] = [
            ("одиннадцат", 11), ("двенадцат", 12), ("тринадцат", 13), ("четырнадцат", 14), ("пятнадцат", 15), ("шестнадцат", 16),
            ("семнадцат", 17), ("восемнадцат", 18), ("девятнадцат", 19), ("двадцат", 20), ("перв", 1), ("втор", 2), ("трет", 3),
            ("четверт", 4), ("пят", 5), ("шест", 6), ("седьм", 7), ("восьм", 8), ("девят", 9), ("десят", 10),
            ("first", 1), ("second", 2), ("third", 3), ("fourth", 4), ("fifth", 5), ("sixth", 6), ("seventh", 7), ("eighth", 8),
            ("ninth", 9), ("tenth", 10), ("ground", 1)
        ]
        var floor: Int? = nil
        if let f = t.firstIndex(where: { $0.hasPrefix("этаж") || $0 == "floor" }) {
            for back in 1...2 where f - back >= 0 && floor == nil {
                let word = t[f - back]
                if let n = Int(word), n >= 0, n < 200 { floor = n } else if let hit = ordinals.first(where: { word.hasPrefix($0.0) }) { floor = hit.1 }
            }
        }
        let lead: Set<String> = ["это", "у", "объект", "мой", "моя", "мое", "наш", "наша", "тип", "this", "it", "it's", "its", "my", "our"]
        guard (lead.contains(t[0]) && at <= 4) || (at == 0 && floor != nil) else { return nil }
        // Вся фраза — про тип и этаж: «мой дом в 3d», «наш дом снаружи» — не тип.
        let filler: Set<String> = lead.union(["меня", "is", "s", "a", "an", "on", "the", "на", "в", "этаж", "этаже", "этажа", "floor",
                                              "th", "st", "nd", "rd", "м", "й", "ом", "доме", "здании", "building", "многоэтажке", "новостройке"])
        for (index, token) in t.enumerated() where index != at {
            guard filler.contains(token) || Int(token) != nil || ordinals.contains(where: { token.hasPrefix($0.0) }) else { return nil }
        }
        // «Дом 5» — номер здания.
        if kind == "house", at + 1 < t.count, Int(t[at + 1]) != nil { return nil }
        return .objectKind(kind: kind, floor: kind == "house" ? nil : floor)
    }

    static func object(_ raw: String, _ w: AssistantWords) -> AssistantCommand? {
        if let kind = objectKind(w) { return kind }
        // Вопрос о деньгах («сколько я потратил за 3 дня», «какой у меня бюджет?») — не запись.
        let question = moneyQuestion(w, raw: raw)
        if !question, let value = budgetValue(w) { return .budget(value) }
        if !question, w.has(spendVerbs), let value = spendAmount(w) {
            return .spend(value, item: spendItem(w))
        }
        if w.t.starts(with: ["не", "забыть"]) || w.t.starts(with: ["не", "забудь"]), w.t.count >= 3 {
            return .task(rest(raw, skipping: [], keepTrigger: true))
        }
        let taskTriggers: [[String]] = [["добавь", "в", "задачи"], ["добавь", "в", "список", "задач"], ["запиши", "в", "задачи"], ["в", "задачи"],
                                        ["add", "to", "tasks"], ["добавь", "задачу"], ["добавить", "задачу"], ["создай", "задачу"], ["поставь", "задачу"], ["новая", "задача"], ["задача"], ["задачу"],
                                        ["поставь", "напоминание"], ["создай", "напоминание"], ["добавь", "напоминание"], ["напоминание"], ["set", "a", "reminder", "to"], ["set", "a", "reminder"],
                                        ["напомни"], ["напомнить"], ["add", "a", "task"], ["add", "task"], ["new", "task"], ["task"], ["remind", "me", "to"],
                                        ["remind", "me"], ["todo"]]
        for trigger in taskTriggers where w.t.starts(with: trigger) {
            return .task(rest(raw, skipping: trigger, keepTrigger: false))
        }
        for verb in ["купить", "позвонить", "заказать", "вызвать", "привезти", "оплатить", "проверить", "buy", "call", "order"] where w.t.first == verb && w.t.count >= 2 {
            return .task(rest(raw, skipping: [], keepTrigger: true))
        }
        if w.t.first == "поручи", w.t.count >= 3 { return .task(rest(raw, skipping: [], keepTrigger: true)) }
        // «Запиши 20 тысяч на плитку», «добавь трату 5000 на клей» — деньги, а не запись в дневник: дальше спросим «Записать?».
        if !question, let value = recordedSpend(w) { return .spend(value, item: spendItem(w)) }
        let noteTriggers: [[String]] = [["запиши", "в", "журнал"], ["запись", "в", "журнал"], ["добавь", "в", "журнал"], ["в", "журнал"],
                                        ["запиши", "заметку"], ["добавь", "заметку"], ["запиши"],
                                        ["запись"], ["заметка"], ["отметь"], ["журнал"], ["note"], ["log"], ["write", "down"]]
        for trigger in noteTriggers where w.t.starts(with: trigger) && w.t.count > trigger.count {
            return .note(rest(raw, skipping: trigger, keepTrigger: false))
        }
        return nil
    }

    /// Сумма в просьбе записать: слово «трата» или «расход» — или «на что, за что» сразу после суммы. «Запиши размеры 3 на 4»,
    /// «запиши 5 на завтра», «запиши в журнал 20 тысяч» — не трата.
    static func recordedSpend(_ w: AssistantWords) -> Double? {
        let first = w.t.first ?? "", noun = w.has(["трат", "расход", "expens"])
        let asks = ["запиши", "запишите", "внеси", "внесите", "добавь", "отметь", "record", "log", "add", "write"].contains(first) || ["трата", "расход", "expense"].contains(first)
        guard asks, !w.has(["бюджет", "задач", "журнал", "дневник", "заметк", "напомин", "закупк", "списо", "списк", "размер", "площад", "длин", "ширин", "высот", "budget", "task", "note", "diary", "list", "size"]) else { return nil }
        let sums = noun ? AssistantText.quantities(w.t).filter { $0.unit == nil || $0.unit == "rub" } : moneyAmounts(w)
        guard let sum = sums.first(where: { $0.second == nil && $0.value >= 1 && $0.value < 1e9 }) else { return nil }
        if noun { return sum.value }
        guard sum.end + 1 < w.t.count, ["на", "за", "for", "on"].contains(w.t[sum.end]), Double(w.t[sum.end + 1]) == nil else { return nil }
        return ["завтра", "сегодня", "послезавтра", "неделю", "пятницу", "понедельник", "вторник", "среду", "четверг", "субботу", "воскресенье", "tomorrow", "today", "monday", "friday"].contains(w.t[sum.end + 1]) ? nil : sum.value
    }

    /// «Надо купить клей», «нужно вызвать электрика» — задача, если это не команда.
    static func fallbackTask(_ raw: String, _ w: AssistantWords) -> AssistantCommand? {
        guard let first = w.t.first, ["надо", "нужно", "need"].contains(first), w.t.count >= 2 else { return nil }
        return .task(rest(raw, skipping: [], keepTrigger: true))
    }

    /// Текст задачи или записи из исходной фразы (регистр сохраняется), без вежливых слов и слова‑команды.
    static func rest(_ raw: String, skipping trigger: [String], keepTrigger: Bool) -> String {
        let original = raw.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        func fold(_ s: String) -> String {
            s.lowercased().replacingOccurrences(of: "ё", with: "е").trimmingCharacters(in: .punctuationCharacters.union(.symbols))
        }
        let skip: Set<String> = ["пожалуйста", "ну", "слушай", "давай", "а", "можешь", "please", "hey", "ok", "окей", "эй", "мне", "так"]
        var i = 0
        while i < original.count, skip.contains(fold(original[i])) { i += 1 }
        if !keepTrigger {
            var k = 0
            while i < original.count, k < trigger.count, fold(original[i]) == trigger[k] { i += 1; k += 1 }
            // «Напомни мне, пожалуйста, позвонить» — «Позвонить».
            while i + 1 < original.count, ["мне", "нам", "пожалуйста", "please", "me"].contains(fold(original[i])) { i += 1 }
        }
        var text = original[i...].joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if text.isEmpty { text = raw.trimmingCharacters(in: .whitespacesAndNewlines) }
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    // MARK: Связь: позвонить или написать своим, магазины рядом

    /// Глаголы звонка и сообщения — повелительные: «позвонить прорабу» (инфинитив) остаётся задачей.
    static let callVerbs: Set<String> = ["позвони", "позвоните", "звони", "звоните", "набери", "наберите", "звякни", "звякните", "вызови",
                                         "вызовите", "свяжись", "свяжитесь", "соедини", "соедините", "call", "phone", "dial", "ring"]
    static let messageVerbs: Set<String> = ["напиши", "напишите", "черкни", "смс", "sms", "эсэмэс", "text", "message"]
    static let sendVerbs: Set<String> = ["отправь", "отправьте", "пошли", "пошлите", "скинь", "скиньте", "send"]

    /// Кому: специальность (Trade.rawValue) — по началу слова и по целым словам («полы», «окон»). Строки, а не Trade:
    /// тест помощника собирает только этот файл.
    static let contactTrades: [(String, [String], [String])] = [
        ("electrician", ["электрик", "электромонтаж", "electrician"], []), ("plumber", ["сантехник", "plumber"], []),
        ("tiler", ["плиточник", "плитк", "кафельщик", "tiler"], []), ("painter", ["маляр", "painter", "decorator"], []),
        ("plasterer", ["штукатур", "plasterer"], []), ("drywall", ["гипсокартон", "drywall"], []),
        ("floorer", ["паркет", "ламинат", "напольн", "floorer", "flooring"], ["пол", "полы", "полам", "полу", "floor", "floors"]),
        ("carpenter", ["плотник", "столяр", "carpenter", "joiner"], []), ("roofer", ["кровельщик", "кровл", "roofer"], []),
        ("mason", ["каменщик", "mason", "bricklayer"], []), ("concrete", ["бетонщик", "бетон"], []),
        ("windows", ["оконщик", "оконн", "окн", "glazier"], ["окон", "windows", "window"]), ("doors", ["дверн", "двер"], ["door", "doors"]),
        ("heating", ["отоплен", "котельщик", "котел", "котла", "котлу", "heating", "hvac"], []),
        ("furniture", ["мебельщик", "мебел", "сборщик", "furniture"], []),
        ("cleaning", ["клининг", "уборщиц", "уборк", "грузчик", "cleaner", "cleaning"], []), ("facade", ["фасадчик", "фасад", "facade"], []),
        ("demolition", ["демонтаж", "demolition"], []),
    ]
    /// Кому: роль (ContactRole.rawValue). «Бригадир» — прораб, а не бригада: порядок важен.
    static let contactRoles: [(String, [String])] = [
        ("foreman", ["прораб", "бригадир", "foreman", "supervisor"]), ("designer", ["дизайнер", "архитектор", "designer", "architect"]),
        ("management", ["управляющ", "управляйк", "домоуправ", "жэк", "тсж", "диспетчер", "management", "concierge"]),
        ("supplier", ["поставщик", "снабжен", "supplier"]), ("store", ["магазин"]),
        ("brigade", ["бригад", "подрядчик", "crew", "contractor", "builders"]), ("master", ["мастер", "handyman", "tradesm", "tradespe", "craftsm", "craftspe"]),
    ]

    /// «Позвони прорабу», «набери электрика», «напиши дизайнеру», «отправь смс сантехнику», «позвони в УК», «call the foreman».
    /// Без роли или специальности («позвони маме») — не команда связи: дальше разберут задачи и вопросы.
    static func contact(_ w: AssistantWords) -> AssistantCommand? {
        guard let first = w.t.first, w.t.count >= 2, w.t.count <= 8 else { return nil }
        let rest = AssistantWords(Array(w.t.dropFirst()))
        let message: Bool
        if callVerbs.contains(first) {
            message = rest.has(["смс", "sms", "сообщени", "message", "text"]) && !rest.has(["позвон", "звон"])
        } else if messageVerbs.contains(first) {
            message = true
        } else if sendVerbs.contains(first), rest.has(["смс", "sms", "сообщени", "message", "text", "весточк"]) {
            message = true
        } else {
            return nil
        }
        // «Напиши задачу электрику», «напиши в журнал, что пришёл плиточник» — это задача или запись, а не сообщение.
        let object = AssistantWords(Array(rest.t.prefix(2)))
        if object.has(["задач", "заметк", "запис", "журнал", "напомин", "task", "note", "remind", "reminder"]) { return nil }
        let trade = contactTrades.first { _, stems, words in rest.has(stems) || rest.word(words) }?.0
        var role = contactRoles.first { _, stems in rest.has(stems) }?.0
        if role == nil, rest.word(["ук"]) { role = "management" }
        if role == nil, rest.word(["store", "shop", "stores", "shops"]) { role = "store" }
        if rest.phrase("building manager") || rest.phrase("property manager") { role = "management" }
        // «Прорабу» и «дизайнеру» — роль важнее того, о чём речь; «мастеру по плитке» — плиточник.
        if let r = role, ["foreman", "designer", "management", "supplier"].contains(r) { return .contact(role: r, trade: nil, message: message) }
        if trade != nil, let r = role, ["master", "brigade"].contains(r) { role = nil }
        guard trade != nil || role != nil else { return nil }
        return .contact(role: role, trade: trade, message: message)
    }

    /// «Найди магазин плитки рядом», «строительный магазин рядом», «где купить ламинат», «find a tile store nearby».
    static func stores(_ w: AssistantWords) -> AssistantCommand? {
        let t = w.t
        guard let first = t.first, t.count <= 10 else { return nil }
        let storeWords: Set<String> = ["store", "stores", "shop", "shops", "гипермаркет", "строймаркет", "стройрынок", "рынок", "базу", "база"]
        let isStore = { (token: String) in token.hasPrefix("магазин") || storeWords.contains(token) }
        let hasStore = t.contains(where: isStore)
        let near = w.has(["рядом", "ближайш", "поблизост", "недалеко", "nearby", "closest", "nearest"]) || w.phrase("near me") || w.word(["near"])
        let find = ["найди", "найдите", "найти", "поищи", "ищи", "покажи", "где", "find", "search", "show", "where", "locate"].contains(first)
        let whereBuy = w.phrase("где купить") || w.phrase("где можно купить") || w.phrase("где взять") || w.phrase("где продается")
            || w.phrase("где продают") || w.phrase("where to buy") || w.phrase("where can i buy") || w.phrase("where do i buy")
        guard whereBuy || hasStore && (near || find) else { return nil }
        let skip: Set<String> = ["найди", "найдите", "найти", "поищи", "ищи", "покажи", "где", "как", "можно", "купить", "взять", "продается", "продают",
                                 "рядом", "ближайший", "ближайшие", "ближайшая", "ближайшее", "ближайших", "поблизости", "недалеко", "от", "объекта",
                                 "меня", "дома", "тут", "здесь", "мне", "нам", "в", "во", "на", "с", "для", "по", "и", "или", "какой", "какие", "нибудь",
                                 "дешевле", "подешевле", "дешево", "недорого", "выгоднее", "открой", "открыть", "cheap", "cheaper", "cheapest", "open", "with",
                                 "строительный", "строительные", "строительного", "строительных", "строительную", "стройматериалов", "стройматериалы",
                                 "хозяйственный", "хозяйственные", "хозтовары",
                                 "find", "search", "show", "where", "locate", "to", "buy", "can", "i", "do", "near", "nearby", "closest", "nearest", "me",
                                 "a", "an", "the", "for", "some", "us", "here", "hardware", "building", "diy", "supply", "supplies"]
        let product = t.filter { !skip.contains($0) && !isStore($0) && Double($0) == nil }
        guard !product.isEmpty else { return .stores(query: nil) }
        let words = product.prefix(4).joined(separator: " ")
        guard hasStore else { return .stores(query: words) }
        let english = t.contains { ["store", "stores", "shop", "shops"].contains($0) }
        return .stores(query: english ? words + " store" : "магазин " + words)
    }

    // MARK: Справка и вопросы

    static func helpTopic(_ w: AssistantWords) -> String? {
        let topics: [(String, [String])] = [("скан", ["скан", "сканир", "отсканир", "лидар", "lidar", "обмер", "scan"]), ("рулетка", ["рулетк", "измер", "мерит", "tape", "measur"]),
                                            ("студия", ["студи", "studio", "мебел", "furniture"]), ("смета", ["смет", "estimate", "quote"]),
                                            ("дизайн", ["дизайн", "design", "рендер", "render"]), ("калькулятор", ["калькулятор", "посчита", "расч", "calculat"]),
                                            ("бюджет", ["бюджет", "трат", "budget", "spend"]), ("голос", ["голос", "помощник", "voice", "assistant"]),
                                            ("дом", ["дом", "house"])]
        return topics.first { _, stems in w.has(stems) }?.0
    }

    static func help(_ w: AssistantWords) -> String?? {
        if w.has(["помощь", "справк", "инструкц", "научи", "обучени", "подсказк", "туториал", "tutorial", "instruction", "guide", "faq"])
            || w.word(["help", "помоги", "помогите"]) && w.t.count <= 3 {
            return .some(helpTopic(w))
        }
        if w.phrase("что ты умеешь") || w.phrase("что умеешь") || w.phrase("что ты можешь") || w.phrase("what can you do") || w.phrase("what do you do") {
            return .some(nil)
        }
        let first = w.t.first ?? ""
        if first == "как" || first == "how" {
            let actions = ["скан", "сканир", "отсканир", "пользова", "работа", "измер", "мерит", "начат", "открыть", "открою", "найти", "поставить",
                           "scan", "use", "measure", "start", "open", "find"]
            if w.t.count <= 6, w.has(actions), !w.has(["выбра", "лучше", "choose", "better", "стоит", "cost"]) {
                let rest = AssistantWords(Array(w.t.dropFirst()))
                return .some(helpTopic(rest) ?? helpTopic(w))
            }
        }
        return nil
    }

    /// «Сколько кубов в куче», «объём кучи песка» — счёт по размерам, работает на любом iPhone; снять камерой — с того же экрана.
    static func pile(_ w: AssistantWords) -> Bool {
        w.has(["куч"]) && w.has(["объем", "куб", "кубов", "кубометр", "сколько"]) && !w.has(["потрат", "стоит", "стоил"])
            || w.all(["pile", "volume"]) || w.all(["pile", "much"]) || w.all(["montón", "volumen"])
    }

    /// Фразы‑вопросы, которые на самом деле — функции приложения.
    static func questionFeature(_ w: AssistantWords) -> String? {
        if pile(w) { return "pile" }
        if w.all(["сколько", "стоит", "дизайн"]) || w.all(["how", "much", "design"]) { return "market" }
        if asksRepairCost(w) { return "fullEstimate" }
        if asksHouseCost(w) { return "houseEstimate" }
        if w.all(["можно", "строит"]) && w.has(["участ", "земл", "дом"]) || w.all(["can", "build"]) && w.has(["plot", "land", "parcel"]) { return "parcel" }
        let first = w.t.first ?? ""
        // «Сколько мы потратили за август», «сколько я заплатил за плитку» — траты; «сколько осталось заплатить плиточнику» — платежи.
        if first == "сколько" || w.starts("how much") {
            if w.has(["потрат", "потрач", "заплатил", "оплатил", "истрат"]) || w.word(["spent", "spend", "paid"]) {
                // «За 3 дня», «в 2024 году» — число за срок назовёт помощник, экран показывает всё сразу.
                return w.t.contains { Double($0) != nil } ? nil : "spending"
            }
            if w.word(["заплатить", "оплатить", "платить", "доплатить", "должен", "должна", "должны", "owe", "pay"]) { return "payments" }
        }
        if ["где", "where", "какой", "which"].contains(first), w.has(["дешевл", "выгодн", "cheaper", "cheapest"]) { return "compareShops" }
        if ["когда", "when"].contains(first), w.has(["закон", "сдач", "сдад", "заверш", "finish", "done"]), w.t.count <= 6 { return "schedule" }
        // «Что сегодня на объекте», «кто сегодня работает», «что просрочено» — на это отвечают «Работы».
        let today = ["что", "кто", "what", "who", "сегодня", "today", "объект", "работ", "стройк", "дела", "план", "будет", "прид", "прие", "нас", "site", "work"]
        if ["что", "кто", "what", "who"].contains(first), w.t.count <= 6, w.has(["просроч", "overdue"])
            || w.has(["сегодня", "today"]) && w.t.allSatisfy({ word in AppGuide.isService(word) || today.contains { word.hasPrefix($0) } }) {
            return AppGuide.tabID(.works)
        }
        return nil
    }

    /// «Сколько стоит построить дом 120 метров», «посчитай строительство дачи» — «Смета дома».
    static func asksHouseCost(_ w: AssistantWords) -> Bool {
        let price = ["сколько", "стоимост", "стоит", "стоить", "цен", "обойд", "посчита", "рассчита", "подсчита", "cost", "price", "much", "calculat"]
        guard w.has(["постро", "строительств", "возве", "build"]), w.has(["дом", "дач", "коттедж", "house", "cottage"]), w.has(price) else { return false }
        let about = price + ["постро", "строительств", "возве", "build", "дом", "дач", "коттедж", "house", "cottage", "будет", "примерн", "под", "ключ", "этаж", "кирпич", "газобетон", "брус",
                             "каркас", "метр", "м2", "м", "квадрат", "ft2", "square", "meter", "storey", "floor", "does", "would", "will", "it", "how"]
        return w.t.allSatisfy { word in AppGuide.isService(word) || Double(word) != nil || about.contains { word.hasPrefix($0) } }
    }

    /// Просьбы, где рядом с местом стоит чужое слово: «добавь замечание, скол на плитке» — не калькулятор плитки, «закрой доступ
    /// сантехнику» — не «закрой», «удали объект» — не предмет студии.
    static func whole(_ w: AssistantWords, _ ctx: AssistantContext) -> AssistantCommand? {
        let head = AssistantWords(Array(w.t.prefix(3)))
        if !head.has(showVerbs), head.has(["замечан", "issue"]) && head.has(["добав", "нов", "запиш", "созда", "сним", "снять", "сфотограф", "сфотк", "add", "new", "create", "photo"])
            || head.has(["сфотограф", "сфотк", "сним", "снять", "photo"])
            && w.has(["замечан", "дефект", "скол", "трещин", "царапин", "брак", "недодел", "недочет", "косяк", "defect", "crack", "scratch"]) {
            return .openFeature("newRemark")
        }
        if w.has(["доступ", "access"]) && w.has(["закр", "убер", "убра", "отключ", "забер", "забра", "отзов", "отозва", "close", "revoke", "remove", "stop"])
            || w.phrase("кто видит") && w.t.count <= 5 {
            return .openFeature("whoSees")
        }
        // Имя, копия и удаление — в «Мои объекты», у самого объекта. В студии «объект» может быть и предметом.
        if !ctx.studioOpen, w.t.count <= 5, w.word(["объект", "объекта", "проект", "проекта", "project"]),
           w.has(["переимен", "назов", "дублир", "скопир", "rename", "duplicate"]) || w.t.contains(where: deleteWords.contains) || w.word(["копию", "copy"]) && w.has(["сдел", "make"]) {
            return .openTab(.objects)
        }
        return nil
    }

    /// «Найди электрика», «нужен сантехник», «посоветуй плиточника» — «Найти мастера». «Вызови электрика» — звонок своему (`contact`).
    static func craftsman(_ w: AssistantWords) -> AssistantCommand? {
        let ask: Set<String> = ["найди", "найдите", "найти", "поищи", "ищу", "нужен", "нужна", "нужны", "подбери", "посоветуй", "порекомендуй", "find", "need"]
        let people = ["электрик", "сантехник", "плиточник", "маляр", "штукатур", "плотник", "столяр", "кровельщик", "каменщик", "бетонщик", "оконщик", "мебельщик", "сборщик",
                      "отделочник", "бригад", "мастер", "подрядчик", "прораб", "electrician", "plumber", "tiler", "painter", "plasterer", "carpenter", "roofer", "handyman", "contractor",
                      "tradesm", "tradespe", "craftsm", "craftspe"]
        // «Найди мастера в приложении» — поиск; «найди магазин» — карта; «need to pay the tradesman» — дело, а не поиск.
        guard w.t.count <= 7, w.t.prefix(2).contains(where: ask.contains), w.t.contains(where: { word in people.contains { word.hasPrefix($0) } }),
              !w.has(["магазин", "store", "shop", "приложени"]), !w.phrase("in the app"), !w.phrase("need to") else { return nil }
        return .openFeature("findMaster")
    }

    /// «Сколько стоит ремонт кухни 9 метров», «посчитай ремонт двушки», «kitchen renovation cost» — экран «Сколько стоит ремонт».
    /// Речь только о ремонте жилья: «сколько стоит ремонт холодильника» — вопрос.
    static func asksRepairCost(_ w: AssistantWords) -> Bool {
        let price = ["сколько", "стоимост", "стоит", "стоить", "цен", "обойд", "посчита", "рассчита", "подсчита", "cost", "price", "much", "calculat"]
        guard w.has(["ремонт", "renovat", "remodel"]), w.has(price) else { return false }
        let about = price + ["ремонт", "будет", "примерн", "черн", "чистов", "космет", "капитальн", "под", "ключ", "квартир", "дом", "дач", "коттедж", "таунхаус", "комнат", "кухн", "ванн", "сануз", "туалет",
                             "спальн", "гостин", "детск", "коридор", "прихож", "однушк", "двушк", "трешк", "студи", "офис", "помещен", "метр", "м2", "м", "квадрат", "ft2",
                             "renovat", "remodel", "apartment", "flat", "house", "home", "room", "kitchen", "bath", "bedroom", "living", "meter", "square", "does", "would", "will",
                             "it", "full", "how"]
        return w.t.allSatisfy { word in AppGuide.isService(word) || Double(word) != nil || about.contains { word.hasPrefix($0) } }
    }

    static func looksLikeQuestion(_ w: AssistantWords, raw: String) -> Bool { raw.contains("?") || isQuestion(w) }

    static func isQuestion(_ w: AssistantWords) -> Bool {
        guard let first = w.t.first else { return false }
        let second = w.t.count > 1 ? w.t[1] : ""
        let costWords = ["стоит", "стоят", "стоить", "стоимост", "цена", "cost", "price"]
        if first == "сколько" || (first == "how" && ["much", "many"].contains(second)) {
            if w.has(costWords) || w.has(["сохнет", "времени", "дней", "длится", "ждать", "long", "time"]) { return true }
            let hasKind = calcKind(w) != nil
            let hasAmount = !AssistantText.quantities(Array(w.t.dropFirst())).isEmpty || w.has(["нужн", "надо", "уйдет", "купить", "расход", "мешк", "банк", "упаков", "need"])
            return !(hasKind && hasAmount)
        }
        let ru = ["почему", "зачем", "какой", "какая", "какое", "какие", "каких", "каким", "какую", "где", "когда", "кто", "чем", "что", "чего", "отчего",
                  "куда", "откуда", "сколько"]
        let enq = ["what", "how", "why", "which", "where", "when", "who", "is", "are", "should", "does", "do", "will", "whats", "what's", "can", "could"]
        if ru.contains(first) || enq.contains(first) { return true }
        if first == "как" { return true }
        if ["можно", "нужно", "надо", "стоит", "правда", "реально", "есть"].contains(first) && second == "ли" { return true }
        if second == "ли" { return true }
        if w.word(["лучше", "better"]) && w.word(["или", "or"]) { return true }
        return false
    }

    // MARK: Части фразы

    /// Часть фразы — только комната («и в кабинете»): повторить последний шаг «поставь» или отделку для неё.
    static func repeatInRoom(_ w: AssistantWords, _ last: AssistantGroup, _ ctx: AssistantContext) -> AssistantGroup? {
        let glue: Set<String> = ["в", "во", "на", "для", "тоже", "также", "еще", "и", "in", "the", "to", "too", "also"]
        let words = w.t.filter { !glue.contains($0) }
        guard !words.isEmpty, words.count <= 2, let room = AssistantRules.room(AssistantWords(words), ctx, exclude: []),
              words.allSatisfy({ AssistantRules.room(AssistantWords([$0]), ctx, exclude: []) != nil }),
              let previous = last.result.commands.last else { return nil }
        let command: AssistantCommand
        switch previous {
        case .studio(.finish(let surface, let query, let r)) where r != nil && r != room: command = .studio(.finish(surface: surface, query: query, room: room))
        case .studio(.add(let kind, let r, let near)) where r != nil && r != room: command = .studio(.add(kind: kind, room: room, near: near))
        default: return nil
        }
        var after = last.result.after
        if case .studio(.add) = command { after.lastRoom = room }
        return AssistantGroup(text: w.text, before: last.result.after, result: AssistantSegment(commands: [command], confidence: last.result.confidence, after: after))
    }

    static func segment(_ w: AssistantWords, _ ctx: AssistantContext, _ state: AssistantState) -> AssistantSegment? {
        guard !w.t.isEmpty else { return nil }
        var after = state
        func done(_ c: AssistantCommand, _ conf: Double, verb: String? = nil, also extra: [AssistantCommand] = []) -> AssistantSegment {
            after.lastVerb = verb
            for c in [c] + extra {
                if case .studio = c { after.studioActive = true }
                if case .openStudio = c { after.studioActive = true }
                if case .studio(.add(_, let room, _)) = c { after.lastVerb = "add"; if let room { after.lastRoom = room } }
                if case .studio(.removeItem) = c { after.lastVerb = "remove" }
            }
            return AssistantSegment(commands: [c] + extra, confidence: conf, after: after)
        }
        func studioDone(_ commands: [StudioCommand], _ confidence: Double) -> AssistantSegment? {
            guard let first = commands.first else { return nil }
            return done(.studio(first), confidence, also: commands.dropFirst().map { AssistantCommand.studio($0) })
        }
        if isDemo(w) { return done(.openDemo, 0.9) }
        if let place = destination(w, ctx, studio: state.studioActive) { return done(place, 0.9) }
        // «Добавь комнату 3 на 4», а комнат ещё нет: в студии открылся бы чужой пример — вводим размеры своей.
        if !state.studioActive, ctx.roomNames.isEmpty, addRoom(w, ctx) != nil { return done(.openFeature("roomBySize"), 0.85) }
        if !state.studioActive, let photo = photo(w, ctx) { return done(photo, 0.85) }
        // В открытой студии «панорама», «поделись планом», «дизайн комнаты» — про эту студию, а не функции витрины.
        if let early = studioEarly(w, state), let segment = studioDone(early, 0.9) { return segment }
        if let id = featureA(w) { return done(.openFeature(id), 0.9) }
        if let scanned = AssistantRules.scan(w, studioActive: state.studioActive) { return done(scanned, 0.9) }
        if let calc = calculator(w) ?? ctx.calculator.flatMap({ recount(w, open: $0) }) { return done(calc.0, calc.1) }
        // Вид и привязки, единицы, листы, снимок, комнаты, каталог, «отрази», «подними на 1,2 м» — раньше предметов по названию.
        switch studioScreen(w, ctx, state) {
        case .commands(let commands, let confidence)?: if let segment = studioDone(commands, confidence) { return segment }
        case .ask?: return done(.ask(w.text), 0.3)
        case nil: break
        }
        // «Подвинь стены», «сдвинь стену в кухне» — стену ведут пальцем на плане: туда же, куда «Размеры» → «Подвинуть стены».
        if movesWalls(w) {
            return done(state.studioActive ? .studio(.mode(.plan)) : .openStudio(project: AssistantRules.room(w, ctx, exclude: []), mode: .plan), 0.9)
        }
        // Предмет по названию: убрать, выбрать, сдвинуть, повернуть, размер, цвет, замена.
        if let item = itemCommand(w, ctx) {
            switch item {
            case .command(let command, let confidence): return done(.studio(command), confidence)
            // «Сделай стол шире на 20 см», а размеров стола не знаем (студия не прислала предметы) — спросить помощника.
            case .needsSizes: return done(.ask(w.text), 0.3)
            }
        }
        // Стены, проёмы и потолок: «добавь стену», «убери стену 2», «стена 3 — 4 метра», «добавь окно», «потолок 2,7».
        if let edit = planCommand(w, ctx) { return done(.studio(edit), 0.85) }
        if let studio = studioCommand(w, ctx, state) {
            // «Убери диван и стол» — у «стола» нет своего глагола: убрать и его, а не поставить новый.
            if state.lastVerb == "remove", case .add = studio.0, !w.has(addVerbs),
               case .command(.removeItem(let name, let room), let confidence)? = itemCommand(AssistantWords([ctx.english ? "remove" : "убери"] + w.t), ctx) {
                return done(.studio(.removeItem(name: name, room: room)), confidence)
            }
            // «Покажи третий этаж в 3D», «поставь диван на второй этаж» — этаж и ещё одна команда в одной части.
            if case .level = studio.0, let used = levelWords(w) {
                let restWords = AssistantWords(w.t.enumerated().filter { !used.contains($0.offset) }.map { $0.element })
                if let second = studioCommand(restWords, ctx, state), second.0 != studio.0 {
                    return done(.studio(studio.0), min(studio.1, second.1), verb: second.2, also: [.studio(second.0)])
                }
                if let spokenMode = mode(restWords) { return done(.studio(studio.0), studio.1, also: [.studio(.mode(spokenMode))]) }
            }
            return done(.studio(studio.0), studio.1, verb: studio.2)
        }
        if let open = studioOpen(w, ctx, active: state.studioActive) { return done(open, 0.85) }
        // Студия уже открыта — в ней и остаёмся.
        if w.has(["студи", "studio"]) { return done(state.studioActive ? .openStudio(project: nil, mode: nil) : .openFeature("studio"), 0.9) }
        if let spokenMode = AssistantRules.mode(w) { return done(.studio(.mode(spokenMode)), w.t.count <= 4 ? 0.9 : 0.75) }
        // Слово было о студии («Отправить», «окна и двери»), но она его не поняла — тогда это место приложения. Чтобы уйти из студии,
        // нужна просьба: от одного «варианты» или «площадь» она закрылась бы, и человек потерял бы своё место.
        if let hit = AppGuide.lookup(w.t), !state.studioActive || w.has(showVerbs) && !AppGuide.isInStudio(hit.id),
           let place = place(hit.id, w, ctx) { return done(place, 0.9) }
        if isBack(w), !state.studioActive { return done(.openTab(.home), 0.9) }
        if w.phrase("в приложении") || w.phrase("in the app"), w.has(["найд", "найт", "поищ", "где", "find", "search", "where"]) { return done(.openTab(.search), 0.85) }
        if let id = featureB(w) ?? listed(w) { return done(.openFeature(id), 0.85) }
        return nil
    }

    /// Студия закрыта: «сфотографируй кухню», «сделай фото» — снимок в файлы, «покажи последний рендер спальни» — готовый. Новый рендер
    /// платный, и просят его словом «сделай».
    static func photo(_ w: AssistantWords, _ ctx: AssistantContext) -> AssistantCommand? {
        func inRoom(_ part: AssistantRoomPart, else id: String) -> AssistantCommand {
            guard let name = room(w, ctx, exclude: []), ctx.roomNames.contains(name) else { return .openFeature(id) }
            return .openRoom(name, part: part)
        }
        if w.has(["рендер", "render"]) { return w.has(showVerbs) && !w.has(["сдела", "нов", "make", "new", "create"]) ? inRoom(.design, else: "pictures") : nil }
        // «Дизайн по фото», «план по фото», «посчитай по фото» — другое.
        guard !w.phrase("по фото"), !w.phrase("from photo"), !w.phrase("from a photo") else { return nil }
        guard w.has(["сфотограф", "сфотк"]) || w.has(["сдела", "сним", "снять", "take"]) && w.word(["фото", "фотографию", "снимок", "photo", "picture"]) else { return nil }
        return inRoom(.photos, else: "files")
    }

    static func isDemo(_ w: AssistantWords) -> Bool {
        w.word(["пример", "примеры", "примера", "примером", "демо", "демку", "демка", "демонстрацию", "demo", "example", "sample", "showcase"])
            || w.phrase("дом в соснах") || w.has(["сосн"]) && w.has(["дом"]) || w.phrase("house in the pines") || w.phrase("pines house")
    }

    static let featuresA: [(String, [[String]])] = [
        ("houseRooms", [["собер", "дом"], ["собра", "дом"], ["дом", "из", "комнат"], ["объедин", "комнат"], ["сосканир", "комнат", "дом"],
                        ["house", "from", "rooms"], ["assemble", "house"], ["merge", "rooms"]]),
        ("docs", [["смет", "чертеж"], ["загруз", "чертеж"], ["посчита", "чертеж"], ["смет", "документ"], ["смет", "pdf"], ["смет", "excel"], ["estimate", "blueprint"],
                  ["estimate", "drawing"], ["upload", "drawing"], ["upload", "blueprint"], ["estimate", "document"]]),
        ("send", [["отправ", "чертеж"], ["пошли", "чертеж"], ["скинь", "чертеж"], ["отправ", "файл"], ["скинь", "файл"], ["отправ", "план"], ["скинь", "план"], ["пошли", "план"],
                  ["отправ", "смет"], ["скинь", "смет"], ["пошли", "смет"], ["отправ", "фото"], ["скинь", "фото"], ["отправ", "рендер"], ["скинь", "рендер"],
                  ["send", "drawing"], ["send", "file"], ["send", "plan"], ["send", "estimate"], ["send", "photo"], ["send", "render"]]),
        ("contracts", [["состав", "договор"], ["созда", "договор"], ["нов", "договор"], ["подпи", "договор"], ["договор", "подряд"], ["make", "contract"], ["new", "contract"], ["sign", "contract"]]),
        ("invite", [["пригла"], ["дай", "доступ"], ["дать", "доступ"], ["откр", "доступ"], ["ссылк", "мастер"], ["invite"], ["give", "access"]]),
        ("compareShops", [["сравн", "магазин"], ["дешевл", "магазин"], ["цен", "магазин"], ["compare", "store"], ["compare", "shop"]]),
        ("drawings", [["чертеж"], ["разверт", "стен"], ["blueprint"], ["drawing"]]),
        ("houseEstimate", [["смет", "дом"], ["дом", "под", "ключ"], ["house", "estimate"], ["estimate", "house"], ["turnkey"]]),
        ("fullEstimate", [["типов", "смет"], ["смет", "площад"], ["примерн", "смет"], ["rough", "estimate"], ["estimate", "area"]]),
        ("quoteCheck", [["провер", "смет"], ["смет", "подрядчик"], ["смет", "бригад"], ["переплат"], ["check", "quote"], ["quote", "check"], ["contractor", "quote"], ["check", "estimate"], ["review", "estimate"]]),
        ("comparePrices", [["сравн", "мастер"], ["сравн", "подрядчик"], ["сравн", "бригад"], ["тендер"], ["compare", "quote"], ["compare", "contractor"], ["compare", "tradesm"],
                           ["compare", "tradespe"], ["compare", "craftsm"]]),
        ("metal", [["металл"], ["навес"], ["ангар"], ["каркас"], ["metal"], ["carport"], ["hangar"]]),
        ("market", [["цен", "дизайн"], ["стоимост", "дизайн"], ["price", "design"], ["design", "cost"]]),
        ("roomMaterials", [["материал", "комнат"], ["materials", "room"]]),
        ("count", [["счет", "фото"], ["посчита", "фото"], ["сосчита", "фото"], ["сколько", "пачк"], ["торц"], ["count", "photo"]]),
        ("lidarAcceptance", [["приемк", "лидар"], ["приемк", "lidar"], ["приемк", "скан"], ["свер", "проект"], ["свер", "план"], ["сравн", "проект"], ["сравн", "план"],
                             ["отклонен", "проект"], ["as", "built"], ["lidar", "acceptance"]]),
        ("reel", [["видео", "клиент"], ["ролик", "клиент"], ["видео", "заказчик"], ["ролик", "заказчик"], ["сделай", "ролик"], ["ролик", "рилс"], ["видео", "рилс"], ["reels"],
                  ["client", "video"]]),
        ("siri", [["сири"], ["siri"], ["виджет"], ["widget"], ["быстр", "команд"], ["shortcut"]]),
        ("purchase", [["закупк"], ["список", "покуп"], ["штрихкод"], ["штрих", "код"], ["barcode"], ["shopping"], ["purchas"]]),
        ("level", [["ровност"], ["крив", "стен"], ["flatness"]]),
        // Раньше чеков: «чек‑лист приёмки».
        ("acceptance", [["приемк"], ["прием", "ремонт"], ["принять", "ремонт"], ["принять", "работ"], ["подпи", "акт"], ["чек", "лист"], ["чеклист"], ["дефект"],
                        ["провер", "ремонт"], ["провер", "качеств"], ["acceptance"], ["inspection"], ["defect"], ["checklist"]]),
        ("scanReceipt", [["сним", "чек"], ["снять", "чек"], ["сфотограф", "чек"], ["сфотк", "чек"], ["скан", "чек"], ["отскан", "чек"], ["добав", "чек"], ["нов", "чек"], ["внес", "чек"],
                         ["scan", "receipt"], ["photo", "receipt"], ["add", "receipt"], ["new", "receipt"]]),
        ("receipt", [["чек"], ["receipt"]]),
        ("design", [["дизайн", "фото"], ["стил", "комнат"], ["нов", "стил"], ["редизайн"], ["design", "photo"], ["restyle"], ["redesign"]]),
        ("roomDesign", [["дизайн", "скан"], ["дизайн", "проект"], ["сдела", "дизайн"], ["design", "project"], ["design", "scan"], ["make", "design"]]),
        ("planPhoto", [["план", "фото"], ["план", "бти"], ["plan", "photo"]]),
        ("photoRoom", [["размер", "фото"], ["комнат", "по", "фото"], ["обмер", "фото"], ["нет", "iphone"], ["без", "лидар"], ["room", "photo"], ["measure", "photo"]]),
        ("apartment", [["квартир", "целик"], ["вс", "квартир"], ["план", "квартир"], ["whole", "apartment"], ["apartment", "plan"], ["all", "rooms"]]),
        ("facade", [["фасадиучасток"], ["фасад", "фото"], ["визуализ", "дом"], ["ландшафт"], ["facade", "photo"], ["landscap"], ["exterior", "render"]]),
        ("parcel", [["участ"], ["егрн"], ["кадастр"], ["parcel"], ["plot"], ["land", "registry"]]),
        ("live360", [["360"], ["панорам"], ["panoram"], ["живой", "рендер"], ["живого", "рендер"], ["live", "render"]]),
        ("walk", [["кинопрогулк"], ["кинопрогул"], ["фильм", "квартир"], ["видеоролик", "прогул"], ["ролик", "прогул"], ["walk", "video"], ["cinematic", "walk"], ["movie", "walk"], ["film", "walk"]]),
        ("finish", [["примерк"], ["примерь"], ["примерит"], ["примерять"], ["обо", "фото"], ["краск", "фото"], ["отделк", "фото"], ["try", "finish"],
                    ["try", "paint"], ["try", "wallpaper"], ["try", "on"]]),
        ("materials", [["сво", "материал"], ["мои", "материал"], ["мой", "материал"], ["сво", "товар"], ["usdz"], ["glb"], ["my", "material"], ["own", "material"]]),
        ("project", [["этап", "ремонт"], ["этапы"], ["путь", "ремонт"], ["stages"]]),
    ]

    /// Списки и настройки, если назвали с уточнением: «покажи замечания ванной», «открой договор с плиточником». Только за
    /// просьбой открыть: «убери уведомления», «задача про график» — не сюда.
    static let lists: [(String, [String])] = [
        ("payments", ["платеж", "payment"]), ("schedule", ["график", "schedule"]), ("remarks", ["замечани", "недодел", "недочет"]), ("reports", ["отчет", "report"]),
        ("tasks", ["задач", "task"]), ("contracts", ["договор", "contract"]), ("documents", ["документ", "document"]), ("diary", ["дневник", "журнал", "diary"]),
        ("team", ["команд", "бригад", "team"]), ("passport", ["паспорт", "гаранти", "warrant"]), ("spending", ["трат", "расход", "expens"]),
        ("credits", ["кредит", "баланс", "подписк", "тариф", "credit", "subscription"]), ("notifications", ["уведомлен", "notification"]),
        ("variants", ["вариант"]), ("ideas", ["идеи", "идей", "ideas"]), ("pictures", ["картинк", "рендер", "render"]),
    ]

    static func listed(_ w: AssistantWords) -> String? {
        guard w.has(showVerbs), w.t.count <= 7 else { return nil }
        return lists.first { _, stems in w.has(stems) }?.0
    }

    enum Closing {
        /// «Закрой смету и открой график»: первое закроется само, разобрать — второе.
        case then(String)
        case command(AssistantCommand)
        /// Что именно закрыть, поймёт помощник.
        case ask
    }

    /// Просьба закрыть: «закрой смету», «сверни», «закрыть». Глагол — первым или последним: «напомни закрыть воду», «добавь задачу
    /// закрой кран» — задачи, «сколько листов, чтобы закрыть стену 20 метров» — расчёт, «закрой доступ» — «Кто видит объект».
    static func closing(_ w: AssistantWords, _ ctx: AssistantContext) -> Closing? {
        let verbs: Set<String> = ["закрой", "закройте", "закрывай", "закройся", "сверни", "сверните", "свернись", "сворачивайся", "выйди", "выйдите", "close", "exit", "dismiss",
                                  "collapse"]
        guard let first = w.t.first, let last = w.t.last, !w.has(["доступ", "access"]) else { return nil }
        if verbs.contains(first), let next = w.t.firstIndex(where: { word in ["откр", "покаж", "перейд", "запуст", "open", "show"].contains { word.hasPrefix($0) } }) {
            return .then(w.t[next...].joined(separator: " "))
        }
        let asked = w.t.count <= 5 && verbs.contains(first) || w.t.count <= 3 && ["закрыть", "свернуть", "выйти"].contains(first)
            || w.t.count <= 3 && verbs.contains(last) && object(w.text, w) == nil
        guard asked else { return nil }
        if w.has(["главн", "домой"]) || w.phrase("main screen") || w.phrase("home screen") { return .command(.openTab(.home)) }
        // Листы открытой студии она закрывает сама.
        return studioRequest(w, AssistantState(studioActive: ctx.studioOpen)) == "sheet-close" ? .command(.studio(.open("sheet-close"))) : .ask
    }

    // MARK: Место, своя комната, свой объект

    /// Что открыть. Имя с экрана («Смета», «Дом») важнее своих названий, а свои — важнее прочих слов о месте: «открой дом у озера» —
    /// объект «Дом у озера», а не вкладка «Дом». В открытой студии комнаты — её собственные (`studioOpen`).
    static func destination(_ w: AssistantWords, _ ctx: AssistantContext, studio: Bool) -> AssistantCommand? {
        let hit = AppGuide.lookup(w.t, studio: studio)
        if let hit, hit.match == .name, let place = place(hit.id, w, ctx) { return place }
        if !studio, let own = own(w, ctx, active: false) { return own }
        if let hit { return place(hit.id, w, ctx) }
        // «График работ на кухне», «чертежи спальни»: раздел назван целиком, а своя комната — уточнение.
        guard !studio, let name = room(w, ctx, exclude: []), ctx.roomNames.contains(name) else { return nil }
        let keys = AssistantNames.keys(name)
        var rest = w.t.filter { !keys.contains(AssistantNames.key($0)) }
        while let last = rest.last, AppGuide.isService(last) { rest.removeLast() }
        guard !rest.isEmpty, let named = AppGuide.lookup(rest), named.match != .tail else { return nil }
        // «Сфотографируй кухню» — у комнаты есть своя вкладка для этого раздела.
        let parts: [String: AssistantRoomPart] = ["files": .photos, "pictures": .design, "roomDesign": .design, "variants": .design, "estimate": .estimate, "roomMaterials": .estimate,
                                                  "market": .estimate, "remarks": .works, "tasks": .works, "acceptance": .works, "area": .dims]
        return parts[named.id].map { AssistantCommand.openRoom(name, part: $0) } ?? place(named.id, AssistantWords(rest), ctx)
    }

    /// Место карты командой — с поправкой на то, как его назвали.
    static func place(_ id: String, _ w: AssistantWords, _ ctx: AssistantContext) -> AssistantCommand? {
        switch id {
        // «Ника» — зовут её, а не просят открыть.
        case "helper" where !w.has(["помощ", "assistant"]): return nil
        // «Покажи дом снаружи» — посмотреть свой макет, а не идти вокруг дома с камерой.
        case "house" where w.has(["покаж", "показ", "посмотр", "show", "see", "view"]): return nil
        // Без комнаты и слоя — все сети сразу (а не те, что просили в прошлый раз).
        case "engineering": AssistantEngineering.pending = AssistantEngineering.Request(layer: nil, room: nil)
        // «Найди магазин с плиткой» — что искать, важно.
        case "stores": return stores(w) ?? .stores(query: nil)
        // «Открой комнату»: одна — сразу её страница, ни одной — с чего начать.
        case "allRooms" where !ctx.studioOpen && w.word(["комнату", "комната", "room"]):
            if ctx.roomNames.count == 1 { return .openRoom(ctx.roomNames[0], part: nil) }
            if ctx.roomNames.isEmpty { return .openFeature("addRoom") }
        default: break
        }
        return AppGuide.command(id)
    }

    static let roomParts: [(AssistantRoomPart, [String])] = [
        (.design, ["дизайн", "вариант", "рендер", "design", "render"]), (.estimate, ["смет", "материал", "estimate", "material"]),
        (.works, ["работ", "замечани", "приемк", "задач", "works", "issues", "tasks"]), (.photos, ["фото", "картинк", "photo", "picture"]),
        (.dims, ["размер", "план", "площад", "обмер", "dimension", "size", "plan"]),
    ]

    static func roomPart(_ w: AssistantWords) -> AssistantRoomPart? { roomParts.first { _, stems in w.has(stems) }?.0 }

    /// Своя комната или другой объект — и больше ничего не сказано: «гостиная», «смета кухни», «сделай дизайн спальни», «открой
    /// квартиру на Лесной», «смета дачи», «покажи дачу в 3D». «В квартире холодно», «дизайн кухни по фото», «кухня 9 метров» —
    /// другое. Подходят несколько объектов — передаём только общее слово («Квартира»): дальше выберет человек (`AppGuide.named`).
    static func own(_ w: AssistantWords, _ ctx: AssistantContext, active: Bool) -> AssistantCommand? {
        let picks: Set<String> = ["переключи", "переключить", "переключись", "переключиться", "выбери", "выбрать", "смени", "сменить", "switch", "change", "select", "choose"]
        let makes: Set<String> = ["сделай", "сделать", "посчитай", "посчитать", "рассчитай", "рассчитать", "make", "calculate"]
        let views: Set<String> = ["3d", "2d", "внутри", "изнутри", "снаружи", "объеме", "объемно", "inside", "outside", "interior"]
        guard let first = w.t.first, w.t.count <= 10, !["это", "this", "it", "it's", "its"].contains(first) else { return nil }
        let making = w.t.contains(where: makes.contains)
        let said = w.t.filter { !AppGuide.isService($0) && !picks.contains($0) && !makes.contains($0) && !views.contains($0) }
        let words = said.filter { word in !["студи", "studio", "редактор", "editor"].contains { word.hasPrefix($0) } }
        func part(_ word: String) -> AssistantRoomPart? { roomPart(AssistantWords([word])) }
        // Сначала — всё сказанное как название: объект может зваться «План Б», а комната — «Рабочий кабинет».
        var hit = making ? nil : AssistantNames.pick(words, ctx), named: AssistantRoomPart?
        if hit == nil {
            let parts = Set(words.compactMap(part))
            guard parts.count == 1 else { return nil }
            named = parts.first
            // «Сделай рендер кухни» — сделать новый, а не показать готовые.
            guard !(making && w.has(["рендер", "render"])) else { return nil }
            hit = AssistantNames.pick(words.filter { part($0) == nil }, ctx)
        }
        guard let hit else { return nil }
        // «В квартире» — обрывок, а не просьба открыть другой объект; «…и в кабинете» в студии — продолжение прошлого шага.
        let around: Set<String> = ["в", "во", "на", "с", "со", "у", "из", "к", "по", "для", "о", "об", "от", "in", "at", "on", "from", "for"]
        guard hit.room && !active || !around.contains(first) || w.has(openVerbs) || w.t.contains(where: picks.contains) else { return nil }
        // Студия — если просят её или 3D. «Студия на Ленина» — имя объекта, а не просьба открыть 3D‑студию.
        let spokenMode = mode(AssistantWords(w.t.filter { !$0.hasPrefix("студи") }))
        let studioSaid = words.count < said.count && !AssistantNames.keys(hit.name).contains { $0.hasPrefix("студи") || $0 == "studio" }
        guard active || studioSaid || spokenMode == .inside || spokenMode == .outside else { return .openRoom(hit.name, part: named) }
        return .openStudio(project: hit.name, mode: spokenMode)
    }

    static func featureA(_ w: AssistantWords) -> String? {
        for (id, alternatives) in featuresA where alternatives.contains(where: { w.all($0) }) {
            if ["receipt", "scanReceipt"].contains(id), !w.word(["чек", "чека", "чеки", "чеком", "чеков", "чеку", "receipt", "receipts"]) { continue }
            if id == "live360", w.has(["поверн", "разверн", "rotate", "turn"]) { continue }
            // «Скан предметов и участка», «отсканируй участок» — это съёмка в 3D, а не проверка участка по ЕГРН.
            if id == "parcel", w.has(["скан", "сканир", "отскан", "проскан", "scan"]), !w.has(["егрн", "кадастр", "registry"]) { continue }
            return id
        }
        return nil
    }

    static func featureB(_ w: AssistantWords) -> String? {
        if w.has(["студи", "studio"]) { return "studio" }
        if w.has(["калькулятор", "calculator"]) { return "calculators" }
        if w.has(["помощник", "assistant", "гермес", "hermes"]) && w.t.count <= 3 { return "helper" }
        if w.word(["скан", "сканер"]) { return "scan" }
        return nil
    }

    // MARK: Скан и рулетка

    static func scan(_ w: AssistantWords, studioActive: Bool) -> AssistantCommand? {
        if pile(w) { return .openFeature("pile") }
        let scanVerbs = ["скан", "сканир", "отскан", "проскан", "лидар", "обмер", "обойди", "обойти", "scan", "lidar"]
        if w.all(["3d", "фото"]) || w.has(["фотоскан", "фото3d"]) || w.has(["предмет"]) && w.has(["3d", "скан", "сканир", "отсканир", "фото"])
            || w.all(["photo", "3d"]) || w.all(["object", "scan"]) || w.all(["3d", "копи"]) || w.all(["3d", "copy"]) {
            return .scan(.photo)
        }
        // «Макет дома снаружи» (раньше «3D‑обмер дома»): само название и «сними / сделай макет дома».
        if w.has(["макет"]) && w.has(["дом", "коттедж", "здани"]) && w.has(["снаруж", "сним", "снять", "сдела", "обойд", "обойт", "нов"])
            || w.all(["house", "exterior"]) && w.has(["model", "scan", "captur"]) {
            return .scan(.house)
        }
        if w.has(scanVerbs) || w.phrase("3d обмер") {
            if w.has(["дом", "house", "крыш", "кровл", "roof", "здани", "building", "коттедж"]) { return .scan(.house) }
            if w.has(["рулетк", "tape"]) { return .scan(.ar) }
            // Предметы, кучи и территория — «Скан предметов и участка»; комнаты — «Скан комнаты».
            if w.has(["предмет", "object", "мебел", "куч", "котлован", "двор", "участ", "территор", "pile", "heap", "yard"]) { return .scan(.photo) }
            if w.has(["дизайн", "design"]) { return nil }
            return .scan(.room)
        }
        if !studioActive, w.has(["рулетк", "измер", "замер", "померь", "померя", "померить", "линейк", "tape", "measur", "ruler"]) || w.phrase("ar рулетка") {
            if w.has(["площад", "сколько", "посчита"]) && calcKind(w) != nil { return nil }
            return .scan(.ar)
        }
        return nil
    }

    // MARK: Калькуляторы

    static let calcKinds: [(String, [String])] = [
        ("tiles", ["плитк", "плиточн", "кафел", "керамогранит", "мозаик", "tile", "tiles", "tiling"]),
        ("screed", ["стяжк", "наливн", "наливного", "screed", "self-level"]),
        ("plaster", ["штукатур", "plaster"]),
        ("paint", ["краск", "покрас", "окрас", "краси", "paint"]),
        ("drywall", ["гипсокартон", "гкл", "гипсокартона", "drywall", "plasterboard", "gypsum"]),
        ("insulation", ["утепл", "минват", "пенопласт", "пеноплекс", "insulat", "минеральн"]),
        ("strip", ["ленточн", "ленту", "лента", "ленты", "strip"]),
        ("piles", ["сва", "pile", "piles"]),
        ("slab", ["фундаментн", "монолитн", "slab"]),
        ("rebar", ["арматур", "rebar", "reinforc"]),
        ("masonry", ["кладк", "блок", "кирпич", "газобетон", "газоблок", "пеноблок", "brick", "block", "masonry"]),
        ("roof", ["кровл", "крыш", "черепиц", "металлочерепиц", "roof"]),
        ("fence", ["забор", "профнастил", "огражден", "fence"]),
        ("concreteMix", ["бетон", "цемент", "замес", "concrete", "cement"]),
        ("laminate", ["ламинат", "laminate"]),
        ("wallpaper", ["обои", "обоев", "обоям", "wallpaper"]),
        ("skirting", ["плинтус", "skirting"]),
        ("waterproofing", ["гидроизоляц", "waterproof"]),
        ("primer", ["грунтовк", "primer"]),
        ("selfLeveling", ["selfleveling"]),
    ]

    /// Дорожка, отмостка, площадка: та же плита, только тоньше.
    static let pathWords = ["дорожк", "отмостк", "площадк", "тротуар", "walkway", "driveway", "patio"]
    /// Обычная толщина дорожки, мм: человек её не назвал — считаем с ней и говорим об этом вслух.
    static let pathThickness = 100.0

    static func paved(_ w: AssistantWords) -> Bool { w.has(pathWords) && w.has(["бетон", "залит", "залив", "concrete", "cement", "цемент"]) }

    /// «А если толщина пятнадцать?», «а при ширине два метра»: новый размер для открытого калькулятора, остальные — прежние.
    static func recount(_ w: AssistantWords, open kind: String) -> (AssistantCommand, Double)? {
        guard let fields = calcFields[kind], !w.has(addVerbs) else { return nil }
        let units = Dictionary(fields.map { ($0.key, $0.unit) }, uniquingKeysWith: { a, _ in a })
        var values: [String: Double] = [:]
        for q in AssistantText.quantities(w.t) {
            guard q.second == nil, let label = q.label, let unit = units[label], values[label] == nil else { return nil }
            values[label] = convert(q.value, from: q.unit, to: unit, kind: kind, key: label)
        }
        values = values.filter { $0.value > 0 }
        guard !values.isEmpty, w.t.count <= 10 else { return nil }
        return (.calculator(kind: kind, values: values), 0.85)
    }

    static func calcKind(_ w: AssistantWords) -> String? {
        if paved(w) { return "slab" }
        for (kind, stems) in calcKinds {
            if kind == "piles" { if w.word(["свая", "сваи", "свай", "сваю", "сваями", "сваях", "pile", "piles"]) { return kind } else { continue } }
            if kind == "strip" { if w.has(["ленточн", "strip"]) || w.has(["лент"]) && w.has(["фундамент", "foundation"]) { return kind } else { continue } }
            if w.has(stems) { return kind }
            if kind == "slab", w.word(["плита", "плиту", "плиты", "плитой", "плиты"]) && w.has(["фундамент", "бетон", "монолит"]) || w.all(["slab"]) { return kind }
        }
        if w.has(["фундамент", "foundation"]) { return "slab" }
        if w.word(["плита", "плиту", "плиты"]) { return "slab" }
        return nil
    }

    /// Поля калькуляторов — ровно как в CalculationKind.fields (Core/Calculator.swift), с единицами этих полей.
    static let calcFields: [String: [(key: String, unit: String)]] = [
        "slab": [("length", "m"), ("width", "m"), ("thickness", "mm")],
        "strip": [("length", "m"), ("width", "mm"), ("height", "mm")],
        "piles": [("count", "pcs"), ("height", "m"), ("diameter", "mm")],
        "masonry": [("length", "m"), ("height", "m")],
        "screed": [("area", "m2"), ("thickness", "mm")],
        "plaster": [("area", "m2"), ("thickness", "mm")],
        "paint": [("area", "m2"), ("layers", "layer")],
        "tiles": [("area", "m2")],
        "rebar": [("count", "pcs"), ("length", "m"), ("diameter", "mm")],
        "roof": [("length", "m"), ("width", "m"), ("angle", "deg")],
        "concreteMix": [("volume", "m3")],
        "drywall": [("area", "m2"), ("layers", "layer")],
        "insulation": [("area", "m2"), ("thickness", "mm")],
        "fence": [("length", "m"), ("height", "m")],
        "laminate": [("area", "m2"), ("perimeter", "m")],
        "wallpaper": [("perimeter", "m"), ("height", "m")],
        "skirting": [("perimeter", "m")],
        "waterproofing": [("area", "m2"), ("perimeter", "m")],
        "primer": [("area", "m2")],
        "selfLeveling": [("area", "m2"), ("thickness", "mm")],
    ]
    static let areaKinds: Set<String> = ["tiles", "paint", "screed", "plaster", "drywall", "insulation",
                                         "laminate", "waterproofing", "primer", "selfLeveling"]
    /// В этих калькуляторах «толщина 5» без единиц — сантиметры.
    static let centimeterKinds: Set<String> = ["screed", "slab", "insulation", "strip"]

    static func convert(_ value: Double, from unit: String?, to target: String, kind: String, key: String) -> Double {
        switch target {
        case "mm":
            switch unit {
            case "mm": return value
            case "cm": return value * 10
            case "m": return value * 1000
            default:
                // «ширина 0,4», «высота 1,5» без единиц — метры; целое до 60 в «сантиметровых» калькуляторах — сантиметры.
                if value < 1 || value < 3 && value.rounded() != value && key != "thickness" && key != "diameter" { return value * 1000 }
                return centimeterKinds.contains(kind) && key != "diameter" && value <= 60 ? value * 10 : value
            }
        case "m":
            switch unit {
            case "cm": return value / 100
            case "mm": return value / 1000
            default: return value
            }
        default: return value
        }
    }

    static func calculator(_ w: AssistantWords) -> (AssistantCommand, Double)? {
        guard let kind = calcKind(w), let fields = calcFields[kind] else { return nil }
        let quantities = AssistantText.quantities(w.t).filter { !["rub", "pct", "hour", "l"].contains($0.unit ?? "") }
        let hasVerb = w.has(calcVerbs) || w.has(["нужно", "надо", "need"])
        guard hasVerb || !quantities.isEmpty else { return nil }
        if w.has(addVerbs) && !hasVerb { return nil }
        // «Сделай пол из плитки 60 на 60» — отделка поверхности, а не расчёт.
        if !hasVerb, surface(w) != nil, finishQuery(w) != nil, w.has(finishVerbs) { return nil }
        var values: [String: Double] = [:]
        let units = Dictionary(fields.map { ($0.key, $0.unit) }, uniquingKeysWith: { a, _ in a })
        var used = Set<Int>()
        func put(_ key: String, _ value: Double, _ unit: String?) {
            guard let target = units[key], values[key] == nil else { return }
            values[key] = convert(value, from: unit, to: target, kind: kind, key: key)
        }
        // 1. «3 на 4», «6 на 4 на 0,2»: площадь, периметр и объём считаем из сторон, а не раскладываем их по полям подряд — «обои на
        // комнату 5 на 4» давали периметр 5 и высоту 4.
        for (n, q) in quantities.enumerated() {
            guard let second = q.second else { continue }
            if units["perimeter"] != nil || units["volume"] != nil {
                func side(_ value: Double) -> Double { convert(value, from: q.unit == "m2" ? "m" : q.unit, to: "m", kind: kind, key: "length") }
                let next = n + 1 < quantities.count && quantities[n + 1].start == q.end + 1 && ["на", "x", "by"].contains(w.t[q.end]) ? n + 1 : nil
                let tall = next ?? quantities.indices.first { $0 != n && ["height", "thickness"].contains(quantities[$0].label ?? "") }
                let depth = tall.map { third(quantities[$0], volume: units["volume"] != nil) }
                for (key, value) in fromSides(kind, side(q.value), side(second), depth) where values[key] == nil { values[key] = value }
                used.insert(n)
                if let tall, values["height"] != nil || values["volume"] != nil { used.insert(tall) }
                continue
            }
            if areaKinds.contains(kind) {
                let a = convert(q.value, from: q.unit == "m2" ? "m" : q.unit, to: "m", kind: kind, key: "length")
                let b = convert(second, from: q.unit == "m2" ? "m" : q.unit, to: "m", kind: kind, key: "length")
                if values["area"] == nil { values["area"] = a * b; used.insert(n) }
            } else {
                let keys = fields.map(\.key).filter { units[$0] == "m" }
                if keys.count >= 2 { put(keys[0], q.value, q.unit); put(keys[1], second, q.unit); used.insert(n) }
            }
        }
        // 2. Подписанные: «толщиной 5 см», «длина 10», «потолок 2,7»
        for (n, q) in quantities.enumerated() where !used.contains(n) {
            let ceiling = q.start > 0 && ["потол", "ceiling"].contains { w.t[q.start - 1].hasPrefix($0) }
            guard var label = q.label ?? (ceiling ? "height" : nil) else { continue }
            if kind == "piles", label == "length" { label = "height" }
            guard units[label] != nil else { continue }
            put(label, q.value, q.unit); used.insert(n)
        }
        // 3. По единице: м², м³, градусы, штуки, слои; мм и см — в первое поле в миллиметрах.
        for (n, q) in quantities.enumerated() where !used.contains(n) {
            let byUnit: String?
            switch q.unit {
            case "m2": byUnit = units["area"] != nil ? "area" : nil
            case "m3": byUnit = units["volume"] != nil ? "volume" : nil
            case "deg": byUnit = units["angle"] != nil ? "angle" : nil
            case "pcs": byUnit = units["count"] != nil ? "count" : nil
            case "layer": byUnit = units["layers"] != nil ? "layers" : nil
            case "mm", "cm":
                byUnit = kind == "rebar" && q.unit == "mm" ? "diameter" : fields.first { $0.unit == "mm" && values[$0.key] == nil }?.key
            default: byUnit = nil
            }
            if let key = byUnit, values[key] == nil { put(key, q.value, q.unit); used.insert(n) }
        }
        // 4. Остальное — по порядку главных полей калькулятора.
        for (n, q) in quantities.enumerated() where !used.contains(n) {
            // «Обои на 15 квадратов»: площади у этого калькулятора нет — число ему чужое.
            if q.unit == "m2", units["area"] == nil { continue }
            if areaKinds.contains(kind), values["area"] == nil, q.unit == "m" || q.unit == nil || q.unit == "m2" { values["area"] = q.value; continue }
            let free = fields.filter { values[$0.key] == nil }
            let field: (key: String, unit: String)?
            switch q.unit {
            case "m": field = free.first { $0.unit == "m" }
            case "cm", "mm": field = free.first { $0.unit == "mm" } ?? free.first { $0.unit == "m" }
            case nil: field = free.first { !($0.unit == "pcs" && q.value.rounded() != q.value) && $0.unit != "layer" }
            default: field = nil
            }
            if let field { put(field.key, q.value, q.unit) }
        }
        values = values.filter { $0.value > 0 }
        if kind == "slab", paved(w), values["length"] != nil, values["thickness"] == nil { values["thickness"] = pathThickness }
        return (.calculator(kind: kind, values: values), hasVerb || !values.isEmpty ? 0.9 : 0.75)
    }

    /// Стороны помещения (метры) → поля калькулятора в их единицах: площадь a×b, периметр 2(a+b), объём a×b×c.
    static func fromSides(_ kind: String, _ a: Double, _ b: Double, _ c: Double?) -> [String: Double] {
        guard let fields = calcFields[kind], a > 0, b > 0, a.isFinite, b.isFinite else { return [:] }
        var out: [String: Double] = [:]
        for (key, unit) in fields {
            let scale = unit == "mm" ? 1000.0 : 1
            switch key {
            case "area": out[key] = a * b
            case "perimeter": out[key] = 2 * (a + b)
            case "volume": if let c, c > 0 { out[key] = a * b * c }
            case "length": out[key] = a * scale
            case "width": out[key] = b * scale
            case "height", "thickness": if let c, c > 0 { out[key] = c * scale }
            default: break
            }
        }
        // У забора и кладки сторон две: длина и высота.
        if fields.contains(where: { $0.key == "height" }), !fields.contains(where: { ["width", "perimeter"].contains($0.key) }), out["height"] == nil { out["height"] = b }
        return out
    }

    /// Третий размер в метрах: высота потолка или толщина плиты. Без единиц «270» и «20» — сантиметры.
    private static func third(_ q: AssistantText.Quantity, volume: Bool) -> Double {
        switch q.unit {
        case "mm": return q.value / 1000
        case "cm": return q.value / 100
        case "m": return q.value
        default: return q.value >= (volume ? 3 : 10) ? q.value / 100 : q.value
        }
    }

    // MARK: Студия

    static let furniture: [(String, [String], Bool)] = [ // kind, слова, true — точное слово (иначе префикс)
        ("desk", ["рабочий стол", "рабочего стола", "письменный стол", "компьютерный стол", "рабочее место", "desk", "workstation"], true),
        ("washer", ["стиральн", "стиралк", "washer", "washing"], false),
        ("appliance", ["посудомо", "холодильник", "духовк", "микроволн", "fridge", "refrigerator", "stove", "oven", "dishwasher", "cooker"], false),
        ("appliance", ["плита", "плиту", "плиты", "плитой", "варочную", "варочная"], true),
        ("sofa", ["диван", "софа", "софу", "sofa", "couch"], false),
        ("bed", ["кроват", "кроватк", "bed"], false),
        ("chair", ["стул", "кресл", "табурет", "пуф", "банкетк", "chair", "armchair", "stool", "pouf"], false),
        ("table", ["стол", "стола", "столу", "столом", "столе", "столы", "столик", "столика", "столиком", "table", "tables"], true),
        ("storage", ["шкаф", "комод", "стеллаж", "полк", "тумб", "гардероб", "wardrobe", "shelf", "shelves", "cabinet", "dresser", "closet", "bookcase"], false),
        ("toilet", ["унитаз", "toilet"], false),
        ("sink", ["раковин", "умывальник", "мойк", "sink", "basin"], false),
        ("shower", ["душ", "душевую", "душевая", "душевой", "душем", "shower"], true),
        ("bathtub", ["ванна", "ванну", "ванночку", "bathtub", "bath", "tub"], true),
        ("mirror", ["зеркал", "mirror"], false),
        ("plant", ["растени", "цветок", "цветы", "фикус", "пальм", "plant", "plants"], false),
        ("light", ["ламп", "люстр", "светильник", "торшер", "lamp", "chandelier", "sconce"], false),
        ("light", ["бра"], true),
        ("tv", ["телевизор", "тв", "tv", "television", "телик"], false),
        ("decor", ["ковер", "ковр", "палас", "картин", "ваз", "декор", "подушк", "rug", "carpet", "painting", "decor", "vase", "picture"], false),
        ("kitchen", ["кухонный гарнитур", "кухонного гарнитура", "гарнитур", "кухню", "кухня", "kitchen"], true),
    ]

    /// Вид мебели и номера слов, которые его назвали.
    static func furnitureKind(_ w: AssistantWords) -> (String, Set<Int>)? {
        for (kind, words, exact) in furniture {
            for word in words {
                let parts = word.split(separator: " ").map(String.init)
                if parts.count > 1 {
                    for i in 0..<max(0, w.t.count - parts.count + 1) where (0..<parts.count).allSatisfy({ w.t[i + $0] == parts[$0] }) {
                        return (kind, Set(i..<(i + parts.count)))
                    }
                    continue
                }
                for (i, t) in w.t.enumerated() {
                    let latin = word.unicodeScalars.first.map { $0.isASCII } ?? false
                    let hit = exact ? t == word : latin ? (t == word || t == word + "s" || t == word + "es") : t.hasPrefix(word)
                    guard hit else { continue }
                    if kind == "kitchen" || kind == "bathtub" {
                        if i > 0, ["в", "на", "во", "in", "the"].contains(w.t[i - 1]) && !(kind == "kitchen" && w.t[i - 1] == "the" && w.has(addVerbs)) { continue }
                        if kind == "kitchen", !w.has(addVerbs) { continue }
                    }
                    if kind == "table", t == "столе", i > 0, ["на"].contains(w.t[i - 1]) { continue }
                    return (kind, [i])
                }
            }
        }
        return nil
    }

    static let roomStems: [(String, [String])] = [
        ("гостин", ["гостин"]), ("спальн", ["спальн"]), ("кухн", ["кухн"]), ("ванн", ["ванн"]), ("туалет", ["туалет"]), ("санузел", ["санузел", "санузл"]),
        ("прихож", ["прихож"]), ("коридор", ["коридор"]), ("детск", ["детск"]), ("кабинет", ["кабинет"]), ("балкон", ["балкон"]), ("лоджи", ["лоджи"]),
        ("столов", ["столов"]), ("гардеробн", ["гардеробн"]), ("холл", ["холл"]), ("мансард", ["мансард"]), ("террас", ["террас"]), ("веранд", ["веранд"]),
        ("прачечн", ["прачечн"]),
        ("living", ["living", "lounge"]), ("bedroom", ["bedroom"]), ("kitchen", ["kitchen"]), ("bathroom", ["bathroom", "washroom"]),
        ("hall", ["hall", "hallway", "corridor"]), ("kids", ["kids", "nursery"]), ("office", ["office", "study"]), ("dining", ["dining"]),
    ]

    /// Комната: «здесь» — текущая; иначе из названий комнат проекта (по основе), иначе основа известного слова.
    static func room(_ w: AssistantWords, _ ctx: AssistantContext, exclude: Set<Int>) -> String? {
        if w.word(["здесь", "тут", "сюда", "here"]) || w.phrase("этой комнате") || w.phrase("эту комнату") || w.phrase("этой комнаты")
            || w.phrase("this room") || w.phrase("текущей комнате") {
            return ctx.currentRoom
        }
        // Подходят несколько — та, у которой совпало больше слов: «в спальне родителей» — не «Спальня».
        let candidates = w.t.enumerated().filter { !exclude.contains($0.offset) && $0.element.count >= 3 && !isNoiseForNames($0.element) }.map { AssistantText.stem($0.element) }
        var best: (name: String, hits: Int)?
        for name in ctx.roomNames {
            let stems = AssistantText.tokens(AssistantText.normalize(name)).filter { $0.count >= 3 }.map(AssistantText.stem)
            let hits = stems.filter { stem in candidates.contains { $0 == stem || ($0.count >= 4 && stem.count >= 4 && ($0.hasPrefix(stem) || stem.hasPrefix($0))) } }.count
            if hits > best?.hits ?? 0 { best = (name, hits) }
        }
        if let best { return best.name }
        for (i, t) in w.t.enumerated() where !exclude.contains(i) {
            if ["зал", "зале", "зала", "залу", "залом"].contains(t) { return "зал" }
            for (canonical, stems) in roomStems where stems.contains(where: { t.hasPrefix($0) }) {
                if canonical == "столов", t.hasPrefix("столовую") == false && t.hasPrefix("столов") == false { continue }
                return canonical
            }
        }
        return nil
    }

    static func isNoiseForNames(_ t: String) -> Bool {
        ["поставь", "добавь", "открой", "покажи", "комнат", "комната", "комнату", "комнате", "room", "stand"].contains(t) || t.hasPrefix("комнат")
    }

    static func anchor(_ w: AssistantWords) -> String? {
        if w.has(["окн", "окош", "window"]) { return "window" }
        if w.has(["двер", "вход", "door", "entrance"]) { return "door" }
        if w.has(["центр", "середин", "посередин", "center", "centre", "middle"]) { return "center" }
        if w.has(["стен", "wall"]) { return "wall" }
        return nil
    }

    static let surfaces: [(AssistantSurface, [String], Bool)] = [
        (.skirting, ["плинтус", "skirting", "baseboard"], false),
        (.ceiling, ["потол", "ceiling"], false),
        (.floor, ["пол", "пола", "полу", "полом", "полы", "полов", "полах", "floor", "floors", "flooring"], true),
        (.walls, ["стен", "wall"], false),
    ]

    static let materials: [(String, String)] = [
        ("микроцемент", "микроцемент"), ("керамогранит", "керамогранит"), ("дуб", "дуб"), ("ясен", "ясень"), ("орех", "орех"), ("сосн", "сосна"),
        ("мрамор", "мрамор"), ("бетон", "бетон"), ("плитк", "плитка"), ("кафел", "плитка"), ("ламинат", "ламинат"), ("паркет", "паркет"),
        ("дерев", "дерево"), ("камен", "камень"), ("кирпич", "кирпич"), ("штукатур", "штукатурка"), ("линолеум", "линолеум"), ("винил", "винил"),
        ("ковролин", "ковролин"), ("краск", "краска"), ("гранит", "гранит"), ("травертин", "травертин"), ("терраццо", "терраццо"),
        ("oak", "oak"), ("walnut", "walnut"), ("marble", "marble"), ("concrete", "concrete"), ("tile", "tile"), ("wood", "wood"),
        ("laminate", "laminate"), ("parquet", "parquet"), ("stone", "stone"), ("brick", "brick"), ("wallpaper", "wallpaper"), ("plaster", "plaster"),
    ]
    static let colors: [(String, String)] = [
        ("бел", "белый"), ("серы", "серый"), ("сера", "серый"), ("серо", "серый"), ("серу", "серый"), ("черн", "черный"), ("беж", "бежевый"),
        ("зелен", "зеленый"), ("син", "синий"), ("голуб", "голубой"), ("красн", "красный"), ("желт", "желтый"), ("корич", "коричневый"),
        ("розов", "розовый"), ("оливк", "оливковый"), ("графит", "графит"), ("терракот", "терракотовый"), ("мятн", "мятный"), ("песочн", "песочный"),
        ("white", "white"), ("grey", "grey"), ("gray", "grey"), ("black", "black"), ("beige", "beige"), ("green", "green"), ("blue", "blue"),
        ("red", "red"), ("yellow", "yellow"), ("brown", "brown"), ("pink", "pink"), ("olive", "olive"),
    ]
    static let finishVerbs = ["покрас", "перекрас", "окрас", "сделай", "сделать", "поменя", "смени", "замени", "положи", "постели", "оклей", "отдела",
                              "выложи", "застели", "постелить", "paint", "make", "change", "set", "lay", "use", "switch", "pick", "выбери", "хочу"]

    static func surface(_ w: AssistantWords) -> AssistantSurface? {
        for (surface, words, exact) in surfaces where exact ? w.word(words) : w.has(words) { return surface }
        if w.has(["ламинат", "паркет", "линолеум", "ковролин", "laminate", "parquet"]) { return .floor }
        if w.word(["обои", "обоями", "обоев", "wallpaper"]) { return .walls }
        return nil
    }

    static func finishQuery(_ w: AssistantWords) -> String? {
        if w.word(["обои", "обоями", "обоев"]) { return "обои" }
        for (stem, canonical) in materials where w.has([stem]) {
            if stem == "дуб", !w.t.contains(where: { $0.hasPrefix("дуб") && !$0.hasPrefix("дубл") }) { continue }
            return canonical
        }
        for (stem, canonical) in colors {
            if stem == "син", !w.t.contains(where: { $0.hasPrefix("син") && $0.count <= 7 }) { continue }
            if stem == "бел", !w.t.contains(where: { $0.hasPrefix("бел") && $0.count <= 7 }) { continue }
            if w.has([stem]) { return canonical }
        }
        return nil
    }

    /// Слова, которыми назван этаж («на второй этаж», «на 2 этаже»), — чтобы разобрать остаток части.
    static func levelWords(_ w: AssistantWords) -> Set<Int>? {
        guard level(w) != nil, let i = w.index(["этаж", "floor", "level", "storey", "story"]) else { return nil }
        var used: Set<Int> = [i]
        for k in [i - 1, i + 1, i - 2, i + 2] where k >= 0 && k < w.t.count {
            if AssistantText.readNumber(w.t, k) != nil || ["перв", "втор", "трет", "четверт", "пят", "first", "second", "third", "fourth", "fifth", "ground", "upper",
                                                          "цокол", "нижн", "верхн"].contains(where: { w.t[k].hasPrefix($0) }) {
                used.insert(k)
                if k > 0, ["на", "в", "во", "on", "to", "the"].contains(w.t[k - 1]) { used.insert(k - 1) }
                if k > 1, w.t[k - 1] == "the", ["on", "to"].contains(w.t[k - 2]) { used.insert(k - 2) }
                break
            }
        }
        return used
    }

    static func level(_ w: AssistantWords) -> Int? {
        guard let i = w.index(["этаж", "floor", "level", "storey", "story"]) else { return nil }
        let ordinals: [(String, Int)] = [("перв", 1), ("втор", 2), ("трет", 3), ("четверт", 4), ("пят", 5), ("first", 1), ("ground", 1), ("second", 2),
                                         ("upper", 2), ("third", 3), ("fourth", 4), ("fifth", 5), ("цокол", 1), ("нижн", 1), ("верхн", 2)]
        for k in [i - 1, i + 1, i - 2, i + 2] where k >= 0 && k < w.t.count {
            if let o = ordinals.first(where: { w.t[k].hasPrefix($0.0) }) { return o.1 }
            if let (v, _) = AssistantText.readNumber(w.t, k), v >= 1, v <= 20, v.rounded() == v { return Int(v) }
        }
        if w.t[i] == "floor" { return nil }
        return nil
    }

    static func daylight(_ w: AssistantWords) -> Double? {
        let quantities = AssistantText.quantities(w.t)
        for q in quantities where q.second == nil {
            let nextWord = q.end < w.t.count ? w.t[q.end] : ""
            let after = q.unit == "hour" ? nextWord : (q.end < w.t.count ? w.t[q.end] : "")
            let hasHour = q.unit == "hour" || ["вечера", "дня", "утра", "ночи", "pm", "am"].contains(after)
            guard hasHour, q.value >= 0, q.value <= 24 else { continue }
            var hour = q.value
            if ["вечера", "дня", "pm"].contains(after), hour < 12 { hour += 12 }
            if after == "ночи", hour == 12 { hour = 0 }
            return hour
        }
        let named: [([String], Double, Bool)] = [
            (["рассвет", "sunrise", "dawn"], 6, false), (["закат", "sunset", "dusk"], 18, false), (["полдень", "полдня", "noon", "midday"], 12, true),
            (["вечер", "evening"], 19, false), (["утр", "morning"], 9, false), (["ночь", "ночью", "ночной", "ночное", "night"], 22, true),
            (["день", "днем", "дневной", "дневное", "дневного", "daytime", "day"], 13, true),
        ]
        for (words, hour, exact) in named where exact ? w.word(words) : w.has(words) {
            if words.first == "утр", !w.t.contains(where: { ["утро", "утром", "утренний", "утреннее", "утреннего", "утреннем"].contains($0) }) { continue }
            return hour
        }
        return nil
    }

    static func camera(_ w: AssistantWords) -> AssistantCamera? {
        if w.word(["сверху", "свысока", "top", "above", "overhead"]) || w.phrase("вид сверху") || w.phrase("bird's eye") || w.phrase("birds eye") { return .top }
        if w.phrase("от двери") || w.phrase("от входа") || w.phrase("из двери") || w.phrase("с порога") || w.phrase("от порога") || w.phrase("из прихожей")
            || w.phrase("from the door") || w.phrase("from the entrance") || w.phrase("from the doorway") { return .door }
        if w.word(["угол", "угла", "углу", "угловой", "угловую", "угловой", "corner"]) { return .corner }
        return nil
    }

    static func mode(_ w: AssistantWords) -> AssistantStudioMode? {
        if w.has(["снаружи", "фасад", "экстерьер", "outside", "exterior", "outdoor"]) || w.phrase("дом целиком") { return .outside }
        if w.word(["план", "плана", "плане", "планом", "планировку", "планировка", "2d", "plan", "чертежом", "схему", "схема"]) || w.phrase("floor plan") { return .plan }
        if w.word(["3d", "объеме", "объемно", "объемный", "внутри", "изнутри", "inside", "interior", "3д"]) { return .inside }
        return nil
    }

    static func studioCommand(_ w: AssistantWords, _ ctx: AssistantContext, _ state: AssistantState) -> (StudioCommand, Double, String?)? {
        let kind = furnitureKind(w)
        // Отмена и возврат
        if w.has(["отмени", "отменить", "отмените", "откати", "undo"]) || w.phrase("шаг назад") || w.phrase("верни как было") || w.phrase("как было") {
            return (.undo, state.studioActive ? 0.9 : 0.7, nil)
        }
        if w.word(["верни", "вернуть", "повтори", "повторить", "redo", "верните"]) && kind == nil && !w.has(["главн", "назад", "home"]) {
            return (.redo, state.studioActive ? 0.9 : 0.7, nil)
        }
        if let n = level(w) { return (.level(n), 0.9, nil) }
        if kind == nil, let hour = daylight(w) { return (.daylight(hour: hour), 0.9, nil) }
        if kind == nil, let view = AssistantRules.camera(w), !w.has(["рендер", "render"]) { return (.camera(view), w.has(["камер", "ракурс", "вид", "camera", "view", "покажи", "посмотр", "show", "look"]) ? 0.9 : 0.75, nil) }
        if w.has(["рендер", "отрендер", "фотореал", "сфотографир", "render", "snapshot"]) || w.has(["сделай", "сними", "take", "make"]) && w.has(["фото", "снимок", "кадр", "картинк", "photo", "picture", "shot"]) {
            return (.render, 0.9, nil)
        }
        if w.has(["кинотур", "видео", "ролик", "video", "movie", "film", "cinematic"]) || w.word(["кино"]) { return (.cineTour, 0.9, nil) }
        if w.has(["прогул", "пройд", "пройт", "погуля", "прогуля", "walk", "stroll"]) || w.word(["тур", "tour"]) && w.has(["3d", "виртуальн", "virtual"]) { return (.walk, 0.9, nil) }
        if w.has(["рулетк", "измер", "замер", "померь", "померя", "померить", "measur", "tape", "ruler", "линейк"]) { return (.measure, 0.9, nil) }
        if w.has(["поверн", "разверн", "поверт", "крутан", "крутни", "покрут", "rotate", "turn", "spin"]) {
            var degrees = AssistantText.quantities(w.t).first?.value ?? 90
            if w.has(["против", "налево", "влево", "left", "counter"]) || w.word(["минус", "minus"]) { degrees = -abs(degrees) }
            return (.rotateSelected(degrees: degrees), 0.9, nil)
        }
        if deletesSelection(w, ctx) { return (.deleteSelected, 0.9, nil) }
        if w.has(["дублир", "продублир", "копи", "скопир", "дубликат", "duplicat", "copy", "clone"]) || w.phrase("еще такой же") || w.phrase("еще один такой") {
            return (.duplicateSelected, 0.9, nil)
        }
        let hasAdd = w.has(addVerbs)
        let spokenSurface = AssistantRules.surface(w)
        if let (furnitureKind, used) = kind, !(spokenSurface != nil && !hasAdd && finishQuery(w) != nil && furnitureKind == "decor") {
            var spokenRoom = AssistantRules.room(w, ctx, exclude: used)
            if spokenRoom == nil, state.lastVerb == "add" { spokenRoom = state.lastRoom }
            let near = anchor(AssistantWords(w.t.enumerated().filter { !used.contains($0.offset) }.map { $0.element }))
            let confidence = hasAdd || state.lastVerb == "add" ? 0.9 : 0.65
            return (.add(kind: furnitureKind, room: spokenRoom, near: near), confidence, "add")
        }
        if let spokenSurface {
            let query = finishQuery(w)
            let hasVerb = w.has(finishVerbs)
            guard query != nil || hasVerb else { return nil }
            let spokenRoom = AssistantRules.room(w, ctx, exclude: [])
            let skip: Set<String> = ["в", "на", "пол", "полы", "стены", "стену", "потолок", "плинтус", "the", "to", "floor", "walls", "ceiling", "make", "a", "it"]
            let text = query ?? w.t.filter { t in !finishVerbs.contains { t.hasPrefix($0) } && !skip.contains(t) && AssistantRules.room(AssistantWords([t]), ctx, exclude: []) == nil }
                .joined(separator: " ")
            return (.finish(surface: spokenSurface, query: text, room: spokenRoom), query != nil ? 0.9 : 0.65, "finish")
        }
        return nil
    }

    /// «Убери это», «удали выбранное», «delete it» — выбранный предмет открытой студии, и только он.
    /// «Удали задачу про клей», «убери уведомления» или закрытая студия — не сюда: фразу разберёт помощник.
    static func deletesSelection(_ w: AssistantWords, _ ctx: AssistantContext) -> Bool {
        guard ctx.studioOpen, ctx.items.isEmpty || ctx.items.contains(where: { $0.selected }) else { return false }
        let verbs: Set<String> = ["удали", "удалить", "удалите", "удаляй", "убери", "уберите", "убрать", "убирай", "delete", "remove"]
        // «Объект» здесь — стройка человека, а не предмет: «удали объект» сюда не относится.
        let pointers: Set<String> = ["это", "этот", "эту", "эта", "этого", "его", "ее", "их", "тот", "ту", "то", "выбранное", "выбранный",
                                     "выбранную", "выбранная", "выделенное", "выделенный", "выделенную", "выделенная", "предмет", "штуку",
                                     "вещь", "отсюда", "тут", "здесь", "вот", "пожалуйста", "сейчас", "нафиг", "нафик", "совсем", "насовсем",
                                     "вообще", "уже", "тоже", "еще", "this", "it", "that", "selected", "selection", "the", "item", "thing", "one",
                                     "please", "here", "now", "too"]
        return w.t.contains(where: verbs.contains) && w.t.allSatisfy { verbs.contains($0) || pointers.contains($0) }
    }

    /// «Открой гостиную», «открой проект Дача» — страница комнаты или другой объект; «покажи гостиную в 3D», «открой кухню в
    /// студии» — студия на этой комнате. Студия уже открыта — остаёмся в ней.
    static func studioOpen(_ w: AssistantWords, _ ctx: AssistantContext, active: Bool) -> AssistantCommand? {
        let spokenMode = mode(AssistantWords(w.t.filter { !$0.hasPrefix("студи") }))
        // «План гостиной» без студии — размеры на странице комнаты.
        let toStudio = active || w.has(["студи", "studio", "редактор"]) || spokenMode == .inside || spokenMode == .outside
        func open(_ name: String) -> AssistantCommand {
            toStudio ? .openStudio(project: name, mode: spokenMode) : .openRoom(name, part: roomPart(w))
        }
        if let own = own(w, ctx, active: active) { return own }
        // Комнату открытого объекта можно назвать и среди других слов: «покажи нашу новую кухню». Другой объект — нет.
        let opening = w.has(openVerbs) || w.has(["студи", "studio"])
        if opening, w.has(["студи", "studio"]) || w.has(["покажи", "show", "открой", "open", "перейди", "go"]),
           let spokenRoom = AssistantRules.room(w, ctx, exclude: []), !w.word(["здесь", "тут", "here"]) || w.has(["студи", "studio"]) {
            return open(spokenRoom)
        }
        return nil
    }

    /// «Вернись назад», «go back» — на «Главную».
    static func isBack(_ w: AssistantWords) -> Bool { w.has(["назад", "back"]) && w.t.allSatisfy(AppGuide.isService) }

    // MARK: Итог: студия открывается до первого студийного шага, комнаты делятся между соседними шагами

    static func bestMode(_ commands: [AssistantCommand]) -> AssistantStudioMode? {
        for c in commands { if case .studio(.mode(let m)) = c { return m } }
        for c in commands {
            guard case .studio(let s) = c else { continue }
            switch s {
            case .level, .add, .deleteSelected, .duplicateSelected, .rotateSelected, .undo, .redo: return .plan
            case .measure: return .plan
            case .removeItem, .selectItem, .moveItem, .rotateItem, .resizeItem, .replaceItem, .listItems, .listDetails: return .plan
            case .addWall, .removeWall, .setWallLength, .setCeilingHeight, .addOpening, .removeOpening: return .plan
            case .viewPref, .units, .mirrorItem, .elevateItem, .renameRoom, .addRoom, .deleteRoom, .searchCatalog: return .plan
            case .open(let request):
                if request == "mode-outside" { return .outside }
                let inside: Set<String> = ["mode-3d", "render", "draft", "hd", "360", "cine", "camera-eye", "camera-top"]
                return inside.contains(request) ? .inside : .plan
            default: return .inside
            }
        }
        return nil
    }

    static func finish(_ input: [AssistantCommand], _ ctx: AssistantContext) -> [AssistantCommand] {
        var commands = input
        let hasStudioStep = commands.contains { if case .studio = $0 { return true }; return false }
        // «Открой 3D‑студию и поставь диван» — функция «студия» превращается в открытие студии; «открой спальню и поставь
        // кровать» — студия на спальне, а не её страница.
        if let step = commands.firstIndex(where: { if case .studio = $0 { return true }; return false }) {
            if let i = commands.firstIndex(of: .openFeature("studio")) { commands[i] = .openStudio(project: nil, mode: nil) }
            if step > 0, case .openRoom(let name, _) = commands[step - 1] { commands[step - 1] = .openStudio(project: name, mode: nil) }
        }
        // Комната общая для соседних «поставь»: «поставь диван и кресло в спальне».
        var i = commands.count - 1
        while i > 0 {
            if case .studio(.add(let k, let r, let n)) = commands[i - 1], r == nil, case .studio(.add(_, let room?, _)) = commands[i] {
                commands[i - 1] = .studio(.add(kind: k, room: room, near: n))
            }
            i -= 1
        }
        guard hasStudioStep, let first = commands.firstIndex(where: { if case .studio = $0 { return true }; return false }) else { return commands }
        let best = bestMode(commands)
        if let open = commands[..<first].lastIndex(where: { if case .openStudio = $0 { return true }; return false }) {
            if case .openStudio(let project, let m) = commands[open], m == nil { commands[open] = .openStudio(project: project, mode: best) }
        } else if !ctx.studioOpen {
            commands.insert(.openStudio(project: nil, mode: best), at: first)
        } else {
            return commands
        }
        // Первый шаг «режим» совпадает с режимом открытия — лишний.
        if let open = commands.firstIndex(where: { if case .openStudio = $0 { return true }; return false }), open + 1 < commands.count,
           case .openStudio(_, let m?) = commands[open], commands[open + 1] == .studio(.mode(m)) {
            commands.remove(at: open + 1)
        }
        return commands
    }
}

// MARK: - Предметы по названию, стены и проёмы, списки, поддержка

extension AssistantRules {
    enum ItemResult {
        case command(StudioCommand, Double)
        /// «Сделай стол шире на 20 см», а размеров стола не знаем.
        case needsSizes
    }

    /// Предмет, названный во фразе: вид, слова вида (`used`), слова имени — с прилагательным перед ним («круглый стол»).
    struct Mention {
        var kind: String
        var used: Set<Int>
        var nameUsed: Set<Int>
        var name: String
        var noun: String
        var start: Int { nameUsed.min() ?? 0 }
    }

    static let removeVerbs = ["удали", "удалить", "убери", "убрать", "уберем", "унеси", "выкин", "выброс", "delete", "remove"]
    static let moveVerbs = ["передвин", "подвин", "сдвин", "двинь", "двигай", "перемест", "перенес", "перетащ", "отодвин", "придвин",
                            "move", "shift", "slide"]
    static let rotateVerbs = ["поверн", "разверн", "поверт", "крутан", "крутни", "покрут", "rotate", "turn", "spin"]
    static let recolorVerbs = ["покрас", "перекрас", "окрас", "сделай", "сделать", "поменя", "смени", "замени", "paint", "make", "colou", "color"]
    static let replaceVerbs = ["замени", "заменить", "поменяй", "поменять", "смени", "сменить", "replace", "swap"]
    static let resizeVerbs = ["сделай", "сделать", "увелич", "уменьш", "растян", "сожми", "сузь", "расширь", "make", "resize", "enlarge", "shrink"]
    /// Слова перед предметом, к которому двигают или возле которого что‑то стоит: «к дивану», «у кровати», «рядом с креслом».
    static let towardWords: Set<String> = ["к", "ко", "до", "у", "возле", "около", "рядом", "вплотную", "напротив", "под", "над",
                                           "to", "towards", "toward", "near", "next", "beside"]
    /// Указательные и притяжательные слова — не прилагательные имени («этот стол», «мой диван»).
    static let pronounWords: Set<String> = ["этот", "эту", "этой", "этого", "этому", "этим", "тот", "ту", "той", "того", "мой", "мою", "моей",
                                            "моего", "свой", "свою", "своей", "своего", "наш", "нашу", "нашей", "какой", "какую", "который",
                                            "которую", "такой", "такую", "весь", "всю", "всей", "его", "ее", "их", "это", "the", "this", "that",
                                            "my", "our", "a", "an"]

    // MARK: Поддержка, экскурсия, списки

    /// «Позови оператора», «соедини с живым человеком», «служба поддержки», «talk to a human».
    static func support(_ w: AssistantWords) -> AssistantCommand? {
        let human = w.has(["оператор", "operator"]) || w.phrase("живой человек") || w.phrase("живым человеком") || w.phrase("живого человека")
            || w.phrase("real person") || w.phrase("human agent") || w.phrase("talk to a human") || w.phrase("speak to a human")
            || w.has(["человек"]) && w.has(["позов", "позва", "соедин", "поговор", "свяж", "связа", "переключ"])
        if human { return .support(operator: true) }
        let question: Set<String> = ["does", "do", "can", "is", "will", "поддерживает", "поддерживаете"]
        if w.has(["поддержк", "техподдерж", "саппорт"]) || w.word(["support"]) && !question.contains(w.t.first ?? "") {
            return w.t.count <= 6 ? .support(operator: false) : nil
        }
        return nil
    }

    /// «Экскурсия по приложению», «проведи тур», «покажи приложение по шагам», «app tour».
    static func isTour(_ w: AssistantWords) -> Bool {
        guard w.word(["тур", "тура", "туром", "tour"]) || w.has(["экскурс"]) else { return false }
        // «3D‑тур», «виртуальный тур», «video tour» — прогулка по своему дому.
        if w.has(["3d", "360", "виртуальн", "видео", "virtual", "video"]) { return false }
        if w.has(["приложени", "программ", "интерфейс", "app"]) { return true }
        // «Экскурсия по квартире» — прогулка по проекту, а не по приложению.
        if w.has(["квартир", "дом", "комнат", "проект", "объект", "house", "apartment", "room", "home"]) { return false }
        if w.has(["экскурс"]) { return true }
        return w.t.count <= 3
    }

    /// «Что в комнате», «что стоит в гостиной», «какая мебель в спальне», «перечисли предметы» — список предметов;
    /// «какие детали нашёл скан», «что нашёл лидар», «детали помещения» — детали со скана.
    static func listing(_ w: AssistantWords, _ ctx: AssistantContext) -> AssistantCommand? {
        let t = w.t
        guard let first = t.first, t.count <= 9 else { return nil }
        let room = AssistantRules.room(w, ctx, exclude: [])
        let found = w.has(["нашел", "нашла", "нашли", "найден", "обнаруж", "увидел", "found", "detect"])
        let details = w.word(["детали", "деталей", "деталь", "деталям", "деталях", "details", "detail"])
        if (details || found && w.has(["скан", "лидар", "scan", "lidar"])) && !w.has(["купи", "заказ", "смет", "оплат", "buy", "order", "estimate", "payment"]) {
            return .studio(.listDetails(room: room))
        }
        let things = w.has(["мебел", "предмет", "furniture", "items", "objects"]) || w.word(["вещи", "вещей"])
        let list = w.has(["перечисл", "список", "назови", "list", "enumerate"])
        if things, list || ["какая", "какие", "что", "what", "which"].contains(first) { return .studio(.listItems(room: room)) }
        if ["что", "what", "whats", "what's"].contains(first), t.count >= 2 {
            let allowed: Set<String> = ["в", "во", "на", "этой", "этом", "комнате", "стоит", "стоят", "есть", "сейчас", "у", "меня", "нас", "тут", "здесь",
                                        "находится", "лежит", "из", "мебели", "is", "in", "the", "this", "room", "there", "here", "s"]
            let rest = t.dropFirst().filter { !allowed.contains($0) }
            let onlyRooms = rest.allSatisfy { AssistantRules.room(AssistantWords([$0]), ctx, exclude: []) != nil }
            if onlyRooms, w.has(["комнат", "room", "здесь", "тут", "here"]) || room != nil { return .studio(.listItems(room: room)) }
        }
        return nil
    }

    // MARK: Предметы

    /// Предмет, названный словом (или двумя) с позиции i: вид и номера слов.
    static func furnitureAt(_ w: AssistantWords, _ i: Int) -> (kind: String, used: Set<Int>)? {
        let t = w.t
        guard i < t.count else { return nil }
        for (kind, words, exact) in furniture {
            for word in words {
                let parts = word.split(separator: " ").map(String.init)
                if parts.count > 1 {
                    if i + parts.count <= t.count, (0..<parts.count).allSatisfy({ t[i + $0] == parts[$0] }) { return (kind, Set(i..<(i + parts.count))) }
                    continue
                }
                let token = t[i]
                let latin = word.unicodeScalars.first.map { $0.isASCII } ?? false
                let hit: Bool
                if word == "тв" { hit = token == "тв" } // не «твой», «твёрдый»
                else { hit = exact ? token == word : latin ? (token == word || token == word + "s" || token == word + "es") : token.hasPrefix(word) }
                guard hit else { continue }
                // «Кухня» — чаще комната; «в ванной», «на столе» — где, а не что.
                if kind == "kitchen", ["кухню", "кухня", "kitchen"].contains(token) { continue }
                if kind == "bathtub", i > 0, ["в", "во", "на", "in"].contains(t[i - 1]) { continue }
                if kind == "table", token == "столе", i > 0, t[i - 1] == "на" { continue }
                return (kind, [i])
            }
        }
        return nil
    }

    static func isAdjective(_ word: String) -> Bool {
        guard word.count >= 4, !pronounWords.contains(word), Double(word) == nil else { return false }
        // «Удалим диван», «выбросим кресло» — глагол, а не «удалимый диван».
        if deleteWords.contains(word) || fillWords.contains(word) { return false }
        // «гостиной», «ванной» — это комната, а не прилагательное предмета.
        if roomStems.contains(where: { $0.1.contains { word.hasPrefix($0) } }) { return false }
        let endings = ["ый", "ий", "ой", "ая", "яя", "ое", "ее", "ые", "ие", "ую", "юю", "ого", "его", "ым", "им", "ых", "их"]
        return endings.contains { word.hasSuffix($0) }
    }

    /// Все предметы, названные во фразе, по порядку слов.
    static func mentions(_ w: AssistantWords) -> [Mention] {
        var out: [Mention] = []
        var i = 0
        while i < w.t.count {
            guard let hit = furnitureAt(w, i) else { i += 1; continue }
            var nameUsed = hit.used
            let first = hit.used.min() ?? i
            if first > 0, isAdjective(w.t[first - 1]) { nameUsed.insert(first - 1) }
            let name = nameUsed.sorted().map { w.t[$0] }.joined(separator: " ")
            let noun = hit.used.sorted().map { w.t[$0] }.joined(separator: " ")
            out.append(Mention(kind: hit.kind, used: hit.used, nameUsed: nameUsed, name: name, noun: noun))
            i = (hit.used.max() ?? i) + 1
        }
        return out
    }

    /// Предмет — куда двигают или возле чего («к дивану», «у кровати», «рядом с креслом»), а не тот, с которым что‑то делают.
    static func isToward(_ w: AssistantWords, _ m: Mention) -> Bool {
        var k = m.start - 1
        while k >= 0 {
            let word = w.t[k]
            if towardWords.contains(word) { return true }
            if word == "с", k > 0, ["рядом", "вместе"].contains(w.t[k - 1]) { return true }
            guard pronounWords.contains(word) else { return false }
            k -= 1
        }
        return false
    }

    /// Двигают сами стены: «подвинь стены», «эту стену сдвинь», «move the walls». «Подвинь к стене», «шкаф к стене» — о предмете.
    static func movesWalls(_ w: AssistantWords) -> Bool {
        func first(_ stems: [String]) -> Int? { w.t.firstIndex { word in stems.contains { word.hasPrefix($0) } } }
        guard let verb = first(moveVerbs), let wall = first(["стен", "перегородк", "wall", "partition"]),
              wall == 0 || !towardWords.contains(w.t[wall - 1]) else { return false }
        return w.t[(min(verb, wall) + 1)..<max(verb, wall)].allSatisfy { pronounWords.contains($0) || ["все", "all", "обе", "both"].contains($0) }
    }

    /// Размер, сказанный голосом, в метрах: «20 см», «1,2 м», «1200 мм»; число без единиц больше `bare` — сантиметры.
    static func size(_ value: Double, _ unit: String?, bare limit: Double = 5) -> Double {
        switch unit {
        case "cm": return value / 100
        case "mm": return value / 1000
        case "m": return value
        default: return value > 1000 ? value / 1000 : (value > limit ? value / 100 : value)
        }
    }

    static func colorWord(_ w: AssistantWords, excluding: Set<Int>) -> String? {
        let words = w.t.enumerated().filter { !excluding.contains($0.offset) }.map { $0.element }
        return AssistantColors.hex(for: words.joined(separator: " "))
    }

    /// Убрать, выбрать, сдвинуть, повернуть, перекрасить, заменить предмет, поменять ему размер — по названию.
    static func itemCommand(_ w: AssistantWords, _ ctx: AssistantContext) -> ItemResult? {
        let all = mentions(w)
        let target = all.first { !isToward(w, $0) }
        let other = all.first { isToward(w, $0) }
        let named = all.reduce(into: Set<Int>()) { $0.formUnion($1.nameUsed) }
        let room = AssistantRules.room(w, ctx, exclude: named)
        let pronoun = w.word(["его", "ее", "это", "этот", "эту", "it", "this"])
        let surfaceNamed = surface(w) != nil
        // «Поставь кресло вместо дивана» — замена.
        if let v = w.t.firstIndex(of: "вместо"), w.has(addVerbs) || w.has(replaceVerbs),
           let old = all.first(where: { $0.start == v + 1 || $0.start == v + 2 && pronounWords.contains(w.t[v + 1]) }),
           let new = all.first(where: { $0.start != old.start }) {
            return .command(.replaceItem(name: old.name, kind: new.name), 0.85)
        }
        if w.has(removeVerbs) {
            // «Убери это» — выбранное (deleteSelected); «убери стену 2», «убери окно» — правка плана.
            guard let target else { return nil }
            return .command(.removeItem(name: target.name, room: room), 0.9)
        }
        if w.has(["выбери", "выдели", "select", "highlight"]), let target, !surfaceNamed {
            return .command(.selectItem(name: target.name, room: room), 0.9)
        }
        if w.has(moveVerbs) {
            if let move = moveCommand(w, target: target, other: other) { return .command(move, 0.9) }
            // «Передвинь диван» — куда, не сказано: выбрать его, дальше пальцем или следующей фразой.
            if let target { return .command(.selectItem(name: target.name, room: room), 0.7) }
            return nil
        }
        if w.has(rotateVerbs), let target, !w.word(["on", "off"]) {
            var degrees = AssistantText.quantities(w.t).first { $0.unit == nil || $0.unit == "deg" }?.value ?? 90
            if w.has(["против", "налево", "влево", "left", "counter"]) || w.word(["минус", "minus"]) { degrees = -abs(degrees) }
            return .command(.rotateItem(name: target.name, degrees: degrees), 0.9)
        }
        // «Замени стол на круглый» — замена; «замени диван на серый», «поменяй цвет дивана на синий» — перекраска.
        let swap = w.has(replaceVerbs) ? replacement(w, target) : nil
        let swapIsColor = swap.map { AssistantColors.isColorOnly($0) } ?? false
        if target != nil || pronoun, !surfaceNamed, !w.has(addVerbs), swap == nil || swapIsColor, let color = colorWord(w, excluding: named),
           w.has(recolorVerbs) || w.has(["цвет", "colou", "color"]) {
            return .command(.recolorItem(name: target?.name, color: color), 0.9)
        }
        if let target, let swap, !surfaceNamed, !swapIsColor {
            return .command(.replaceItem(name: target.name, kind: swap), 0.85)
        }
        return resizeCommand(w, ctx, target: target, pronoun: pronoun)
    }

    /// Чем заменить: слова после «на» («круглый» → «круглый стол», «угловой диван», «кресло»).
    static func replacement(_ w: AssistantWords, _ target: Mention?) -> String? {
        guard let target, let on = w.t.indices.last(where: { ["на", "with", "for", "to"].contains(w.t[$0]) }), on > (target.used.max() ?? 0) else { return nil }
        let rest = Array(w.t[(on + 1)...]).filter { !pronounWords.contains($0) && !["такой", "такую", "другой", "другую", "one"].contains($0) }
        guard !rest.isEmpty else { return nil }
        // Только цвет — это перекраска, её разбирает вызывающий.
        if AssistantColors.isColorOnly(rest.joined(separator: " ")) { return rest.joined(separator: " ") }
        if let other = mentions(AssistantWords(rest)).first {
            return other.name
        }
        return (rest + [target.noun]).joined(separator: " ")
    }

    /// «Передвинь диван к окну», «сдвинь стол влево на 50 см», «подвинь кровать к стене», «передвинь шкаф в угол»,
    /// «передвинь кресло к дивану», «отодвинь стол от стены», «move the sofa to the window».
    static func moveCommand(_ w: AssistantWords, target: Mention?, other: Mention?) -> StudioCommand? {
        let t = w.t
        var direction: String? = nil
        var toward: String? = nil
        if w.word(["влево", "налево", "левее", "left"]) { direction = "left" }
        else if w.word(["вправо", "направо", "правее", "right"]) { direction = "right" }
        else if w.word(["вперед", "forward", "forwards"]) { direction = "forward" }
        else if w.word(["назад", "back", "backward", "backwards"]) { direction = "back" }
        if w.word(["центр", "центру", "центре", "середину", "середине", "center", "centre", "middle"]) { direction = "center" }
        if let other {
            toward = other.name
        } else {
            let from: Set<String> = ["от", "from", "away"]
            for (i, word) in t.enumerated() {
                let anchor: String?
                if word.hasPrefix("окн") || word.hasPrefix("окош") || word == "window" { anchor = "окно" }
                else if word.hasPrefix("двер") || word.hasPrefix("вход") || word == "door" || word == "entrance" { anchor = "дверь" }
                else if ["угол", "угла", "углу", "corner"].contains(word) { anchor = "угол" }
                else if word.hasPrefix("стен") || word == "wall" { anchor = "стена" }
                else { anchor = nil }
                guard let anchor else { continue }
                if i > 0, from.contains(t[i - 1]) {
                    if anchor == "стена", direction == nil { direction = "forward" } // «от стены» — вперёд, в комнату
                    continue
                }
                toward = anchor
                break
            }
        }
        let distance = AssistantText.quantities(t).first { q in q.unit == nil || ["m", "cm", "mm"].contains(q.unit ?? "") }
        let meters = distance.map { size($0.value, $0.unit) }
        guard direction != nil || toward != nil || meters != nil else { return nil }
        return .moveItem(name: target?.name, direction: direction, meters: meters, toward: toward)
    }

    /// Предмет студии с размерами, о котором речь: по виду или по слову названия; при нескольких — выбранный, затем самый большой.
    static func knownItem(_ target: Mention?, _ ctx: AssistantContext) -> AssistantItem? {
        guard let target else { return ctx.items.first { $0.selected } }
        let stems = target.noun.split(separator: " ").map { AssistantText.stem(String($0)) }.filter { $0.count >= 3 }
        let hits = ctx.items.filter { item in
            if !item.kind.isEmpty, item.kind == target.kind { return true }
            let words = AssistantText.tokens(AssistantText.normalize(item.name)).map(AssistantText.stem)
            return words.contains { word in word.count >= 3 && stems.contains { word.hasPrefix($0) || $0.hasPrefix(word) } }
        }
        return hits.first { $0.selected } ?? hits.max { $0.width * $0.depth < $1.width * $1.depth }
    }

    enum Dimension { case width, depth, height, long, both }

    static let comparatives: [(String, Dimension, Double)] = [
        ("шире", .width, 1), ("пошире", .width, 1), ("уже", .width, -1), ("поуже", .width, -1), ("длиннее", .long, 1), ("подлиннее", .long, 1),
        ("короче", .long, -1), ("покороче", .long, -1), ("выше", .height, 1), ("повыше", .height, 1), ("ниже", .height, -1), ("пониже", .height, -1),
        ("глубже", .depth, 1), ("больше", .both, 1), ("побольше", .both, 1), ("крупнее", .both, 1), ("меньше", .both, -1), ("поменьше", .both, -1),
        ("компактнее", .both, -1), ("wider", .width, 1), ("narrower", .width, -1), ("longer", .long, 1), ("shorter", .long, -1), ("taller", .height, 1),
        ("higher", .height, 1), ("lower", .height, -1), ("deeper", .depth, 1), ("bigger", .both, 1), ("larger", .both, 1), ("smaller", .both, -1),
    ]

    /// «Сделай стол шире на 20 см», «диван поменьше», «стол шириной 1,2 м», «сделай кровать 180 на 200», «увеличь ковёр на 20 %».
    static func resizeCommand(_ w: AssistantWords, _ ctx: AssistantContext, target: Mention?, pronoun: Bool) -> ItemResult? {
        guard target != nil || pronoun, !w.has(addVerbs) else { return nil }
        let t = w.t
        let verb = w.has(resizeVerbs)
        var change: (Dimension, Double)? = nil
        for (word, dimension, sign) in comparatives where t.contains(word) {
            // «Уже» — это и «уже поставил»: размер, только если «сделай … уже» или «уже на 10 см».
            if word == "уже", !verb, !t.contains("на") { continue }
            change = (dimension, sign)
            break
        }
        if change == nil {
            if w.has(["увелич", "расширь", "растян", "enlarge"]) { change = (.both, 1) }
            else if w.has(["уменьш", "сожми", "shrink"]) { change = (.both, -1) }
        }
        let quantities = AssistantText.quantities(t).filter { q in q.unit == nil || ["m", "cm", "mm", "pct"].contains(q.unit ?? "") }
        var width: Double? = nil, depth: Double? = nil, height: Double? = nil
        if let (dimension, sign) = change {
            let q = quantities.first
            guard let item = knownItem(target, ctx) else { return .needsSizes }
            func apply(_ value: Double) -> Double {
                if let q, q.unit == "pct" { return value * (1 + sign * q.value / 100) }
                if let q { return value + sign * size(q.value, q.unit) }
                return dimension == .both ? value * (sign > 0 ? 1.2 : 0.8) : value + sign * 0.1
            }
            switch dimension {
            case .width: width = apply(item.width)
            case .depth: depth = apply(item.depth)
            case .height:
                guard let h = item.height else { return .needsSizes }
                height = apply(h)
            case .long:
                if item.depth > item.width { depth = apply(item.depth) } else { width = apply(item.width) }
            case .both:
                width = apply(item.width); depth = apply(item.depth)
            }
        } else {
            var long: Double? = nil
            for q in quantities where q.unit != "pct" {
                let before = q.start > 0 ? t[q.start - 1] : ""
                let label: String? = before.hasPrefix("глубин") || before == "depth" ? "depth" : q.label
                if let second = q.second, label == nil {
                    width = size(q.value, q.unit); depth = size(second, q.unit)
                    continue
                }
                switch label {
                case "width": width = size(q.value, q.unit)
                case "depth": depth = size(q.value, q.unit)
                case "height": height = size(q.value, q.unit)
                case "length": long = size(q.value, q.unit)
                default: break
                }
            }
            if let long {
                if let item = knownItem(target, ctx), item.depth > item.width { depth = long } else { width = long }
            }
            guard width != nil || depth != nil || height != nil, verb || target != nil && t.count <= 6 else { return nil }
        }
        func fix(_ value: Double?) -> Double? { value.map { (min(10, max(0.1, $0)) * 100).rounded() / 100 } }
        return .command(.resizeItem(name: target?.name, width: fix(width), depth: fix(depth), height: fix(height)), 0.85)
    }

    // MARK: Стены, проёмы, потолок

    /// Проём, названный во фразе: "window", "door", "arch", "opening"; «у окна», «от двери» — место, а не проём.
    static func openingKind(_ w: AssistantWords) -> String? {
        let t = w.t
        let place: Set<String> = ["у", "от", "возле", "около", "напротив", "из", "под", "над", "между", "near", "from", "by", "under", "between"]
        for (i, word) in t.enumerated() {
            let kind: String?
            if word.hasPrefix("окн") || word.hasPrefix("окош") || word == "window" || word == "windows" { kind = "window" }
            else if word.hasPrefix("двер") || word == "door" || word == "doors" { kind = "door" }
            else if word.hasPrefix("арк") || word == "arch" || word == "archway" { kind = "arch" }
            else if word.hasPrefix("проем") || word.hasPrefix("проход") || word == "opening" || word == "doorway" { kind = "opening" }
            else { kind = nil }
            guard let kind else { continue }
            if i > 0, place.contains(t[i - 1]) { continue }
            return kind
        }
        return nil
    }

    /// Буква стены сразу после слова «стена». Предлог или союз («стену в гостиной») буквой не считаем: одна буква значит стену,
    /// только если она последняя или за ней число («стену В 3 метра» — нет: так говорят и про длину).
    private static func wallLetter(_ t: [String], at k: Int) -> Int? {
        guard k < t.count, let index = WallLetters.index(t[k]) else { return nil }
        let words: Set<String> = ["а", "в", "и", "к", "о", "a", "i"]
        if words.contains(t[k]), k + 1 < t.count { return nil }
        return WallLetters.base + index
    }

    /// Номер стены: «стена 2», «стену номер 3», «вторую стену», «wall 2»; `at` — где во фразе это число.
    static func wallNumber(_ w: AssistantWords) -> (number: Int, at: Int)? {
        let t = w.t
        guard let i = w.index(["стен", "перегородк", "wall"]) else { return nil }
        var k = i + 1
        if k < t.count, ["номер", "number", "no", "n"].contains(t[k]) { k += 1 }
        if let (value, next) = AssistantText.readNumber(t, k), value >= 1, value <= 40, value.rounded() == value {
            // «стена 3 метра» — это длина, а не номер.
            let unitAfter = next < t.count ? AssistantText.unit(t[next]) : nil
            if !["m", "cm", "mm"].contains(unitAfter ?? "") { return (Int(value), k) }
        }
        if k < t.count, ["буква", "букву", "letter"].contains(t[k]), k + 1 < t.count, let index = WallLetters.index(t[k + 1]) { return (WallLetters.base + index, k + 1) }
        if let letter = wallLetter(t, at: k) { return (letter, k) }
        let ordinals: [(String, Int)] = [("перв", 1), ("втор", 2), ("трет", 3), ("четверт", 4), ("пят", 5), ("шест", 6), ("седьм", 7), ("восьм", 8),
                                         ("first", 1), ("second", 2), ("third", 3), ("fourth", 4), ("fifth", 5), ("sixth", 6)]
        if i > 0, let hit = ordinals.first(where: { t[i - 1].hasPrefix($0.0) }) { return (hit.1, i - 1) }
        return nil
    }

    /// Новая длина стены (метры): число с единицами, подписанное «длиной», или после «сделай/поменяй»; не номер стены.
    static func wallLength(_ w: AssistantWords, number: (number: Int, at: Int)) -> Double? {
        let quantities = AssistantText.quantities(w.t).filter { q in q.unit == nil || ["m", "cm", "mm"].contains(q.unit ?? "") }
        let verb = w.has(["сделай", "сделать", "поменя", "измени", "поставь", "установи", "make", "set", "change"])
        for q in quantities {
            if q.start == number.at {
                // «стену 2 на 3 метра»: второе число — длина.
                if let second = q.second { return size(second, q.unit, bare: 50) }
                continue
            }
            if q.start <= number.at && number.at < q.end { continue }
            if q.label == "length" || q.unit != nil || verb { return size(q.value, q.unit, bare: 50) }
        }
        return nil
    }

    static func ceilingHeight(_ w: AssistantWords) -> Double? {
        guard w.has(["потол", "ceiling"]) else { return nil }
        // «Подними потолок на 10 см» — на сколько, а высоты не знаем: пусть ответит помощник.
        if w.has(["подним", "опуст", "выше", "ниже", "raise", "lower"]) && w.word(["на", "by"]) { return nil }
        guard let q = AssistantText.quantities(w.t).first(where: { $0.unit == nil || ["m", "cm", "mm"].contains($0.unit ?? "") }) else { return nil }
        return size(q.value, q.unit, bare: 10)
    }

    static func openingWidth(_ w: AssistantWords, skipping wall: (number: Int, at: Int)?) -> Double? {
        let quantities = AssistantText.quantities(w.t).filter { q in q.unit == nil || ["m", "cm", "mm"].contains(q.unit ?? "") }
        for q in quantities where q.start != wall?.at {
            if q.label == "width" || q.unit != nil { return size(q.value, q.unit) }
        }
        return nil
    }

    static func wallAxis(_ w: AssistantWords) -> String? {
        if w.has(["вдоль", "along", "lengthwise"]) { return "along" }
        if w.has(["поперек", "across"]) { return "across" }
        if w.has(["горизонтальн", "horizontal"]) { return "x" }
        if w.has(["вертикальн", "vertical"]) { return "y" }
        return nil
    }

    static func wallFraction(_ w: AssistantWords) -> Double? {
        if w.has(["пополам", "посередин", "посредин", "середин", "half", "middle"]) || w.phrase("по центру") || w.phrase("в центре") { return 0.5 }
        if w.word(["треть", "трети", "third"]) { return 1.0 / 3 }
        if w.word(["четверть", "четверти", "quarter"]) { return 0.25 }
        if let q = AssistantText.quantities(w.t).first(where: { $0.unit == "pct" }), q.value > 0, q.value < 100 { return q.value / 100 }
        return nil
    }

    /// «Добавь стену», «раздели комнату пополам», «убери стену 2», «стена 3 — 4 метра», «добавь окно на стену 2»,
    /// «убери дверь», «потолок 2,7». Предмет во фразе — это не про стены («поставь шкаф у стены»).
    static func planCommand(_ w: AssistantWords, _ ctx: AssistantContext) -> StudioCommand? {
        guard mentions(w).isEmpty else { return nil }
        if w.has(["измер", "замер", "померь", "померя", "measur", "рулетк", "tape"]) { return nil }
        let room = AssistantRules.room(w, ctx, exclude: [])
        let wallNoun = w.has(["стен", "перегородк", "wall", "partition"])
        let opening = openingKind(w)
        let material = finishQuery(w)
        let number = wallNumber(w)
        let removing = w.has(removeVerbs) || w.has(["снеси", "снести", "снесем", "сломай", "демонтир", "залож", "заделай", "заделать", "заделаем", "demolish"])
        if removing {
            if let opening { return .removeOpening(kind: opening, room: room, wall: number?.number) }
            if wallNoun, material == nil { return .removeWall(room: room, number: number?.number) }
            return nil
        }
        let adding = w.has(addVerbs) || w.has(["прорез", "пробей", "пробить", "сделай", "сделать", "создай", "cut", "make", "create", "build"])
        let comparative = comparatives.contains { w.t.contains($0.0) }
        if let opening, adding, material == nil, !comparative {
            return .addOpening(kind: opening, room: room, wall: number?.number, width: openingWidth(w, skipping: number))
        }
        if wallNoun, opening == nil, let number, material == nil, let meters = wallLength(w, number: number) {
            return .setWallLength(room: room, number: number.number, meters: meters)
        }
        let splitting = w.has(["раздели", "разделить", "split", "divide"])
        let roomParts = w.has(["комнат", "room", "пополам", "половин", "част", "зон", "half", "two"]) || w.word(["две", "два"])
        if opening == nil, material == nil, number == nil, !comparative, adding && wallNoun || splitting && (wallNoun || roomParts) {
            return .addWall(room: room, axis: wallAxis(w), at: wallFraction(w))
        }
        if material == nil, let meters = ceilingHeight(w) { return .setCeilingHeight(room: room, meters: meters) }
        return nil
    }
}

// MARK: - Экран студии: листы, вид и привязки, снимок, комнаты, каталог

extension AssistantRules {
    /// Итог разбора экрана студии.
    enum ScreenResult {
        case commands([StudioCommand], Double)
        /// Понятно, что хотят, но не хватает данных («подними ещё на 20 см», а высоты не знаем) — ответит помощник.
        case ask
    }

    static let showVerbs = ["открой", "открыть", "покажи", "показать", "отобраз", "перейди", "зайди", "вызови", "open", "show", "go"]
    static let hideVerbs = ["скрой", "скрыть", "скрыт", "спрячь", "спрята", "убери", "убрать", "hide"]
    static let roomNouns = ["комнат", "помещени", "room"]
    /// Комната словом → название в именительном падеже («детскую» → «Детская»).
    static let roomTitles: [(String, String)] = [
        ("гостин", "Гостиная"), ("спальн", "Спальня"), ("кухн", "Кухня"), ("ванн", "Ванная"), ("туалет", "Туалет"), ("санузел", "Санузел"),
        ("санузл", "Санузел"), ("прихож", "Прихожая"), ("коридор", "Коридор"), ("детск", "Детская"), ("кабинет", "Кабинет"), ("балкон", "Балкон"),
        ("лоджи", "Лоджия"), ("столов", "Столовая"), ("гардеробн", "Гардеробная"), ("холл", "Холл"), ("мансард", "Мансарда"), ("террас", "Терраса"),
        ("веранд", "Веранда"), ("прачечн", "Прачечная"), ("кладов", "Кладовая"), ("игров", "Игровая"), ("мастерск", "Мастерская"),
        ("библиотек", "Библиотека"), ("котельн", "Котельная"), ("гараж", "Гараж"),
    ]

    /// «Отключи», «выключи», «убери», «скрой», «без», «не», «off».
    static func isOff(_ w: AssistantWords) -> Bool {
        w.has(["отключ", "выключ", "убери", "убрать", "сними", "снять", "скрой", "скрыть", "спрячь", "disable", "hide", "remove"])
            || w.word(["без", "не", "нет", "off", "no", "without", "dont", "don't"])
    }

    /// Только в открытой студии и раньше функций витрины: «360» и «панорама» (открывают прогулку), «кинопрогулка», «поделись»,
    /// «отправь чертежи», «экспорт в DXF», «ИИ‑дизайн», «новый стиль комнаты», «обставь комнату».
    static func studioEarly(_ w: AssistantWords, _ state: AssistantState) -> [StudioCommand]? {
        guard state.studioActive else { return nil }
        if w.word(["360"]) || w.has(["панорам", "panoram"]) || w.all(["жив", "рендер"]) || w.all(["live", "render"]) {
            // «Поверни на 360» — поворот, а не панорама.
            return w.has(rotateVerbs) ? nil : [.open("360")]
        }
        if w.has(["кинопрогул"]) { return [.cineTour] }
        let message = w.has(["смс", "sms", "сообщени", "message", "весточк"])
        if w.has(["поделит", "поделис", "поделю", "экспорт", "выгруз", "share", "export"])
            || w.has(["отправ", "пошли", "скинь", "send"]) && !message && !w.has(["рендер", "render"]) {
            return [.open(sharing(w))]
        }
        let design = w.has(["дизайн", "design", "редизайн", "redesign", "restyle", "обстав", "furnish"]) || w.all(["нов", "стил"])
            || w.all(["стил", "комнат"]) || w.all(["расстав", "мебел"])
        if design, !w.has(["фото", "скан", "проект", "цен", "стоим", "сколько", "вкладк", "photo", "scan", "project", "price", "cost", "tab"]) {
            return [.open("ai-design")]
        }
        return nil
    }

    /// Что отправить из студии: «чертежи», «набор чертежей», «DXF», «смету» — каждое своим файлом; картинка — только «картинка плана».
    static func sharing(_ w: AssistantWords) -> String {
        if w.has(["dxf", "dwg", "автокад", "autocad"]) || w.word(["cad"]) { return "dxf" }
        if w.has(["смет", "estimate"]) { return "estimate-pdf" }
        if w.has(["картинк", "изображен", "скриншот", "picture", "image", "png"]) { return w.has(["план", "plan"]) ? "share-plan" : "share" }
        if w.has(["чертеж", "drawing", "blueprint"]) { return w.has(["набор", "альбом", "комплект", "все", "set", "album", "all"]) ? "drawing-set" : "drawings" }
        return w.has(["план", "plan"]) ? "drawings" : "share"
    }

    /// Экран студии раньше предметов по названию и стен: единицы, вид и привязки, лист предмета, «отрази», высота над полом,
    /// комнаты, формат кадра и снимок, поиск в каталоге, листы, смета, «Вид и привязки», камера на уровне глаз, «вписать план».
    static func studioScreen(_ w: AssistantWords, _ ctx: AssistantContext, _ state: AssistantState) -> ScreenResult? {
        func one(_ c: StudioCommand, _ confidence: Double = 0.9) -> ScreenResult { .commands([c], confidence) }
        let active = state.studioActive
        if active, let units = studioUnits(w) { return one(.units(units)) }
        if active, let prefs = viewPrefs(w, ctx) { return .commands(prefs, 0.9) }
        if active, let sheet = objectSheet(w, ctx) { return .commands(sheet, 0.85) }
        if let flipped = mirror(w) { return one(flipped) }
        if let lift = elevation(w, ctx) { return lift }
        if let added = addRoom(w, ctx) { return one(added, 0.85) }
        if active, let renamed = renameRoom(w, ctx) { return one(renamed, 0.85) }
        if active, let deleted = deleteRoom(w, ctx) { return one(deleted, 0.85) }
        if let shot = snapshot(w, state) { return .commands(shot, 0.9) }
        if let search = catalogSearch(w, ctx, state) { return one(search, 0.85) }
        if let request = studioRequest(w, state) { return one(.open(request)) }
        return nil
    }

    // MARK: Единицы и «Вид и привязки»

    /// «Единицы в метрах», «размеры в сантиметрах», «переключи на миллиметры», «в метрах», «units in meters».
    static func studioUnits(_ w: AssistantWords) -> String? {
        let t = w.t
        let families: [(String, Set<String>)] = [
            ("mm", ["мм", "миллиметр", "миллиметра", "миллиметры", "миллиметров", "миллиметрах", "mm", "millimeter", "millimeters", "millimetre", "millimetres"]),
            ("cm", ["см", "сантиметр", "сантиметра", "сантиметры", "сантиметров", "сантиметрах", "cm", "centimeter", "centimeters", "centimetre", "centimetres"]),
            ("m", ["м", "метр", "метра", "метры", "метров", "метрах", "m", "meter", "meters", "metre", "metres"]),
        ]
        guard let i = t.firstIndex(where: { token in families.contains { $0.1.contains(token) } }),
              let unit = families.first(where: { $0.1.contains(t[i]) })?.0 else { return nil }
        guard AssistantText.quantities(t).isEmpty, mentions(w).isEmpty, !w.has(moveVerbs),
              !w.has(["измер", "замер", "померь", "рулетк", "measur", "tape"]) else { return nil }
        let named = w.has(["единиц", "unit", "размер", "подпис", "dimension", "label"])
        let switching = w.has(["переключ", "переведи", "перевести", "поменя", "смени", "сделай", "показывай", "покажи", "считай",
                               "switch", "use", "change", "show", "set"])
        let preposition = i > 0 && ["в", "во", "на", "in", "to", "into"].contains(t[i - 1])
        guard named || preposition && (switching || t.count <= 3) || t.count == 1 else { return nil }
        return unit
    }

    /// «Отключи привязку к стенам», «привязка к сетке», «закрепи стены», «скрой мебель», «верни мебель», «размеры снаружи», «скрой размеры».
    static func viewPrefs(_ w: AssistantWords, _ ctx: AssistantContext) -> [StudioCommand]? {
        guard AssistantText.quantities(w.t).isEmpty else { return nil }
        let off = isOff(w)
        let walls = w.has(["стен", "wall"])
        if w.has(["привяз", "привяж", "прилип", "примагнич", "магнит", "snap"]) {
            var names: [String] = []
            if walls { names.append("snapWalls") }
            if w.has(["предмет", "мебел", "объект", "сосед", "object", "furniture", "item"]) { names.append("snapObjects") }
            if w.has(["сетк", "grid"]) { names.append("snapGrid") }
            if names.isEmpty {
                // «Привязки», «открой привязки» — лист «Вид и привязки» (`studioRequest`).
                guard off || w.has(["включ", "верни", "enable"]) || w.word(["on"]) else { return nil }
                names = off ? ["snapWalls", "snapObjects", "snapGrid"] : ["snapWalls", "snapObjects"]
            }
            return names.map { StudioCommand.viewPref($0, !off) }
        }
        // «Покажи сетку», «убери сетку» — привязка к сетке 10 см (сетка видна, пока она включена).
        if w.has(["сетк", "grid"]), !w.has(["плитк", "кафел", "tile"]), mentions(w).isEmpty {
            return [.viewPref("snapGrid", !off)]
        }
        // «Сделай фон светлым», «верни чёрный фон»: фон самой студии, а не цвет стен.
        if w.word(["фон", "фона", "фоном", "background"]), !walls {
            if w.has(["светл", "бел", "light", "white"]) { return [.viewPref("lightBackground", !off)] }
            if w.has(["чёрн", "черн", "тёмн", "темн", "black", "dark"]) { return [.viewPref("lightBackground", off)] }
        }
        if walls, finishQuery(w) == nil, openingKind(w) == nil {
            let moving = w.has(["двиг", "тян", "тащ", "перемещ", "move", "drag"])
            if w.has(["откреп", "разблок", "unlock", "освобод"]) || moving && w.has(["разреш", "дай", "можно", "allow", "let"]) {
                return [.viewPref("lockWalls", false)]
            }
            if w.has(["закреп", "зафикс", "заблок", "lock", "freeze", "запрет"]) || moving && w.word(["не", "нельзя", "dont", "don't"]) {
                return [.viewPref("lockWalls", true)]
            }
        }
        let furniture = w.has(["мебел", "furniture"]) || w.word(["предметы", "предметов", "вещи"])
        if furniture, !w.has(["каталог", "вкладк", "библиотек", "купи", "покуп", "список", "фото", "файл", "добав", "поставь", "расстав", "обстав",
                              "найди", "поиск", "подбер", "catalog", "tab", "buy", "shop", "list", "photo", "file", "add", "find", "search"]) {
            if w.has(hideVerbs) || w.has(["выключ", "отключ"]) || w.word(["без", "without"]) { return [.viewPref("hideFurniture", true)] }
            let back = w.has(["верни", "вернуть", "включ", "отобраз", "unhide"]) || w.word(["снова", "опять", "обратно", "again", "back"])
            // «Покажи мебель» при скрытой мебели — вернуть её; иначе это каталог (`studioRequest`).
            if back || ctx.furnitureHidden && w.has(["покажи", "показать", "show"]) { return [.viewPref("hideFurniture", false)] }
        }
        if w.has(["размер", "dimension", "measurement"]) || w.has(["длин"]) && walls {
            guard mentions(w).isEmpty, !w.has(["предмет", "выбран", "item", "selected", "object"]) else { return nil }
            let inside = w.has(["внутр", "inside", "inner"])
            let outside = w.has(["снаруж", "наружн", "внешн", "габарит", "общие", "outside", "outer", "overall"])
            let show = w.has(["покажи", "показ", "включ", "верни", "отобраз", "show", "enable"]) || w.word(["on"])
            guard inside || outside || off || show else { return nil }
            var out: [StudioCommand] = []
            if inside || !outside { out.append(.viewPref("dimsInside", !off)) }
            if outside || !inside { out.append(.viewPref("dimsOutside", !off)) }
            return out
        }
        return nil
    }

    // MARK: Предмет: лист, «отрази», высота над полом

    /// «Размеры дивана», «открой размер», «вид и материал», «поменяй ткань у кресла» — лист предмета; предмет по названию выбирается.
    static func objectSheet(_ w: AssistantWords, _ ctx: AssistantContext) -> [StudioCommand]? {
        guard AssistantText.quantities(w.t).isEmpty, !comparatives.contains(where: { w.t.contains($0.0) }) else { return nil }
        let size = w.has(["размер", "габарит", "size", "dimension"])
        let look = w.has(["материал", "ткан", "обивк", "фактур", "fabric", "upholster", "material"])
        guard size || look, surface(w) == nil, colorWord(w, excluding: []) == nil else { return nil }
        let all = mentions(w)
        let target = all.first { !isToward(w, $0) }
        let pointer = w.word(["его", "ее", "это", "этот", "эту", "этого", "it", "this"]) || w.has(["предмет", "выбран", "item", "selected", "object"])
        if target == nil, !pointer {
            // «Открой размер», «поменяй материал», «вид и материал»; «покажи размеры» — размеры на плане (`viewPrefs`).
            let singular = w.word(["размер", "size", "материал", "material", "ткань", "обивку", "fabric"])
            let verb = w.has(["открой", "покажи", "измени", "поменя", "смени", "задай", "open", "show", "edit", "change", "set"])
            guard singular, verb || w.all(["вид", "материал"]) || w.t.count <= 2 else { return nil }
        }
        let named = all.reduce(into: Set<Int>()) { $0.formUnion($1.nameUsed) }
        var out: [StudioCommand] = []
        if let target { out.append(.selectItem(name: target.name, room: AssistantRules.room(w, ctx, exclude: named))) }
        out.append(.open(size ? "object-size" : "object-look"))
        return out
    }

    /// «Отрази диван», «отзеркаль», «переверни зеркально», «mirror the sofa», «flip it».
    static func mirror(_ w: AssistantWords) -> StudioCommand? {
        let t = w.t
        let english = w.word(["flip", "flipped"]) || t.first == "mirror" && t.count > 1
        guard w.has(["отраз", "отзеркал", "зеркальн", "переверн"]) || english else { return nil }
        guard !w.has(addVerbs), !w.has(["комнат", "план", "дом", "этаж", "room", "plan", "house"]) else { return nil }
        let target = mentions(w).first { mention in
            guard let i = mention.used.min() else { return false }
            // «Зеркально», «mirror …» в начале — это слово действия, а не предмет «зеркало».
            if t[i].hasPrefix("зеркальн") || i == 0 && t[i] == "mirror" { return false }
            return !isToward(w, mention)
        }
        return .mirrorItem(name: target?.name)
    }

    /// «Подними полку на 1,2 м», «опусти тумбу на пол», «полка в 90 см от пола», «повесь телевизор на высоте 1,2 м», «raise the shelf to 1.2 m».
    /// Высота итоговая; «ещё на 20 см», «опусти на 10 см» — от текущей, если она известна (`AssistantItem.elevation`), иначе — помощнику.
    static func elevation(_ w: AssistantWords, _ ctx: AssistantContext) -> ScreenResult? {
        let t = w.t
        let raising = w.has(["подним", "подыми", "приподн", "raise", "lift"])
        let lowering = w.has(["опуст", "приспуст", "lower"])
        let floorPhrase = w.phrase("над полом") || w.phrase("от пола") || w.phrase("на высоту") || w.phrase("на высоте")
            || w.phrase("above the floor") || w.phrase("off the floor") || w.phrase("from the floor")
        guard raising || lowering || floorPhrase else { return nil }
        guard !w.has(["потол", "ceiling", "камер", "camera", "этаж", "level", "storey", "свет", "цен", "бюджет", "price", "budget"]) else { return nil }
        let toFloor = w.phrase("на пол") || w.phrase("до пола") || w.phrase("к полу") || w.phrase("to the floor") || w.phrase("on the floor")
            || w.phrase("onto the floor")
        // «Lower floor» — этаж, а не высота предмета.
        if w.word(["floor", "floors"]), !floorPhrase, !toFloor { return nil }
        let quantity = AssistantText.quantities(t).first { $0.unit == nil || ["m", "cm", "mm"].contains($0.unit ?? "") }
        func metres(_ q: AssistantText.Quantity) -> Double { size(q.value, q.unit, bare: 3) }
        func fix(_ v: Double) -> Double { (min(5, max(0, v)) * 100).rounded() / 100 }
        if w.has(addVerbs), !raising, !lowering {
            // «Повесь телевизор на высоте 1,2 м» — поставить и сразу поднять: новый предмет становится выбранным.
            guard floorPhrase, let q = quantity, let (kind, used) = furnitureKind(w) else { return nil }
            let rest = AssistantWords(t.enumerated().filter { !used.contains($0.offset) }.map { $0.element })
            let add = StudioCommand.add(kind: kind, room: AssistantRules.room(w, ctx, exclude: used), near: anchor(rest))
            return .commands([add, .elevateItem(name: nil, meters: fix(metres(q)))], 0.85)
        }
        guard !w.has(["стен", "wall", "окн", "window", "двер", "door", "штор", "curtain"]) else { return nil }
        let all = mentions(w)
        let target = all.first { !isToward(w, $0) }
        let pointer = w.word(["его", "ее", "это", "этот", "эту", "it", "this"]) || w.has(["предмет", "выбран", "item", "selected"])
        if toFloor, quantity == nil { return .commands([.elevateItem(name: target?.name, meters: 0)], 0.9) }
        guard let q = quantity else {
            // Высоту не сказали — лист «Размер» выбранного предмета, там «Над полом».
            guard target != nil || pointer else { return nil }
            var out: [StudioCommand] = []
            if let target { out.append(.selectItem(name: target.name, room: nil)) }
            out.append(.open("object-size"))
            return .commands(out, 0.75)
        }
        let relative = w.word(["еще", "выше", "ниже", "повыше", "пониже", "higher", "by"]) || lowering && !floorPhrase && !w.word(["до", "to"])
        guard relative else { return .commands([.elevateItem(name: target?.name, meters: fix(metres(q)))], 0.9) }
        guard let item = knownItem(target, ctx) else { return .ask }
        let sign: Double = lowering || w.word(["ниже", "пониже"]) ? -1 : 1
        return .commands([.elevateItem(name: target?.name, meters: fix((item.elevation ?? 0) + sign * metres(q)))], 0.85)
    }

    // MARK: Комнаты

    /// Название, как его сказали, — в именительном падеже и с заглавной: «детскую» → «Детская», «кабинетом» → «Кабинет»,
    /// «гостевую спальню» → «Гостевая спальня», «мою комнату» → «Моя комната»; английские слова — как есть.
    static func roomTitle(_ words: [String]) -> String? {
        var out: [String] = []
        for word in words {
            let cyrillic = word.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
            var form = word
            if cyrillic {
                if let hit = roomTitles.first(where: { word.hasPrefix($0.0) }) { form = hit.1.lowercased() }
                else if ["зал", "зала", "залу", "залом", "зале"].contains(word) { form = "зал" }
                else if word.count >= 4, word.hasSuffix("ую") { form = String(word.dropLast(2)) + "ая" }
                else if word.count >= 4, word.hasSuffix("юю") { form = String(word.dropLast(2)) + "яя" }
                else if word.count >= 4, word.hasSuffix("ю") { form = String(word.dropLast()) + "я" }
                else if word.count >= 4, word.hasSuffix("у"), let before = word.dropLast().last, !"аеиоуыэюяь".contains(before) {
                    form = String(word.dropLast()) + "а"
                }
            }
            out.append(form)
        }
        let text = out.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, text.count <= 40 else { return nil }
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// Слово — комната (известная основа или комната проекта), а не предмет.
    static func isRoomWord(_ token: String, _ ctx: AssistantContext) -> Bool {
        guard !["здесь", "тут", "сюда", "here"].contains(token) else { return false }
        if roomTitles.contains(where: { token.hasPrefix($0.0) }) || ["зал", "зала", "залу", "залом", "зале"].contains(token) { return true }
        return AssistantRules.room(AssistantWords([token]), ctx, exclude: []) != nil
    }

    /// «Добавь комнату 3 на 4», «добавь детскую 3 на 4 метра», «новая комната», «add a room 3 by 4».
    static func addRoom(_ w: AssistantWords, _ ctx: AssistantContext) -> StudioCommand? {
        let t = w.t
        guard w.has(addVerbs) || w.has(["создай", "построй", "нарисуй", "пристрой", "нов", "create", "build", "draw", "new"]) else { return nil }
        guard mentions(w).isEmpty, openingKind(w) == nil, surface(w) == nil, finishQuery(w) == nil,
              !w.has(["стен", "перегородк", "wall", "partition", "этаж", "level", "задач", "task"]) else { return nil }
        let place: Set<String> = ["в", "во", "на", "из", "для", "к", "in", "into", "to", "for", "from", "of"]
        func free(_ i: Int) -> Bool { i == 0 || !place.contains(t[i - 1]) }
        let noun = t.indices.first { i in roomNouns.contains { t[i].hasPrefix($0) } && free(i) }
        let named = t.indices.first { i in free(i) && isRoomWord(t[i], ctx) && !roomNouns.contains { t[i].hasPrefix($0) } }
        var width: Double? = nil, depth: Double? = nil
        let quantities = AssistantText.quantities(t)
        if let q = quantities.first(where: { $0.second != nil && ($0.unit == nil || ["m", "cm", "mm"].contains($0.unit ?? "")) }), let second = q.second {
            width = size(q.value, q.unit, bare: 30); depth = size(second, q.unit, bare: 30)
        } else if let q = quantities.first(where: { $0.unit == "m2" }), q.value > 0 {
            width = q.value.squareRoot(); depth = width
        }
        // «Добавь кухню» — это кухонный гарнитур; комната — со словом «комната» или с размерами.
        guard noun != nil || named != nil && width != nil else { return nil }
        var title: String? = nil
        if let named {
            var words = [t[named]]
            if named + 1 < t.count, t[named + 1] == "room" { words.append("room") }
            if named > 0, isAdjective(t[named - 1]), !["нов", "друг", "одн", "ещ", "пуст"].contains(where: { t[named - 1].hasPrefix($0) }) {
                words.insert(t[named - 1], at: 0)
            }
            title = roomTitle(words)
        }
        func fix(_ v: Double?) -> Double? { v.map { (min(30, max(1, $0)) * 100).rounded() / 100 } }
        return .addRoom(name: title, width: fix(width), depth: fix(depth))
    }

    /// «Переименуй комнату в детскую», «переименуй гостиную в зал», «назови комнату кабинетом», «rename the room to Office», «call it study».
    static func renameRoom(_ w: AssistantWords, _ ctx: AssistantContext) -> StudioCommand? {
        let t = w.t
        guard let v = t.firstIndex(where: { token in ["переимен", "назов", "назва", "называ", "rename", "call", "name"].contains { token.hasPrefix($0) } }),
              v + 1 < t.count else { return nil }
        guard mentions(w).isEmpty, !w.has(["проект", "project", "файл", "file", "этаж", "level", "стен", "wall"]) else { return nil }
        let after = Array(t[(v + 1)...])
        let skip: Set<String> = ["комнату", "комната", "комнате", "комнаты", "помещение", "эту", "это", "ее", "его", "the", "this", "room", "it",
                                 "текущую", "current"]
        var roomWords: [String] = []
        var nameWords: [String] = []
        if let k = after.lastIndex(where: { ["в", "во", "на", "to", "as", "into"].contains($0) }), k + 1 < after.count {
            roomWords = Array(after[..<k])
            nameWords = Array(after[(k + 1)...])
        } else {
            let rest = Array(after.drop { skip.contains($0) })
            if rest.count >= 2, after.first.map({ !skip.contains($0) }) == true, isRoomWord(rest[0], ctx) {
                roomWords = [rest[0]]
                nameWords = Array(rest.dropFirst())
            } else {
                nameWords = rest
            }
        }
        while let first = nameWords.first, ["как", "the", "a", "an", "называется", "называлась"].contains(first) { nameWords.removeFirst() }
        guard let title = roomTitle(nameWords) else { return nil }
        let meaningful = roomWords.filter { !skip.contains($0) }
        // Комнату назвали, но такой нет — передать как сказали: студия ответит «Не нашёл комнату», а не переименует текущую.
        let room = meaningful.isEmpty ? nil : (AssistantRules.room(AssistantWords(roomWords), ctx, exclude: []) ?? meaningful.joined(separator: " "))
        return .renameRoom(room: room, name: title)
    }

    /// «Удали комнату», «удали эту комнату», «удали гостиную», «delete the bedroom»; «убери всё в гостиной», «убери кухню» — не комнату.
    static func deleteRoom(_ w: AssistantWords, _ ctx: AssistantContext) -> StudioCommand? {
        let t = w.t
        guard w.has(removeVerbs) || w.has(["снеси", "снести"]) else { return nil }
        guard mentions(w).isEmpty, openingKind(w) == nil, surface(w) == nil,
              !w.has(["стен", "перегородк", "wall", "partition", "мебел", "furniture", "предмет", "все", "everything", "all", "отделк"]) else { return nil }
        let place: Set<String> = ["в", "во", "из", "на", "с", "со", "in", "from", "inside", "at", "on"]
        func free(_ i: Int) -> Bool {
            if i > 0, place.contains(t[i - 1]) { return false }
            return !(i > 1 && place.contains(t[i - 2]) && ["этой", "этом", "the", "this"].contains(t[i - 1]))
        }
        let noun = t.indices.first { i in roomNouns.contains { t[i].hasPrefix($0) } && free(i) }
        let named = t.indices.first { i in isRoomWord(t[i], ctx) && !roomNouns.contains { t[i].hasPrefix($0) } }
        if let named, !free(named) { return nil }
        if noun == nil {
            // Без слова «комната» — только прямое «удали гостиную», и не «кухню»/«ванну» (это и предметы).
            guard let named, w.has(["удали", "удалить", "снеси", "снести", "delete"]),
                  !["кухн", "ванн", "kitchen", "bath"].contains(where: { t[named].hasPrefix($0) }) else { return nil }
        }
        return .deleteRoom(room: AssistantRules.room(w, ctx, exclude: []))
    }

    // MARK: Снимок, поиск, листы

    /// Снимок: «рендер 16 на 9», «формат 9 на 16», «вертикальный кадр», «сделай черновик», «бесплатный снимок», «рендер HD».
    static func snapshot(_ w: AssistantWords, _ state: AssistantState) -> [StudioCommand]? {
        let t = w.t
        let frame = w.has(["рендер", "отрендер", "снимок", "снимк", "сними", "кадр", "формат", "фото", "картинк", "соотнош", "пропорц", "черновик",
                           "render", "snapshot", "shot", "frame", "aspect", "ratio", "format", "photo", "picture", "image", "draft"])
        let shotWords = ["снимок", "снимк", "рендер", "кадр", "фото", "картинк", "превью", "render", "shot", "preview", "photo", "picture", "image"]
        let draft = w.has(["черновик", "чернов", "набросок", "эскиз", "draft", "sketch"]) && !w.has(["смет", "estimate"])
            || w.has(["бесплатн", "быстр", "free", "quick"]) && w.has(shotWords)
        let hd = w.word(["hd", "fullhd"]) || w.has(["качеств", "quality", "разрешени", "resolution"]) && w.has(shotWords)
        var pair: (Int, Int)? = nil
        for q in AssistantText.quantities(t) where q.unit == nil {
            if let second = q.second, let a = Int(exactly: q.value), let b = Int(exactly: second) { pair = (a, b); break }
        }
        // «16:9» после разбора — два числа подряд.
        if pair == nil, t.count >= 2 {
            for i in 0..<(t.count - 1) {
                if let a = Int(t[i]), let b = Int(t[i + 1]) { pair = (a, b); break }
            }
        }
        var aspect: String? = nil
        if let (a, b) = pair, frame || t.count <= 3 {
            switch (a, b) {
            case (16, 9): aspect = "16:9"
            case (9, 16): aspect = "9:16"
            case (4, 3): aspect = "4:3"
            default: break
            }
        }
        if aspect == nil, frame {
            if w.has(["вертикальн", "портретн", "сторис", "vertical", "portrait", "stories", "story", "reels"]) { aspect = "9:16" }
            else if w.has(["горизонтальн", "широкоформат", "широк", "landscape", "widescreen", "wide"]) { aspect = "16:9" }
            else if w.has(["стандартн", "классическ", "standard", "classic"]) { aspect = "4:3" }
        }
        if let aspect {
            if draft { return [.aspect(aspect), .open("draft")] }
            if hd { return [.aspect(aspect), .open("hd")] }
            let shoot = w.has(["рендер", "отрендер", "render", "snapshot"])
                || w.has(["сделай", "сними", "make", "take"]) && w.has(["снимок", "снимк", "фото", "кадр", "shot", "photo", "picture"])
            return shoot ? [.aspect(aspect), .render] : [.aspect(aspect)]
        }
        guard state.studioActive || frame else { return nil }
        if draft { return [.open("draft")] }
        if hd { return [.open("hd")] }
        return nil
    }

    /// «Найди диван», «поищи торшер в каталоге», «поиск», «find a floor lamp»; «найди диван в гостиной» — выбрать свой диван на плане.
    static func catalogSearch(_ w: AssistantWords, _ ctx: AssistantContext, _ state: AssistantState) -> StudioCommand? {
        let t = w.t
        let verbs = ["найди", "найти", "поищи", "поиск", "ищи", "искать", "подбер", "подобра", "find", "search"]
        var verbIndex = t.firstIndex { token in verbs.contains { token.hasPrefix($0) } }
        if verbIndex == nil, let i = t.firstIndex(of: "look"), i + 1 < t.count, t[i + 1] == "for" { verbIndex = i }
        guard let v = verbIndex, state.studioActive || w.has(["каталог", "catalog"]), !w.has(addVerbs) else { return nil }
        let all = mentions(w)
        // «Найди диван в гостиной» — свой предмет на плане, а не каталог.
        if let target = all.first, let end = target.nameUsed.max(), end + 2 < t.count, ["в", "во", "на", "in"].contains(t[end + 1]),
           let room = AssistantRules.room(AssistantWords(Array(t[(end + 2)...])), ctx, exclude: []) {
            return .selectItem(name: target.name, room: room)
        }
        let skip: Set<String> = ["в", "во", "на", "мне", "нам", "для", "по", "каталоге", "каталог", "каталога", "каталогу", "студии", "какой", "какую",
                                 "какое", "какие", "нибудь", "что", "то", "еще", "мебель", "мебели", "catalog", "the", "a", "an", "for", "in", "me", "some",
                                 "furniture", "look"]
        let query = t.indices.filter { i in i != v && !skip.contains(t[i]) && !verbs.contains(where: { t[i].hasPrefix($0) }) }.map { t[$0] }
        guard !query.isEmpty else { return .open("sheet-search") }
        // «Найди кухню» — это комната; «подбери товар» — магазин к выбранному, не каталог.
        if query.allSatisfy({ word in isRoomWord(word, ctx) || roomNouns.contains { word.hasPrefix($0) } }) { return nil }
        if query.allSatisfy({ ["товар", "товары", "product", "products"].contains($0) }) { return nil }
        return .searchCatalog(AssistantTitles.itemName(query.prefix(5).joined(separator: " "), en: false))
    }

    /// Листы и экраны студии: камера на уровне глаз, «вписать план», лист закрыть или во весь экран, смета, «Вид и привязки»,
    /// вкладки листа (каталог, комнаты, стены, отделка).
    static func studioRequest(_ w: AssistantWords, _ state: AssistantState) -> String? {
        let t = w.t
        let opening = w.has(showVerbs) || w.has(["вкладк", "tab"])
        // Камера на уровне глаз и «вписать план» — и при закрытой студии (она откроется сама).
        if w.has(["глаз", "eye"]) && !w.has(["закрой", "close"]) && mentions(w).isEmpty || w.phrase("от первого лица") || w.phrase("first person")
            || w.phrase("рост человека") || w.phrase("ростом человека") || w.phrase("человеческого роста")
            || w.has(["камер", "camera"]) && w.has(["опуст", "ниже", "lower", "down"]) {
            return "camera-eye"
        }
        if w.has(["впиш", "вписа", "уместит", "уместь"]) || w.word(["fit"]) || w.phrase("по размеру экрана") || w.phrase("весь план")
            || w.phrase("план целиком") || w.phrase("whole plan") {
            return "fit"
        }
        guard state.studioActive else { return nil }
        if w.has(["лист", "панел", "шторк", "каталог", "вкладк", "sheet", "panel", "catalog", "drawer"]) {
            if w.has(["закрой", "сверни", "спрячь", "убери", "скрой", "close", "collapse", "hide", "dismiss"]) { return "sheet-close" }
            if w.has(["разверн", "expand"]) || w.phrase("на весь экран") || w.phrase("во весь экран") || w.phrase("full screen") { return "sheet-full" }
        }
        // Смета этого проекта — не вкладка приложения; «смета по чертежам», «проверь смету» — функции витрины.
        // «Заложи окно в смету» — просьба посчитать, а не открыть смету: разберёт помощник.
        if w.has(["смет", "estimate", "quote"]), !w.t.contains(where: fillWords.contains),
           !w.has(["документ", "pdf", "чертеж", "провер", "подрядчик", "переплат", "типов", "площад", "примерн",
                   "ключ", "check", "contractor", "drawing"]) {
            return "estimate"
        }
        // «Настройки», «вид и привязки», «открой привязки» — лист «Вид и привязки», а не профиль.
        if w.has(["настройк", "settings", "привяз", "привяж", "snapping"]),
           !w.has(["профил", "аккаунт", "приложени", "голос", "уведомлен", "язык", "profile", "account", "app", "voice", "notification", "language"]) {
            return "settings"
        }
        if w.has(["каталог", "библиотек", "catalog", "library"]) { return "sheet-furniture" }
        if w.has(["мебел", "furniture"]), opening || t.count <= 2 { return "sheet-furniture" }
        if w.has(["отделк", "finishes"]) || w.word(["материалы", "materials"]), opening || t.count <= 2, surface(w) == nil, finishQuery(w) == nil {
            return "sheet-finish"
        }
        if w.word(["комнаты", "комнат", "rooms", "помещения", "помещений"]), opening || w.has(["список", "все", "list", "all"]) || t.count <= 2 {
            return "sheet-rooms"
        }
        if w.word(["стены", "стен", "walls"]), AssistantText.quantities(t).isEmpty, !w.has(addVerbs), !w.has(removeVerbs),
           w.has(["вкладк", "инструмент", "редакт", "режим", "открой", "tab", "tool", "edit", "open"]) {
            return "sheet-walls"
        }
        return nil
    }
}

/// Цвет по названию: «серый», «тёмно‑синий», «серо‑голубой», «графит», «цвета дуба», "navy", «#8A8A8A» → «#RRGGBB».
enum AssistantColors {
    /// Основа слова → цвет. Порядок важен: «серебр» раньше «сер».
    static let palette: [(stems: [String], hex: String)] = [
        (["серебр", "silver"], "#BFC3C7"), (["графит", "антрацит", "graphite", "anthracite", "charcoal"], "#3A3D40"),
        (["бел", "white"], "#F4F4F1"), (["черн", "black"], "#1E1E1E"), (["сер", "grey", "gray"], "#8C8C8C"),
        (["беж", "beige", "taupe"], "#D8C3A5"), (["крем", "молочн", "айвори", "слонов", "cream", "ivory"], "#F1E6D2"),
        (["песочн", "sand", "sandy"], "#D9C49A"), (["корич", "шоколад", "brown", "chocolate"], "#6B4A2F"),
        (["дуб", "oak"], "#B48A5A"), (["орех", "walnut"], "#5E4030"), (["венге", "wenge"], "#3E2B22"), (["ясен", "ash"], "#CDB89A"),
        (["бук", "beech"], "#D2A878"), (["сосн", "pine"], "#DDB77A"), (["дерев", "wood", "wooden"], "#A67B5B"),
        (["бордо", "бордов", "марсал", "burgundy", "maroon"], "#6D1A2B"), (["вишн", "cherry"], "#7B1E2B"),
        (["терракот", "terracotta"], "#C0643F"), (["красн", "алый", "алая", "red", "scarlet"], "#B3261E"), (["оранж", "рыж", "orange"], "#E07B39"),
        (["персик", "peach"], "#F2B38F"), (["корал", "coral"], "#F27C6B"), (["горчич", "mustard"], "#C9A227"), (["золот", "gold", "golden"], "#C9A646"),
        (["желт", "yellow"], "#E9C84A"), (["оливк", "оливков", "olive"], "#708238"), (["изумруд", "emerald"], "#1F7A5A"), (["мят", "mint"], "#A8D5BA"),
        (["шалфе", "sage"], "#9CAF88"), (["хаки", "khaki"], "#8A8455"), (["салатов", "lime"], "#9BC53D"), (["бирюз", "turquoise", "teal"], "#2A9D8F"),
        (["зелен", "green"], "#4F7A4A"), (["голуб", "небесн", "azure"], "#8EC3E6"), (["индиго", "indigo"], "#3B3F8F"), (["navy"], "#1F2E4D"),
        (["син", "blue"], "#2F4F8F"), (["сирен", "лилов", "lilac"], "#B79FCB"), (["лаванд", "lavender"], "#B9A7D6"),
        (["фиолет", "purple", "violet"], "#6B4C9A"), (["пудров", "powder"], "#E8C5C1"), (["малин", "crimson", "raspberry"], "#B0244A"),
        (["фукси", "fuchsia", "magenta"], "#C2185B"), (["розов", "pink"], "#E7A3B4"), (["медн", "copper"], "#B0703C"), (["латун", "brass"], "#B5A06A"),
        (["бронз", "bronze"], "#8C6A3F"), (["хром", "chrome"], "#D5D8DC"),
    ]
    /// Слова, которые начинаются как цвет, но цветом не являются.
    static let notColors = ["сервант", "серви", "серд", "сери", "серь", "серж", "серф", "белье", "белк", "белорус", "синтет", "синхр", "синяк", "чернов",
                            "чернил", "букв", "буке", "дубл", "кремн", "хромо", "мятеж"]
    static let shadeWords: Set<String> = ["темный", "темная", "темное", "темные", "темного", "темным", "темной", "светлый", "светлая", "светлое",
                                          "светлые", "светлого", "светлым", "светлой", "dark", "deep", "light", "pale", "цвет", "цвета", "цветом",
                                          "оттенок", "оттенка", "в", "во", "color", "colour", "to", "a"]

    /// Фраза — только цвет («серый», «тёмно‑синий», «в светлый беж»), без предмета и других слов.
    static func isColorOnly(_ text: String) -> Bool {
        let words = text.lowercased().replacingOccurrences(of: "ё", with: "е").split(separator: " ").map(String.init)
        guard !words.isEmpty, words.contains(where: { hex(for: $0) != nil }) else { return false }
        return words.allSatisfy { hex(for: $0) != nil || shadeWords.contains($0) }
    }

    static func hex(for name: String) -> String? {
        let raw = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let direct = parseHex(raw) { return direct }
        var text = raw.lowercased().replacingOccurrences(of: "ё", with: "е")
        for dash in ["‑", "–", "—", "-", "_", "/", ","] { text = text.replacingOccurrences(of: dash, with: " ") }
        var found: [(Int, Int, Int)] = []
        var shade = 0.0 // < 0 — темнее, > 0 — светлее
        for var token in text.split(separator: " ").map(String.init) {
            for (prefix, value) in [("темно", -1.0), ("светло", 1.0), ("бледно", 1.0)] where token.hasPrefix(prefix) {
                shade = value
                token = String(token.dropFirst(prefix.count))
            }
            if ["темный", "темная", "темное", "темные", "темного", "темным", "dark", "deep"].contains(token) { shade = -1; continue }
            if ["светлый", "светлая", "светлое", "светлые", "светлого", "светлым", "light", "pale"].contains(token) { shade = 1; continue }
            guard token.count >= 3, !notColors.contains(where: { token.hasPrefix($0) }) else { continue }
            let latin = token.unicodeScalars.first.map { $0.isASCII } ?? false
            guard let entry = palette.first(where: { entry in
                entry.stems.contains { stem in
                    let stemLatin = stem.unicodeScalars.first.map { $0.isASCII } ?? false
                    guard stemLatin == latin else { return false }
                    return latin ? (token == stem || token == stem + "ish" || token == stem + "s") : token.hasPrefix(stem)
                }
            }), let rgb = rgb(entry.hex) else { continue }
            found.append(rgb)
        }
        guard var color = found.first else { return nil }
        // «Серо‑голубой» — между двумя цветами.
        if found.count > 1 { let b = found[1]; color = ((color.0 + b.0) / 2, (color.1 + b.1) / 2, (color.2 + b.2) / 2) }
        if shade < 0 { color = (Int(Double(color.0) * 0.6), Int(Double(color.1) * 0.6), Int(Double(color.2) * 0.6)) }
        if shade > 0 { color = (color.0 + Int(Double(255 - color.0) * 0.45), color.1 + Int(Double(255 - color.1) * 0.45), color.2 + Int(Double(255 - color.2) * 0.45)) }
        return String(format: "#%02X%02X%02X", color.0, color.1, color.2)
    }

    /// «#8a8a8a», «8A8A8A», «#abc» → «#8A8A8A».
    static func parseHex(_ text: String) -> String? {
        var s = text.uppercased()
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.allSatisfy({ $0.isHexDigit }) else { return nil }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6, text.hasPrefix("#") || s.contains(where: { $0.isNumber }) else { return nil }
        return "#" + s
    }

    static func rgb(_ hex: String) -> (Int, Int, Int)? {
        guard let normalized = parseHex(hex), let value = Int(normalized.dropFirst(), radix: 16) else { return nil }
        return ((value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF)
    }
}

/// Комната или объект по тому, как их назвали вслух: в любом падеже, не целиком, с числом словом.
enum AssistantNames {
    /// Что это такое, а не как называется: «открой квартиру на Лесной» — и про объект «Лесная, 5».
    private static let kinds: Set<String> = ["комнат", "объект", "проект", "квартир", "дом", "дач", "коттедж", "помещен", "помещени", "ремонт",
                                             "room", "object", "project", "site", "apartment", "flat", "house", "home", "casa", "piso", "de", "la", "el", "en", "del"]
    /// Указывают на открытый объект или комнату и сами по себе названием не бывают: «смета объекта» — не объекта «Новый объект».
    private static let pointers: Set<String> = ["комнат", "объект", "проект", "ремонт", "room", "object", "project", "site", "de", "la", "el", "en", "del"]
    private static let ordinals: [String: Int] = ["перв": 1, "втор": 2, "трет": 3, "треть": 3, "четверт": 4, "пят": 5, "шест": 6, "седьм": 7, "восьм": 8, "девят": 9,
                                                  "десят": 10, "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5]

    /// Слова названия: основы без служебных («на», «мой»), числа — цифрами: «вторая спальня» и «Спальня 2» — одно.
    static func keys(_ text: String) -> [String] {
        let words = AssistantVocabulary.words(text), own = words.filter { !AppGuide.isService($0) }
        return (own.isEmpty ? words : own).map(key)
    }

    static func key(_ word: String) -> String {
        if let number = AssistantText.isDigits(word) ? Double(word) : AssistantText.small[word], number.rounded() == number, number < 1e6 { return String(Int(number)) }
        let stem = AssistantText.stem(word)
        return ordinals[stem].map(String.init) ?? (stem == "санузл" ? "санузел" : stem)
    }

    /// Названия, сказанные целиком.
    static func exact(_ text: String, in names: [String]) -> [Int] {
        let wanted = keys(text)
        return wanted.isEmpty ? [] : names.indices.filter { keys(names[$0]) == wanted }
    }

    /// Самые похожие названия; несколько — подходят одинаково. Все слова просьбы должны быть в названии: «открой квартиру на Ленина» —
    /// не «Квартира на Лесной».
    static func best(_ text: String, in names: [String]) -> [Int] { best(keys(text), in: names).found }

    /// Почти то: совпало не меньше двух третей слов — и больше, чем у других. «Позвонить насчёт плитки» — «Позвонить плиточнику насчёт плитки».
    static func close(_ text: String, in names: [String]) -> [Int] {
        let wanted = keys(text)
        guard wanted.count > 1 else { return [] }
        let hits = names.map { name in let own = keys(name); return wanted.filter { word in own.contains { $0 == word || alike($0, word) } }.count }
        guard let top = hits.max(), top * 3 >= wanted.count * 2 else { return [] }
        return names.indices.filter { hits[$0] == top }
    }

    private static func best(_ wanted: [String], in names: [String]) -> (score: Int, found: [Int]) {
        var top = 0, found: [Int] = []
        for (index, name) in names.enumerated() {
            guard let score = score(wanted, keys(name)), score >= top else { continue }
            if score > top { found = [] }
            top = score
            found.append(index)
        }
        return (top, found)
    }

    private static func score(_ wanted: [String], _ name: [String]) -> Int? {
        var left = name, sum = 0, real = false
        for word in wanted {
            if let i = left.firstIndex(of: word) {
                sum += 30
                left.remove(at: i)
            } else if let i = left.firstIndex(where: { alike($0, word) }) {
                sum += 20
                left.remove(at: i)
            } else if kinds.contains(word) { continue } else { return nil }
            // Одного числа мало: «открой 2» — не «Спальня 2», а «открой комнату 2» — «Комната 2».
            if !pointers.contains(word), Int(word) == nil || wanted.count > 1 { real = true }
        }
        return real ? sum + (left.isEmpty ? 5 : 0) : nil
    }

    /// «Ленинская» и «Ленина»; у иероглифов пробелов нет — одно внутри другого.
    private static func alike(_ a: String, _ b: String) -> Bool {
        if a.unicodeScalars.contains(where: { (0x3400...0x9FFF).contains($0.value) }) { return a.contains(b) || b.contains(a) }
        return min(a.count, b.count) >= 5 && (a.hasPrefix(b) || b.hasPrefix(a))
    }

    /// Своя комната или другой объект по словам фразы. Поровну — комната: ради неё объект не меняют; несколько объектов — их общее слово.
    static func pick(_ words: [String], _ ctx: AssistantContext) -> (name: String, room: Bool)? {
        let wanted = words.map(key)
        guard !wanted.isEmpty else { return nil }
        let rooms = best(wanted, in: ctx.roomNames), objects = ctx.projectNames.filter { !ctx.roomNames.contains($0) }, other = best(wanted, in: objects)
        if rooms.score > 0, rooms.score >= other.score {
            let names = rooms.found.map { ctx.roomNames[$0] }
            return (names.first { $0 == ctx.currentRoom } ?? names[0], true)
        }
        let names = other.found.map { objects[$0] }
        guard let first = names.first else { return nil }
        if Set(names).count == 1 { return (first, false) }
        let common = first.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).filter { word in keys(String(word)).contains { key in wanted.contains { $0 == key || alike($0, key) } } }
        return (common.isEmpty ? first : common.joined(separator: " "), false)
    }
}

/// Словари разбора — для каталога инструментов помощника и разбора ответа сервера (AssistantBrain).
enum AssistantVocabulary {
    static let furnitureKinds = ["sofa", "bed", "table", "chair", "storage", "kitchen", "appliance", "toilet", "sink", "shower", "bathtub", "washer",
                                 "mirror", "decor", "plant", "light", "desk", "tv"]

    /// Вид мебели по слову: "sofa" или «диван», «диваны», "couch" → "sofa".
    static func furnitureKind(_ text: String) -> String? {
        let raw = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if furnitureKinds.contains(raw) { return raw }
        let words = AssistantWords(AssistantText.tokens(AssistantText.normalize(raw)))
        if let hit = AssistantRules.mentions(words).first { return hit.kind }
        if words.has(["кухн", "гарнитур", "kitchen"]) { return "kitchen" }
        return nil
    }

    static var calculatorKinds: [String] { AssistantRules.calcKinds.map { $0.0 } }

    /// Калькулятор по raw‑значению ("tiles") или словами («плитка», «стяжка пола»).
    static func calculatorKind(_ text: String) -> String? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if AssistantRules.calcFields[raw] != nil { return raw }
        return AssistantRules.calcKind(AssistantWords(AssistantText.tokens(AssistantText.normalize(raw))))
    }

    /// Поля калькулятора и их единицы (как в CalculationKind.fields): area — м², length — м, thickness — мм…
    static func calculatorFields(_ kind: String) -> [(key: String, unit: String)] { AssistantRules.calcFields[kind] ?? [] }

    /// Стороны помещения (метры) → поля калькулятора: для ответа сервера и для названной комнаты, где стороны и высоту знает план.
    static func calculatorValues(_ kind: String, length: Double, width: Double, height: Double? = nil) -> [String: Double] { AssistantRules.fromSides(kind, length, width, height) }

    /// Сумма или число словами: «20 тысяч», «1,5 млн», «двадцать пять».
    static func amount(_ text: String) -> Double? {
        AssistantText.quantities(AssistantText.tokens(AssistantText.normalize(text))).first?.value
    }

    static func stem(_ word: String) -> String { AssistantText.stem(word) }

    /// «20 000 ₽» — сумма для подписи шага.
    static func money(_ value: Double) -> String { AssistantText.money(value, en: false) }

    /// Схема сетей откроется на том, о чём спросили (`context.said`): «проводка на кухне» — проводка и кухня, «где нельзя сверлить» —
    /// полосы вдоль трасс. О комнате и слое ничего — все сети сразу.
    static func prepareEngineering(_ context: AssistantContext) {
        AssistantEngineering.pending = AssistantRules.engineering(AssistantWords(words(context.said)), context) ?? AssistantEngineering.Request(layer: nil, room: nil)
    }

    /// Название комнаты в именительном падеже: «гостин», «гостиную» → «Гостиная».
    static func roomTitle(_ text: String) -> String? { AssistantRules.roomTitle(words(text)) }

    /// Слова фразы, как их видит разбор: нижний регистр, «ё» → «е», числа словами → цифры.
    static func words(_ text: String) -> [String] { AssistantText.tokens(AssistantText.normalize(text)).filter { $0 != "," } }

    /// Статья бюджета для траты: «плитка» → «Отделка»; не узнали — как сказали.
    static func spendItem(_ text: String) -> String? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if AssistantRules.spendItems.contains(where: { $0.0 == raw }) { return raw }
        return AssistantRules.spendItem(AssistantWords(words(raw))) ?? raw
    }

    /// ContactRole.rawValue по raw‑значению или слову («прораб», «управляющая компания»).
    static func contactRole(_ text: String) -> String? {
        let raw = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if AssistantRules.contactRoles.contains(where: { $0.0 == raw }) { return raw }
        let words = AssistantWords(AssistantText.tokens(AssistantText.normalize(raw)))
        if words.word(["ук"]) { return "management" }
        return AssistantRules.contactRoles.first { _, stems in words.has(stems) }?.0
    }

    /// Trade.rawValue по raw‑значению или слову («электрик», «плиточник», «мастер по окнам»).
    static func contactTrade(_ text: String) -> String? {
        let raw = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if raw == "general" || AssistantRules.contactTrades.contains(where: { $0.0 == raw }) { return raw }
        let words = AssistantWords(AssistantText.tokens(AssistantText.normalize(raw)))
        return AssistantRules.contactTrades.first { _, stems, exact in words.has(stems) || words.word(exact) }?.0
    }

    // MARK: Студия: листы, вид и привязки, единицы, формат кадра

    /// Что студия умеет открыть голосом (`StudioCommand.open`); «catalog-search:<запрос>» — поиск в каталоге.
    static let studioRequests = ["render", "settings", "sheet-rooms", "sheet-walls", "sheet-furniture", "sheet-finish", "sheet-search", "sheet-full",
                                 "sheet-close", "estimate", "share", "drawings", "drawing-set", "dxf", "estimate-pdf", "share-plan", "fit", "mode-2d", "mode-3d", "mode-outside", "ai-design", "draft", "hd",
                                 "360", "cine", "walk", "window", "networks", "measure", "camera-eye", "camera-top", "object-size", "object-look", "undo", "redo"]
    /// Переключатели листа «Вид и привязки» (StudioPrefs).
    static let viewPrefs = ["snapWalls", "snapObjects", "snapGrid", "lockWalls", "hideFurniture", "dimsInside", "dimsOutside", "lightBackground"]
    static let aspects = ["4:3", "16:9", "9:16"]

    /// Запрос студии по raw‑значению или словами: "estimate", «смета», «настройки», «каталог», «черновик», «на уровне глаз».
    static func studioRequest(_ text: String) -> String? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = raw.lowercased()
        if lower.hasPrefix("catalog-search:") { return "catalog-search:" + raw.dropFirst("catalog-search:".count).trimmingCharacters(in: .whitespaces) }
        if studioRequests.contains(lower) { return lower }
        let aliases: [String: String] = ["2d": "mode-2d", "3d": "mode-3d", "plan": "mode-2d", "outside": "mode-outside", "eye": "camera-eye",
                                         "top": "camera-top", "search": "sheet-search", "catalog": "sheet-furniture", "furniture": "sheet-furniture",
                                         "rooms": "sheet-rooms", "walls": "sheet-walls", "finish": "sheet-finish", "finishes": "sheet-finish",
                                         "close": "sheet-close", "full": "sheet-full", "panorama": "360", "live360": "360", "aidesign": "ai-design",
                                         "design": "ai-design", "snapshot": "draft", "pdf": "drawing-set", "drawingset": "drawing-set", "autocad": "dxf", "cad": "dxf", "size": "object-size",
                                         "look": "object-look", "material": "object-look", "prefs": "settings", "view": "settings", "cinetour": "cine"]
        let key = lower.replacingOccurrences(of: "_", with: "").replacingOccurrences(of: " ", with: "")
        if let hit = aliases[key] ?? aliases[lower] { return hit }
        let w = AssistantWords(words(raw))
        if w.has(["смет"]) { return "estimate" }
        if w.has(["настройк", "привяз"]) { return "settings" }
        if w.has(["черновик", "бесплатн"]) { return "draft" }
        if w.word(["hd"]) || w.has(["качеств"]) { return "hd" }
        if w.word(["360"]) || w.has(["панорам"]) { return "360" }
        if w.has(["глаз"]) { return "camera-eye" }
        if w.has(["сверху"]) { return "camera-top" }
        if w.has(["кинопрогул", "кино"]) { return "cine" }
        if w.has(["поделит", "поделис", "отправ", "чертеж", "dxf", "автокад", "картинк"]) { return AssistantRules.sharing(w) }
        if w.has(["электрик", "проводк", "розетк", "труб", "wiring", "pipes"]) { return "networks" }
        if w.has(["рулетк", "измер", "tape"]) { return "measure" }
        if w.has(["впиш", "вписа"]) { return "fit" }
        if w.has(["дизайн"]) { return "ai-design" }
        if w.has(["рендер", "снимок"]) { return "render" }
        if w.has(["поиск", "найд"]) { return "sheet-search" }
        if w.has(["каталог", "мебел", "библиотек"]) { return "sheet-furniture" }
        if w.has(["отделк", "материал"]) { return w.has(["предмет"]) ? "object-look" : "sheet-finish" }
        if w.has(["комнат", "помещени"]) { return "sheet-rooms" }
        if w.has(["стен"]) { return "sheet-walls" }
        if w.has(["размер"]) { return "object-size" }
        if w.has(["закр", "сверн"]) { return "sheet-close" }
        if w.has(["разверн"]) { return "sheet-full" }
        if w.has(["снаруж"]) { return "mode-outside" }
        if w.has(["отмен"]) { return "undo" }
        if w.has(["верни", "повтор"]) { return "redo" }
        return nil
    }

    /// Переключатель «Вида и привязок» по raw‑значению или словами: "snap_walls", «привязка к стенам», «скрыть мебель».
    static func viewPref(_ text: String) -> String? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = raw.lowercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "").replacingOccurrences(of: " ", with: "")
        if let exact = viewPrefs.first(where: { $0.lowercased() == key }) { return exact }
        let aliases: [String: String] = ["walls": "snapWalls", "wallsnap": "snapWalls", "objects": "snapObjects", "objectsnap": "snapObjects",
                                         "furnituresnap": "snapObjects", "grid": "snapGrid", "gridsnap": "snapGrid", "lock": "lockWalls", "lockwall": "lockWalls",
                                         "furniture": "hideFurniture", "hide": "hideFurniture", "dims": "dimsInside", "dimensions": "dimsInside",
                                         "inside": "dimsInside", "outside": "dimsOutside", "innerdims": "dimsInside", "outerdims": "dimsOutside",
                                         "background": "lightBackground", "lightbackdrop": "lightBackground"]
        if let hit = aliases[key] { return hit }
        let w = AssistantWords(words(raw))
        if w.word(["фон", "фона", "background"]) { return "lightBackground" }
        if w.has(["сетк"]) { return "snapGrid" }
        if w.has(["закреп", "зафикс", "блок"]) { return "lockWalls" }
        if w.has(["мебел"]) && !w.has(["привяз"]) { return "hideFurniture" }
        if w.has(["размер"]) { return w.has(["снаруж", "наружн", "внешн", "габарит"]) ? "dimsOutside" : "dimsInside" }
        if w.has(["предмет", "мебел", "объект"]) { return "snapObjects" }
        if w.has(["стен", "привяз"]) { return "snapWalls" }
        return nil
    }

    /// Единицы по raw‑значению или словами: "m", «метры», "centimeters" → "cm".
    static func studioUnits(_ text: String) -> String? {
        let w = AssistantWords(words(text))
        if w.word(["мм", "mm"]) || w.has(["миллиметр", "millimet"]) { return "mm" }
        if w.word(["см", "cm"]) || w.has(["сантиметр", "centimet"]) { return "cm" }
        if w.word(["м", "m"]) || w.has(["метр", "meter", "metre"]) { return "m" }
        return nil
    }

    /// Формат кадра: "16:9", «16 на 9», "16x9", «вертикальный» → "9:16".
    static func aspect(_ text: String) -> String? {
        let raw = text.lowercased().replacingOccurrences(of: " ", with: "")
        for a in aspects {
            let parts = a.split(separator: ":")
            if raw == a || raw == "\(parts[0])x\(parts[1])" || raw == "\(parts[0])х\(parts[1])" || raw == "\(parts[0])на\(parts[1])"
                || raw == "\(parts[0])/\(parts[1])" || raw == "\(parts[0])by\(parts[1])" { return a }
        }
        let w = AssistantWords(words(text))
        if w.has(["вертикальн", "портрет", "сторис", "vertical", "portrait", "stories"]) { return "9:16" }
        if w.has(["горизонтальн", "широк", "landscape", "wide"]) { return "16:9" }
        if w.has(["стандарт", "классич", "standard", "classic"]) { return "4:3" }
        let numbers = AssistantText.quantities(w.t)
        if let q = numbers.first, let second = q.second {
            guard let a = Int(exactly: q.value.rounded(.towardZero)), let b = Int(exactly: second.rounded(.towardZero)) else { return nil }
            return aspects.first { $0 == "\(a):\(b)" }
        }
        if numbers.count >= 2, let a = Int(exactly: numbers[0].value.rounded(.towardZero)), let b = Int(exactly: numbers[1].value.rounded(.towardZero)) {
            return aspects.first { $0 == "\(a):\(b)" }
        }
        return nil
    }

    /// Строка для ответа «что тут»: как сейчас настроены вид и привязки студии.
    static func studioViewLine(snapWalls: Bool, snapObjects: Bool, snapGrid: Bool, lockWalls: Bool, hideFurniture: Bool, dimsInside: Bool,
                               dimsOutside: Bool, units: String, en: Bool = false) -> String {
        func onOff(_ v: Bool) -> String { v ? (en ? "on" : "вкл") : (en ? "off" : "выкл") }
        let unitNames: [String: (String, String)] = ["m": ("метры", "metres"), "cm": ("сантиметры", "centimetres"), "mm": ("миллиметры", "millimetres")]
        let unit = unitNames[units].map { en ? $0.1 : $0.0 } ?? units
        if en {
            var parts = ["snap to walls \(onOff(snapWalls)), to objects \(onOff(snapObjects)), to grid \(onOff(snapGrid))"]
            parts.append(lockWalls ? "walls locked" : "walls movable")
            if hideFurniture { parts.append("furniture hidden") }
            parts.append("dimensions inside \(onOff(dimsInside)), outside \(onOff(dimsOutside))")
            parts.append("units: \(unit)")
            return "View & snapping: " + parts.joined(separator: "; ") + "."
        }
        var parts = ["привязка к стенам \(onOff(snapWalls)), к предметам \(onOff(snapObjects)), к сетке \(onOff(snapGrid))"]
        parts.append(lockWalls ? "стены закреплены" : "стены можно двигать")
        if hideFurniture { parts.append("мебель скрыта") }
        parts.append("размеры внутри \(onOff(dimsInside)), снаружи \(onOff(dimsOutside))")
        parts.append("единицы: \(unit)")
        return "Вид: " + parts.joined(separator: "; ") + "."
    }
}

// MARK: - Подписи шагов

enum AssistantTitles {
    static let fieldNames: [String: (String, String)] = [
        "area": ("площадь", "area"), "length": ("длина", "length"), "width": ("ширина", "width"), "height": ("высота", "height"), "thickness": ("толщина", "thickness"), "count": ("количество", "quantity"),
        "layers": ("слоёв", "layers"), "diameter": ("диаметр", "diameter"), "perimeter": ("периметр", "perimeter"), "angle": ("уклон", "slope"), "volume": ("объём", "volume"),
    ]
    /// «Периметр 18 м», «толщина 50 мм», «объём 4,8 м³».
    private static func fieldText(_ key: String, _ value: Double, unit: String, en: Bool, imperial: Bool) -> String {
        let name = fieldNames[key].map { en ? $0.1 : $0.0 } ?? key, number = AssistantText.number((value * 100).rounded() / 100, en: en)
        switch unit {
        case "m": return "\(name) \(length(value, en: en, imperial: imperial))"
        case "mm": return "\(name) \(number) \(en ? "mm" : "мм")"
        case "m3": return "\(name) \(number) \(en ? "m³" : "м³")"
        case "deg": return "\(name) \(number)°"
        default: return "\(name) \(number)"
        }
    }
    /// Каких размеров не хватает: «впишите периметр и высоту». Число назвали, а калькулятору оно чужое — молча показать пример нельзя.
    static func missing(_ kind: String, en: Bool) -> String {
        let first = AssistantVocabulary.calculatorFields(kind).prefix(2).map(\.key)
        let accusative = ["площадь": "площадь", "длина": "длину", "ширина": "ширину", "высота": "высоту", "толщина": "толщину"]
        let names = first.map { key in fieldNames[key].map { en ? $0.1 : accusative[$0.0] ?? $0.0 } ?? key }
        return en ? " — enter the " + names.joined(separator: " and ") : " — впишите " + names.joined(separator: " и ")
    }

    static let calcNames: [String: (String, String)] = [
        "slab": ("Фундаментная плита", "Slab foundation"), "strip": ("Ленточный фундамент", "Strip foundation"), "piles": ("Бетонные сваи", "Concrete piles"),
        "masonry": ("Кладка блоков", "Block masonry"), "screed": ("Стяжка пола", "Floor screed"), "plaster": ("Штукатурка", "Plaster"), "paint": ("Покраска", "Painting"),
        "tiles": ("Плитка", "Tiles"), "rebar": ("Арматура", "Rebar"), "roof": ("Двускатная кровля", "Gable roof"), "concreteMix": ("Бетон своими руками", "Concrete mix"),
        "drywall": ("Гипсокартон", "Drywall"), "insulation": ("Утеплитель", "Insulation"), "fence": ("Забор из профнастила", "Fence"),
        "laminate": ("Ламинат", "Laminate"), "wallpaper": ("Обои", "Wallpaper"), "skirting": ("Плинтус", "Skirting"),
        "waterproofing": ("Гидроизоляция", "Waterproofing"), "primer": ("Грунтовка", "Primer"), "selfLeveling": ("Наливной пол", "Self-levelling floor"),
    ]
    static let kindNames: [String: (String, String)] = [
        "sofa": ("диван", "a sofa"), "bed": ("кровать", "a bed"), "table": ("стол", "a table"), "chair": ("стул", "a chair"), "storage": ("шкаф", "storage"),
        "kitchen": ("кухню", "a kitchen"), "appliance": ("технику", "an appliance"), "toilet": ("унитаз", "a toilet"), "sink": ("раковину", "a sink"),
        "shower": ("душ", "a shower"), "bathtub": ("ванну", "a bathtub"), "washer": ("стиральную машину", "a washer"), "mirror": ("зеркало", "a mirror"),
        "decor": ("декор", "decor"), "plant": ("растение", "a plant"), "light": ("светильник", "a light"), "desk": ("рабочий стол", "a desk"), "tv": ("телевизор", "a TV"),
    ]
    /// Кому звоним: дательный падеж (или «в …») и по‑английски.
    static let roleNames: [String: (String, String)] = [
        "foreman": ("прорабу", "the foreman"), "designer": ("дизайнеру", "the designer"), "management": ("в управляющую компанию", "the building management"),
        "supplier": ("поставщику", "the supplier"), "store": ("в магазин", "the store"), "brigade": ("бригаде", "the crew"), "master": ("мастеру", "a tradesman"),
    ]
    static let tradeNames: [String: (String, String)] = [
        "electrician": ("электрику", "the electrician"), "plumber": ("сантехнику", "the plumber"), "tiler": ("плиточнику", "the tiler"),
        "painter": ("маляру", "the painter"), "plasterer": ("штукатуру", "the plasterer"), "drywall": ("мастеру по гипсокартону", "the drywall installer"),
        "floorer": ("мастеру по полам", "the floor installer"), "carpenter": ("плотнику", "the carpenter"), "roofer": ("кровельщику", "the roofer"),
        "mason": ("каменщику", "the mason"), "concrete": ("бетонщику", "the concrete crew"), "windows": ("мастеру по окнам", "the window installer"),
        "doors": ("мастеру по дверям", "the door installer"), "heating": ("мастеру по отоплению", "the heating engineer"),
        "furniture": ("сборщику мебели", "the furniture assembler"), "cleaning": ("в клининг", "the cleaners"), "facade": ("фасадчику", "the facade crew"),
        "demolition": ("мастеру по демонтажу", "the demolition crew"), "general": ("мастеру", "a tradesman"),
    ]
    /// Комната в предложном и винительном падежах и по‑английски.
    static let roomForms: [String: (String, String, String)] = [
        "гостин": ("гостиной", "гостиную", "the living room"), "спальн": ("спальне", "спальню", "the bedroom"), "кухн": ("кухне", "кухню", "the kitchen"),
        "ванн": ("ванной", "ванную", "the bathroom"), "детск": ("детской", "детскую", "the kids' room"), "коридор": ("коридоре", "коридор", "the hallway"),
        "прихож": ("прихожей", "прихожую", "the hallway"), "кабинет": ("кабинете", "кабинет", "the study"), "балкон": ("балконе", "балкон", "the balcony"),
        "туалет": ("туалете", "туалет", "the toilet"), "санузел": ("санузле", "санузел", "the bathroom"), "зал": ("зале", "зал", "the hall"),
        "столов": ("столовой", "столовую", "the dining room"), "лоджи": ("лоджии", "лоджию", "the loggia"), "гардеробн": ("гардеробной", "гардеробную", "the walk-in closet"),
        "living": ("гостиной", "гостиную", "the living room"), "bedroom": ("спальне", "спальню", "the bedroom"), "kitchen": ("кухне", "кухню", "the kitchen"),
        "bathroom": ("ванной", "ванную", "the bathroom"), "hall": ("коридоре", "коридор", "the hallway"), "kids": ("детской", "детскую", "the kids' room"),
        "office": ("кабинете", "кабинет", "the office"), "dining": ("столовой", "столовую", "the dining room"),
        "холл": ("холле", "холл", "the hall"), "мансард": ("мансарде", "мансарду", "the attic"), "террас": ("террасе", "террасу", "the terrace"),
        "веранд": ("веранде", "веранду", "the veranda"), "прачечн": ("прачечной", "прачечную", "the laundry room"),
    ]
    /// Статьи бюджета по‑английски — как в каталоге строк.
    static let articleNames: [String: String] = [
        "Отделка": "Finishes", "Кровля": "Roof", "Фундамент": "Foundation", "Инженерия": "Plumbing, electrical, and HVAC", "Фасад": "Facade",
        "Коробка": "Shell", "Доставка и техника": "Delivery and equipment",
    ]
    /// Темы инструкций по‑английски.
    static let helpNames: [String: String] = [
        "скан": "scanning", "рулетка": "the tape", "студия": "the 3D studio", "смета": "estimates", "дизайн": "design",
        "калькулятор": "calculators", "бюджет": "the budget", "голос": "the voice assistant", "дом": "houses",
    ]

    /// Вкладки страницы комнаты — как продолжение «Открываю «Кухня»: …».
    static let partNames: [AssistantRoomPart: (String, String)] = [
        .dims: ("размеры", "dimensions"), .design: ("дизайн", "design"), .estimate: ("смета", "estimate"), .works: ("работы", "works"), .photos: ("фото", "photos"),
    ]

    static func inRoom(_ room: String?, en: Bool) -> String {
        guard let room, !room.isEmpty else { return "" }
        if let forms = roomForms[room] { return en ? " in \(forms.2)" : " в \(forms.0)" }
        return en ? " in “\(room)”" : " в комнате «\(room)»"
    }

    static func modeName(_ m: AssistantStudioMode, en: Bool) -> String {
        switch m {
        case .plan: return en ? "plan" : "план"
        case .inside: return "3D"
        case .outside: return en ? "outside view" : "вид снаружи"
        }
    }

    /// Длина для подписи: «2,7 м», «2.7 m» или, если выбраны футы, «8′ 10 ½″» (как Units.length, до ½ дюйма).
    static func length(_ v: Double, en: Bool, imperial: Bool) -> String {
        // Нелепо большое число («стена 99999999999999999999 метров») — в метрах: в футах Int() бы упал.
        guard imperial, v.isFinite, v >= 0, v < 1e6 else { return meters(v, en: en) }
        let half = (v / 0.0254 * 2).rounded() / 2
        let feet = Int(half / 12)
        let inches = half - Double(feet) * 12
        let inchText = inches.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(inches))" : "\(Int(inches)) ½"
        return feet > 0 ? "\(feet)′ \(inchText)″" : "\(inchText)″"
    }

    /// Площадь для подписи: «6 м²», «6 m²» или «65 sq ft».
    static func areaText(_ v: Double, en: Bool, imperial: Bool) -> String {
        guard imperial else { return "\(AssistantText.number(v, en: en)) \(en ? "m²" : "м²")" }
        return "\(AssistantText.number((v * 10.7639).rounded(), en: en)) sq ft"
    }

    static func title(_ c: AssistantCommand, en: Bool, imperial: Bool = false) -> String {
        switch c {
        case .openTab(let tab):
            let name = AppGuide.name(tab)
            return en ? "Opening \(name.en)" : "Открываю «\(name.ru)»"
        case .openFeature(let id): return AppGuide.title(id, english: en)
        case .openRoom(let name, let part):
            let base: String
            if let forms = roomForms[name] { base = en ? "Opening \(forms.2)" : "Открываю \(forms.1)" } else { base = en ? "Opening “\(name)”" : "Открываю «\(AppGuide.accusative(name))»" }
            guard let part, let words = partNames[part] else { return base }
            return base + ": " + (en ? words.1 : words.0)
        case .openStudio(let project, let mode):
            var base: String
            if let project, let forms = roomForms[project] { base = en ? "Opening \(forms.2)" : "Открываю \(forms.1)" }
            else if let project { base = en ? "Opening “\(project)”" : "Открываю «\(AppGuide.accusative(project))»" }
            else { base = en ? "Opening the 3D studio" : "Открываю 3D‑студию" }
            if let mode, project != nil || mode != .inside { base += en ? " (\(modeName(mode, en: en)))" : " (\(modeName(mode, en: en)))" }
            return base
        case .studio(let s): return studioTitle(s, en: en, imperial: imperial)
        case .scan(let scan):
            switch scan {
            case .room: return en ? "Starting a room scan" : "Запускаю скан комнаты"
            case .house: return en ? "Starting the house exterior scan" : "Запускаю скан дома снаружи"
            case .ar: return AppGuide.title("ar", english: en)
            case .photo: return AppGuide.title("photoScan", english: en)
            }
        case .calculator(let kind, let values):
            let name = calcNames[kind] ?? (kind, kind)
            if let area = values["area"] {
                let size = areaText(area, en: en, imperial: imperial)
                return en ? "Calculating \(name.1.lowercased()): \(size)" : "Считаю: \(name.0.lowercased()), \(size)"
            }
            // Что взяли из слов — вслух: «периметр 18 м, высота 2,7 м». Ошибку сразу слышно.
            let taken = AssistantVocabulary.calculatorFields(kind).compactMap { field in values[field.key].map { fieldText(field.key, $0, unit: field.unit, en: en, imperial: imperial) } }
            if !taken.isEmpty { return (en ? "Calculating \(name.1.lowercased()): " : "Считаю: \(name.0.lowercased()), ") + taken.joined(separator: ", ") }
            return en ? "Opening the \(name.1.lowercased()) calculator" : "Открываю калькулятор «\(name.0)»"
        case .openDemo: return en ? "Opening the “House in the Pines” demo" : "Открываю пример «Дом в соснах»"
        case .budget(let v): return en ? "Setting the budget to \(AssistantText.money(v, en: en))" : "Ставлю бюджет \(AssistantText.money(v, en: en))"
        case .spend(let v, let item):
            let money = AssistantText.money(v, en: en)
            if let item { return en ? "Recording \(money) → “\(articleNames[item] ?? item)”" : "Записываю трату \(money) → «\(item)»" }
            return en ? "Recording a \(money) expense" : "Записываю трату \(money)"
        case .task(let t): return en ? "Adding a task: \(t)" : "Добавляю задачу: \(t)"
        case .note(let t): return en ? "Adding to the log: \(t)" : "Записываю в журнал: \(t)"
        case .objectKind(let kind, let floor):
            let ru = ["apartment": "квартира", "house": "дом", "premises": "помещение"][kind] ?? kind
            let english = ["apartment": "an apartment", "house": "a house", "premises": "commercial premises"][kind] ?? kind
            if let floor { return en ? "Got it: \(english), floor \(floor)" : "Запомнил: \(ru), \(floor) этаж" }
            return en ? "Got it: \(english)" : "Запомнил: \(ru)"
        case .contact(let role, let trade, let message):
            let ru = trade.flatMap { tradeNames[$0]?.0 } ?? role.flatMap { roleNames[$0]?.0 } ?? "мастеру"
            let english = trade.flatMap { tradeNames[$0]?.1 } ?? role.flatMap { roleNames[$0]?.1 } ?? "a tradesman"
            if message { return en ? "Texting \(english)" : "Пишу \(ru)" }
            return en ? "Calling \(english)" : "Звоню \(ru)"
        case .stores(let query):
            if let query { return en ? "Looking for “\(query)” near the site" : "Ищу «\(query)» рядом с объектом" }
            return en ? "Looking for hardware stores nearby" : "Ищу строительные магазины рядом"
        case .help(let topic):
            if let topic { return en ? (helpNames[topic].map { "Opening help: \($0)" } ?? "Opening help") : "Открываю инструкцию: \(topic)" }
            return en ? "Opening help" : "Открываю помощь"
        case .ask: return en ? "Asking the assistant" : "Спрашиваю помощника"
        case .cancel: return en ? "Stopping" : "Останавливаю"
        case .support(let human):
            if human { return en ? "Calling an operator" : "Зову оператора" }
            return en ? "Opening support" : "Открываю поддержку"
        case .tour: return en ? "Starting the app tour" : "Начинаю экскурсию по приложению"
        case .point: return en ? "Showing where to tap" : "Показываю, куда нажать"
        }
    }

    /// Название предмета, как его сказали: «ковер» → «ковёр»; без названия — «выбранное».
    static func itemName(_ name: String?, en: Bool) -> String {
        guard let name, !name.isEmpty else { return en ? "the selection" : "выбранное" }
        return name.split(separator: " ").map { $0 == "ковер" ? "ковёр" : String($0) }.joined(separator: " ")
    }

    static let openingNames: [String: (String, String)] = [
        "window": ("окно", "a window"), "door": ("дверь", "a door"), "arch": ("арку", "an arch"), "opening": ("проём", "an opening"),
    ]

    static func meters(_ v: Double, en: Bool) -> String { en ? "\(AssistantText.number(v, en: en)) m" : "\(AssistantText.number(v, en: en)) м" }

    static func studioTitle(_ s: StudioCommand, en: Bool, imperial: Bool = false) -> String {
        let lengthText = { (v: Double) in length(v, en: en, imperial: imperial) }
        switch s {
        case .mode(let m):
            switch m {
            case .plan: return en ? "Showing the plan" : "Показываю план"
            case .inside: return en ? "Showing in 3D" : "Показываю в 3D"
            case .outside: return en ? "Showing the house outside" : "Показываю дом снаружи"
            }
        case .add(let kind, let room, let near):
            let name = kindNames[kind] ?? (kind, kind)
            let nearText: [String: (String, String)] = ["window": (" у окна", " by the window"), "door": (" у двери", " by the door"),
                                                        "wall": (" у стены", " against the wall"), "center": (" по центру", " in the center")]
            let anchor = near.flatMap { nearText[$0] }.map { en ? $0.1 : $0.0 } ?? ""
            return en ? "Placing \(name.1)\(anchor)\(inRoom(room, en: en))" : "Ставлю \(name.0)\(anchor)\(inRoom(room, en: en))"
        case .deleteSelected: return en ? "Deleting the selection" : "Удаляю выбранное"
        case .duplicateSelected: return en ? "Duplicating the selection" : "Дублирую выбранное"
        case .rotateSelected(let d): return en ? "Rotating by \(AssistantText.number(d, en: en))°" : "Поворачиваю на \(AssistantText.number(d, en: en))°"
        case .finish(let surface, let query, let room):
            let names: [AssistantSurface: (String, String)] = [.floor: ("Пол", "Floor"), .walls: ("Стены", "Walls"), .ceiling: ("Потолок", "Ceiling"),
                                                               .skirting: ("Плинтус", "Skirting")]
            let name = names[surface] ?? ("", "")
            let q = query.isEmpty ? (en ? "new finish" : "новая отделка") : query
            return en ? "\(name.1): \(q)\(inRoom(room, en: en))" : "\(name.0): \(q)\(inRoom(room, en: en))"
        case .daylight(let hour):
            let h = Int(hour.rounded(.down)), m = Int(((hour - hour.rounded(.down)) * 60).rounded())
            let time = String(format: "%d:%02d", h, m)
            return en ? "Setting the light to \(time)" : "Ставлю свет на \(time)"
        case .camera(let c):
            switch c {
            case .top: return en ? "Camera from above" : "Камера сверху"
            case .corner: return en ? "Camera from the corner" : "Камера из угла"
            case .door: return en ? "Camera from the door" : "Камера от двери"
            }
        case .level(let l): return en ? "Going to floor \(l)" : "Перехожу на \(l)‑й этаж"
        case .undo: return en ? "Undoing the last step" : "Отменяю последнее"
        case .redo: return en ? "Redoing" : "Возвращаю"
        case .measure: return en ? "Turning on the tape" : "Включаю рулетку"
        case .render: return en ? "Rendering this view" : "Делаю рендер этого вида"
        case .walk: return en ? "Starting a walk" : "Начинаю прогулку"
        case .cineTour: return en ? "Opening the walkthrough video" : "Открываю видеоролик прогулки"
        case .removeItem(let name, let room):
            return en ? "Removing \(itemName(name, en: en))\(inRoom(room, en: en))" : "Убираю \(itemName(name, en: en))\(inRoom(room, en: en))"
        case .selectItem(let name, let room):
            return en ? "Selecting \(itemName(name, en: en))\(inRoom(room, en: en))" : "Выбираю \(itemName(name, en: en))\(inRoom(room, en: en))"
        case .moveItem(let name, let direction, let distance, let toward):
            var parts: [String] = []
            let anchors: [String: (String, String)] = ["окно": ("к окну", "to the window"), "дверь": ("к двери", "to the door"),
                                                       "угол": ("в угол", "into the corner"), "стена": ("к стене", "against the wall")]
            if let toward { parts.append(anchors[toward].map { en ? $0.1 : $0.0 } ?? (en ? "next to \(itemName(toward, en: en))" : "к «\(itemName(toward, en: en))»")) }
            let directions: [String: (String, String)] = ["left": ("влево", "left"), "right": ("вправо", "right"), "forward": ("вперёд", "forward"),
                                                          "back": ("назад", "back"), "center": ("в центр", "to the center")]
            if let direction, let d = directions[direction] { parts.append(en ? d.1 : d.0) }
            if let distance { parts.append(en ? "by \(lengthText(distance))" : "на \(lengthText(distance))") }
            let tail = parts.isEmpty ? "" : " " + parts.joined(separator: " ")
            return en ? "Moving \(itemName(name, en: en))\(tail)" : "Двигаю \(itemName(name, en: en))\(tail)"
        case .rotateItem(let name, let degrees):
            let d = AssistantText.number(degrees, en: en)
            return en ? "Rotating \(itemName(name, en: en)) by \(d)°" : "Поворачиваю \(itemName(name, en: en)) на \(d)°"
        case .resizeItem(let name, let width, let depth, let height):
            var parts: [String] = []
            if let width, let depth {
                parts.append(imperial ? "\(lengthText(width)) × \(lengthText(depth))" : "\(AssistantText.number(width, en: en)) × \(meters(depth, en: en))")
            }
            else if let width { parts.append(en ? "width \(lengthText(width))" : "ширина \(lengthText(width))") }
            else if let depth { parts.append(en ? "depth \(lengthText(depth))" : "глубина \(lengthText(depth))") }
            if let height { parts.append(en ? "height \(lengthText(height))" : "высота \(lengthText(height))") }
            let tail = parts.isEmpty ? "" : (en ? ": " : " — ") + parts.joined(separator: ", ")
            return en ? "Resizing \(itemName(name, en: en))\(tail)" : "Меняю размер: \(itemName(name, en: en))\(tail)"
        case .recolorItem(let name, _):
            return en ? "Repainting \(itemName(name, en: en))" : "Перекрашиваю \(itemName(name, en: en))"
        case .replaceItem(let name, let kind):
            return en ? "Replacing \(itemName(name, en: en)) with “\(itemName(kind, en: en))”" : "Меняю \(itemName(name, en: en)) на «\(itemName(kind, en: en))»"
        case .addWall(let room, _, let at):
            if let at, abs(at - 0.5) < 0.01 { return en ? "Splitting the room in half\(inRoom(room, en: en))" : "Делю комнату пополам\(inRoom(room, en: en))" }
            return en ? "Adding a partition wall\(inRoom(room, en: en))" : "Ставлю перегородку\(inRoom(room, en: en))"
        case .removeWall(let room, let number):
            if let number = number.map({ WallLetters.name($0, en: en) }) { return en ? "Removing wall \(number)\(inRoom(room, en: en))" : "Убираю стену \(number)\(inRoom(room, en: en))" }
            return en ? "Removing the selected wall" : "Убираю выбранную стену"
        case .setWallLength(let room, let wall, let length):
            let number = WallLetters.name(wall, en: en)
            return en ? "Wall \(number): \(lengthText(length))\(inRoom(room, en: en))" : "Стена \(number): \(lengthText(length))\(inRoom(room, en: en))"
        case .setCeilingHeight(let room, let height):
            return en ? "Ceiling: \(lengthText(height))\(inRoom(room, en: en))" : "Потолок: \(lengthText(height))\(inRoom(room, en: en))"
        case .addOpening(let kind, let room, let wall, let width):
            let name = openingNames[kind] ?? openingNames["opening"]!
            var tail = ""
            if let wall = wall.map({ WallLetters.name($0, en: en) }) { tail += en ? " on wall \(wall)" : " на стену \(wall)" }
            if let width { tail += en ? ", \(lengthText(width)) wide" : " шириной \(lengthText(width))" }
            return en ? "Adding \(name.1)\(tail)\(inRoom(room, en: en))" : "Добавляю \(name.0)\(tail)\(inRoom(room, en: en))"
        case .removeOpening(let kind, let room, let wall):
            let name = kind.flatMap { openingNames[$0] } ?? openingNames["opening"]!
            let english = name.1.replacingOccurrences(of: "an ", with: "the ").replacingOccurrences(of: "a ", with: "the ")
            let onWall = wall.map { WallLetters.name($0, en: en) }.map { en ? " on wall \($0)" : " на стене \($0)" } ?? ""
            return en ? "Removing \(english)\(onWall)\(inRoom(room, en: en))" : "Убираю \(name.0)\(onWall)\(inRoom(room, en: en))"
        case .listItems(let room):
            if let room, !room.isEmpty { return en ? "What's\(inRoom(room, en: en))" : "Что стоит\(inRoom(room, en: en))" }
            return en ? "What's in the room" : "Что стоит в комнате"
        case .listDetails(let room):
            return en ? "Room details\(inRoom(room, en: en))" : "Детали помещения\(inRoom(room, en: en))"
        case .open(let request):
            if request.hasPrefix("catalog-search:") {
                let q = String(request.dropFirst("catalog-search:".count))
                return en ? "Searching the catalog: \(q)" : "Ищу в каталоге: \(q)"
            }
            let names: [String: (String, String)] = [
                "render": ("Открываю рендер этого вида", "Opening the render of this view"), "settings": ("Открываю «Вид»", "Opening View"),
                "sheet-rooms": ("Открываю комнаты", "Opening rooms"), "sheet-walls": ("Открываю стены", "Opening walls"),
                "sheet-furniture": ("Открываю каталог мебели", "Opening the furniture catalog"), "sheet-finish": ("Открываю отделку", "Opening finishes"),
                "sheet-search": ("Открываю поиск по каталогу", "Opening catalog search"), "sheet-full": ("Разворачиваю лист", "Expanding the sheet"),
                "sheet-close": ("Сворачиваю лист", "Collapsing the sheet"), "estimate": ("Открываю смету", "Opening the estimate"),
                "share": ("Открываю «Поделиться»", "Opening Share"), "share-plan": ("Готовлю картинку плана", "Preparing a picture of the plan"),
                "drawings": ("Готовлю чертежи PDF", "Preparing PDF drawings"), "drawing-set": ("Открываю набор чертежей", "Opening the drawing set"),
                "dxf": ("Готовлю DXF для автокада", "Preparing a DXF for AutoCAD"), "estimate-pdf": ("Готовлю смету в PDF", "Preparing the estimate PDF"),
                "fit": ("Вписываю план в экран", "Fitting the plan to the screen"), "mode-2d": ("Показываю план", "Showing the plan"),
                "mode-3d": ("Показываю в 3D", "Showing in 3D"), "mode-outside": ("Показываю дом снаружи", "Showing the house outside"),
                "ai-design": ("Открываю ИИ‑дизайн", "Opening AI design"), "draft": ("Делаю картинку 3D — бесплатно", "Making a 3D picture, free"),
                "hd": ("Рендер этого вида", "Render of this view"), "360": ("Открываю фото 360°", "Opening the 360° photo"),
                "cine": ("Снимаю кино‑тур", "Making a cinematic tour"), "camera-eye": ("Камера на уровне глаз", "Camera at eye level"),
                "camera-top": ("Камера сверху", "Camera from above"), "object-size": ("Открываю размеры предмета", "Opening the item's size"),
                "object-look": ("Открываю вид и материал", "Opening look & material"), "undo": ("Отменяю последнее", "Undoing the last step"),
                "redo": ("Возвращаю", "Redoing"), "networks": ("Показываю электрику и трубы", "Showing wiring and pipes"),
                "measure": ("Включаю рулетку", "Turning on the tape measure"), "walk": ("Открываю прогулку", "Opening the walkthrough"),
                "window": ("Показываю вид из окна", "Showing the window view"),
            ]
            let name = names[request] ?? ("Открываю", "Opening")
            return en ? name.1 : name.0
        case .viewPref(let pref, let on):
            switch pref {
            case "snapWalls": return en ? "Snap to walls \(on ? "on" : "off")" : "Привязка к стенам \(on ? "включена" : "выключена")"
            case "snapObjects": return en ? "Snap to objects \(on ? "on" : "off")" : "Привязка к предметам \(on ? "включена" : "выключена")"
            case "snapGrid": return en ? "Snap to grid \(on ? "on" : "off")" : "Привязка к сетке \(on ? "включена" : "выключена")"
            case "lockWalls": return en ? (on ? "Locking the walls" : "Unlocking the walls") : (on ? "Закрепляю стены" : "Открепляю стены")
            case "hideFurniture": return en ? (on ? "Hiding the furniture" : "Showing the furniture") : (on ? "Скрываю мебель" : "Показываю мебель")
            case "dimsInside": return en ? "Inside dimensions \(on ? "on" : "off")" : "Размеры внутри \(on ? "включены" : "выключены")"
            case "dimsOutside": return en ? "Outside dimensions \(on ? "on" : "off")" : "Размеры снаружи \(on ? "включены" : "выключены")"
            case "lightBackground": return en ? (on ? "Light studio background" : "Black studio background") : (on ? "Делаю фон студии светлым" : "Делаю фон студии чёрным")
            default: return en ? "View" : "Вид"
            }
        case .units(let units):
            let names: [String: (String, String)] = ["m": ("метры", "metres"), "cm": ("сантиметры", "centimetres"), "mm": ("миллиметры", "millimetres")]
            let name = names[units] ?? (units, units)
            return en ? "Units: \(name.1)" : "Единицы: \(name.0)"
        case .mirrorItem(let name):
            return en ? "Mirroring \(itemName(name, en: en))" : "Отражаю \(itemName(name, en: en))"
        case .elevateItem(let name, let height):
            if height <= 0 { return en ? "Putting \(itemName(name, en: en)) on the floor" : "Ставлю \(itemName(name, en: en)) на пол" }
            return en ? "Raising \(itemName(name, en: en)) to \(meters(height, en: en)) off the floor"
                : "Поднимаю \(itemName(name, en: en)) на \(meters(height, en: en)) от пола"
        case .renameRoom(let room, let name):
            let forms = room.flatMap { r in roomForms.first { r.lowercased().hasPrefix($0.key) }?.value }
            if let forms { return en ? "Renaming \(forms.2) to «\(name)»" : "Переименовываю \(forms.1) в «\(name)»" }
            return en ? "Renaming the room to «\(name)»" : "Переименовываю комнату в «\(name)»"
        case .addRoom(let name, let width, let depth):
            let title = name.map { "«\($0)»" }
            var size = ""
            if let width, let depth { size = " \(AssistantText.number(width, en: en)) × \(meters(depth, en: en))" }
            if let title { return en ? "Adding room \(title)\(size)" : "Добавляю комнату \(title)\(size)" }
            return en ? "Adding a room\(size)" : "Добавляю комнату\(size)"
        case .deleteRoom(let room):
            let forms = room.flatMap { r in roomForms.first { r.lowercased().hasPrefix($0.key) }?.value }
            if let forms { return en ? "Deleting \(forms.2)" : "Удаляю \(forms.1)" }
            if let room, !room.isEmpty { return en ? "Deleting room «\(room)»" : "Удаляю комнату «\(room)»" }
            return en ? "Deleting the room" : "Удаляю комнату"
        case .searchCatalog(let query):
            return en ? "Searching the catalog: \(query)" : "Ищу в каталоге: \(query)"
        case .aspect(let aspect):
            return en ? "Frame \(aspect)" : "Формат кадра \(aspect)"
        }
    }
}


// MARK: - Числа, как их пишут люди и распознавание речи

/// «1 500», «2,5» и «0.5» — дробь; «1.500.000» и «1,500,000» — тысячи; «1,234.5» и «1.234,5» — последний знак дробный;
/// «20,000» — двадцать тысяч (одна запятая, ровно три цифры после неё, целая часть 1–999 без нуля впереди) —
/// так пишет английское и китайское распознавание речи; русская дробь пишется «2,5» или «0,125».
enum AssistantNumber {
    /// Первое число в строке («2.5 м», «бюджет 20,000») или nil.
    static func parse(_ raw: String) -> Double? {
        let text = raw.replacingOccurrences(of: "−", with: "-")
        guard let regex = try? NSRegularExpression(pattern: #"-?\d[\d.,'\x{00A0}\x{202F} ]*"#),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else { return nil }
        var s = String(text[range]).filter { !" '\u{00a0}\u{202f}".contains($0) }
        while let last = s.last, last == "." || last == "," { s.removeLast() }
        let commas = s.filter { $0 == "," }.count
        let dots = s.filter { $0 == "." }.count
        if commas > 0, dots > 0 {
            if let comma = s.lastIndex(of: ","), let dot = s.lastIndex(of: "."), comma > dot {
                s = s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            } else {
                s = s.replacingOccurrences(of: ",", with: "")
            }
        } else if commas > 1 {
            s = s.replacingOccurrences(of: ",", with: "")
        } else if dots > 1 {
            s = s.replacingOccurrences(of: ".", with: "")
        } else if commas == 1 {
            s = isGrouped(s, separator: ",") ? s.replacingOccurrences(of: ",", with: "") : s.replacingOccurrences(of: ",", with: ".")
        }
        guard let value = Double(s), value.isFinite else { return nil }
        return value
    }

    /// «20,000» и «1,500,000» → «20000», «1500000»; «1.500.000» → «1500000»; дроби («2,5», «0,125», «2.5») — как были.
    static func ungroup(_ text: String) -> String {
        var out = text
        for (pattern, separator) in [(#"(?<![\d.,])[1-9]\d{0,2}(?:,\d{3})+(?![\d,]|\.\d)"#, ","),
                                     (#"(?<![\d.,])[1-9]\d{0,2}(?:\.\d{3}){2,}(?![\d.]|,\d)"#, ".")] {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let matches = regex.matches(in: out, range: NSRange(out.startIndex..., in: out)).reversed()
            for match in matches {
                guard let range = Range(match.range, in: out) else { continue }
                out.replaceSubrange(range, with: out[range].replacingOccurrences(of: separator, with: ""))
            }
        }
        return out
    }

    private static func isGrouped(_ s: String, separator: Character) -> Bool {
        let parts = s.split(separator: separator, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let whole = parts[0].hasPrefix("-") ? parts[0].dropFirst() : parts[0][...]
        return parts[1].count == 3 && parts[1].allSatisfy(\.isNumber) && (1...3).contains(whole.count)
            && whole.allSatisfy(\.isNumber) && whole.first != "0"
    }
}

// MARK: - Инженерные сети

/// «Покажи проводку на кухне»: какой слой и какую комнату показать на экране «Инженерные сети». Помощник открывает
/// функции по id каталога ("engineering"), а слой и комнату экран забирает отсюда — один раз и только свежие.
enum AssistantEngineering {
    struct Request: Equatable {
        /// `EngLayer.rawValue`: "power", "lighting", "lowVoltage", "coldWater", "sewer", "heating", "ventilation", "gas"; nil — все сети.
        var layer: String?
        /// Название комнаты проекта или основа слова («кухн», «ванн», "kitchen"); nil — весь объект.
        var room: String?
        /// «Где нельзя сверлить» — включить полосы вдоль трасс.
        var noDrill = false
        var at = Date()
    }

    static var pending: Request?

    /// Забрать запрос, если команда разобрана меньше минуты назад; второй раз — nil.
    static func take(maxAge: TimeInterval = 60) -> Request? {
        defer { pending = nil }
        guard let request = pending, Date().timeIntervalSince(request.at) < maxAge else { return nil }
        return request
    }
}

extension AssistantRules {
    /// Сети по словам: (слой, основы, «сильное» слово — хватает и без «покажи» в короткой фразе). Первая подходящая.
    static let engineeringWords: [(layer: String?, stems: [String], strong: Bool)] = [
        (nil, ["инженерн", "коммуникац", "engineering", "utilities"], true),
        ("lowVoltage", ["слаботоч", "интернет", "домофон", "сигнализац", "intercom", "alarm"], false),
        ("lighting", ["освещен", "светильник", "выключател", "lighting"], false),
        ("power", ["проводк", "электропроводк", "электросет", "wiring"], true),
        ("power", ["щиток", "щитк", "электрощит", "fusebox", "breaker"], true),
        ("power", ["розетк", "кабел", "электрик", "socket", "outlet", "cable"], false),
        ("sewer", ["канализац", "sewer"], true),
        ("sewer", ["слив", "drain"], false),
        ("coldWater", ["водопровод", "водоснабж", "plumbing"], true),
        ("coldWater", ["труб", "сантехник", "pipe"], false),
        ("heating", ["отоплен", "heating"], true),
        ("heating", ["радиатор", "батаре", "radiator"], false),
        ("ventilation", ["вентиляц", "ventilation"], true),
        ("ventilation", ["вытяжк", "exhaust", "extractor"], false),
        ("gas", ["газопровод"], true),
    ]

    /// «Покажи проводку на кухне», «где трубы в ванной», «схема щитка», «где нельзя сверлить», «show the wiring in the kitchen».
    /// Не команда, если это покупка, расчёт, звонок, задача или правка в студии («добавь розетку», «купи кабель»).
    static func engineering(_ w: AssistantWords, _ ctx: AssistantContext) -> AssistantEngineering.Request? {
        guard !w.t.isEmpty, w.t.count <= 12 else { return nil }
        let blocked = ["добав", "постав", "убер", "удал", "перенес", "перестав", "подвин", "купи", "купл", "закаж", "заказ", "посчит", "рассчит",
                       "сколько", "позвон", "напиш", "набер", "вызов", "отправ", "смет", "цена", "цены", "цену", "стоит", "стоим", "потрат", "заплат", "оплат",
                       "задач", "запиш", "add", "put", "remove", "delete", "move", "buy", "order", "call", "text", "send", "cost", "price",
                       "estimate", "task"]
        if w.has(blocked) { return nil }
        let show = w.has(["покаж", "показ", "откр", "посмотр", "смотр", "увид", "схем", "где", "show", "open", "where", "see", "view", "display"])
        let drill = w.has(["сверл", "drill"])
        var found: (layer: String?, strong: Bool)?
        for entry in engineeringWords where w.has(entry.stems) {
            found = (entry.layer, entry.strong)
            break
        }
        if found == nil, w.word(["газ", "газа", "газу", "газом", "газе", "газовый", "газовая", "газовую", "газовой", "gas"]) { found = ("gas", false) }
        if found == nil, drill { found = (nil, true) }
        guard let hit = found else { return nil }
        // Без «покажи» — только короткая фраза с «сильным» словом: «проводка на кухне», «канализация в ванной».
        if !show && !(hit.strong && w.t.count <= 5) { return nil }
        // В открытой студии «покажи светильник», «где радиатор» — про предметы сцены: сети — только по «сильным» словам.
        if ctx.studioOpen && !hit.strong { return nil }
        return AssistantEngineering.Request(layer: hit.layer, room: room(w, ctx, exclude: []), noDrill: drill)
    }
}

// MARK: - Дела: «напомни завтра…», «добавь замечание: …», «отметь оплату аванса», «напиши прорабу, что…»

private extension AssistantRules {
    /// Слово фразы, как его сказали, и оно же для сравнения; `ends` — после него двоеточие или тире: дальше слова человека.
    struct Said {
        let raw: String
        let word: String
        let ends: Bool

        static func list(_ text: String) -> [Said] {
            let marks = CharacterSet.punctuationCharacters.union(.symbols)
            var out: [Said] = []
            for piece in text.split(whereSeparator: \.isWhitespace).map(String.init) {
                let word = piece.lowercased().replacingOccurrences(of: "ё", with: "е").trimmingCharacters(in: marks)
                // Отдельное тире — конец обращения: «напиши прорабу — плитка приехала».
                guard !word.isEmpty else { if let last = out.popLast() { out.append(Said(raw: last.raw, word: last.word, ends: true)) }; continue }
                out.append(Said(raw: piece, word: word, ends: piece.hasSuffix(":")))
            }
            return out
        }

        /// Слова обратно во фразу — без знаков по краям и с заглавной буквы.
        static func text(_ words: ArraySlice<Said>) -> String {
            let line = words.map(\.raw).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:—–-«»\"\n"))
            return line.prefix(1).uppercased() + line.dropFirst()
        }
        static func text(_ words: [Said]) -> String { text(words[...]) }
    }

    /// Дело, названное прямо. Приложение, которое дел ещё не умеет, делает `fallback`.
    static func deed(_ raw: String, _ w: AssistantWords, _ ctx: AssistantContext, now: Date, calendar: Calendar) -> NikaDeed? {
        let said = Said.list(raw)
        guard said.count >= 2, said.count <= 60 else { return nil }
        if let look = NikaLook.deed(raw, rooms: ctx.roomNames, current: ctx.currentRoom) { return look }
        return remark(said, w, ctx) ?? marked(said, w) ?? moved(raw, w, ctx, now: now, calendar: calendar) ?? bought(said, w) ?? reached(said, w, ctx)
            ?? dated(raw, w, now: now, calendar: calendar)
    }

    /// Ближайшее, что умеет и прежнее приложение: запись как раньше или экран, где это делают.
    static func fallback(_ deed: NikaDeed, _ raw: String, _ w: AssistantWords) -> AssistantCommand {
        switch deed {
        case .task(let title, _, _): return object(raw, w) ?? fallbackTask(raw, w) ?? .task(title)
        case .move: return .openFeature("tasks")
        case .mark(let mark): return mark.kind.map { .openFeature($0.place) } ?? object(raw, w) ?? .ask(raw)
        case .remark: return .openFeature("newRemark")
        case .buy: return .openFeature("purchase")
        case .work: return .openFeature("schedule")
        case .photo: return .openFeature("files")
        case .like, .recall: return .ask(raw)
        case .reach(let reach): return reach.role == nil && reach.trade == nil ? .ask(raw) : .contact(role: reach.role, trade: reach.trade, message: reach.message)
        }
    }

    // MARK: Замечание

    static let remarkNouns = ["замечан", "дефект", "недодел", "недочет", "брак", "issue", "defect", "snag", "remark"]
    private static let remarkVerbs = ["добав", "запиш", "созда", "внес", "зафиксир", "отмет", "нов", "есть", "add", "log", "new", "create", "write", "record", "there"]

    /// «Добавь замечание: дверь в ванной не закрывается», «замечание по кухне: скол на плитке», «запиши дефект — трещина».
    private static func remark(_ said: [Said], _ w: AssistantWords, _ ctx: AssistantContext) -> NikaDeed? {
        guard !w.has(showVerbs), !isQuestion(w), let noun = said.prefix(5).firstIndex(where: { word in remarkNouns.contains { word.word.hasPrefix($0) } }) else { return nil }
        let one = ["замечание", "замечания", "дефект", "недоделка", "недоделку", "недочет", "брак", "issue", "defect", "snag", "remark"].contains(said[noun].word)
        let asked = said[..<noun].contains { word in remarkVerbs.contains { word.word.hasPrefix($0) } }
        guard asked || one && noun == 0 else { return nil }
        var tail = said[(noun + 1)...]
        // «Замечание исправлено» — о готовом, а не новое.
        guard !tail.isEmpty, !AssistantWords(tail.map(\.word)).has(["исправл", "устран", "принят", "закрыт", "готов", "fixed", "accepted"]) else { return nil }
        // Что до двоеточия — где это: «по кухне: скол на плитке».
        let place = said[noun].ends ? nil : tail.firstIndex(where: \.ends)
        if let place { tail = said[(place + 1)...] }
        while let first = tail.first, ["что", "о", "про", "that", "about"].contains(first.word), tail.count > 1 { tail.removeFirst() }
        let room = remarkRoom(w, ctx)
        // Назвали только комнату — слов ещё нет: их спросит сам экран.
        let empty = tail.allSatisfy { word in AppGuide.isService(word.word) || AssistantRules.room(AssistantWords([word.word]), ctx, exclude: []) != nil }
        return empty ? nil : .remark(Said.text(tail), room: room)
    }

    /// Жалоба без слова «замечание»: «дверь в ванной не закрывается», «добавь трещину на стене в кухне», «кран протекает». Раньше из
    /// неё получались новая дверь и новая стена на плане.
    static func complaint(_ raw: String, _ w: AssistantWords, _ ctx: AssistantContext) -> NikaDeed? {
        let signs = ["трещин", "царапин", "вмятин", "отслаива", "отслои", "отклеи", "отвалил", "отвалива", "отходит", "отошл", "вздул", "протека", "подтека", "протечк", "скрипит", "шата", "перекос", "пузыр",
                     "crack", "scratch", "leak", "peeling", "crooked", "chipped"]
        let words: Set<String> = ["скол", "сколы", "скола", "криво", "кривая", "кривой", "течет", "текут", "капает", "болтается", "stuck", "broken"]
        let never = zip(w.t, w.t.dropFirst()).contains { a, b in
            ["не", "doesn't", "won't", "don't"].contains(a) && ["закрыва", "открыва", "запира", "работа", "держ", "горит", "включа", "грее", "смыва", "close", "open", "work", "lock"].contains { b.hasPrefix($0) }
        }
        let first = w.t.first ?? ""
        guard w.t.count >= 2, w.has(signs) || w.word(Array(words)) || never, !isQuestion(w), !raw.contains("?"), !w.has(showVerbs), !w.has(calcVerbs), !deletes(w), AssistantText.quantities(w.t).isEmpty,
              !["надо", "нужно", "need", "задача", "напомни", "купить", "заделай", "почини", "исправь", "fix", "repair"].contains(first),
              !w.has(["приложени", "программ", "интернет", "связь", "сканер", "app"]) else { return nil }
        var said = Said.list(raw)
        let verbs = ["добав", "запиш", "отмет", "внес", "add", "log", "record"]
        if let lead = said.first, verbs.contains(where: { lead.word.hasPrefix($0) }), said.count > 1 {
            said.removeFirst()
            // «Добавь трещину» — замечание «Трещина».
            let names = ["трещину": "трещина", "царапину": "царапина", "вмятину": "вмятина", "протечку": "протечка"]
            if let name = names[said[0].word] { said[0] = Said(raw: name, word: name, ends: false) }
        }
        return .remark(Said.text(said), room: remarkRoom(w, ctx))
    }

    private static func remarkRoom(_ w: AssistantWords, _ ctx: AssistantContext) -> String? {
        guard let name = room(w, ctx, exclude: []) else { return nil }
        return ctx.roomNames.contains(name) ? name : AssistantVocabulary.roomTitle(name) ?? name
    }

    // MARK: Отметить сделанное

    private static let marking: Set<String> = ["отметь", "отметьте", "отметить", "отмечай", "закрой", "закройте", "заверши", "завершить", "mark", "complete", "close", "finish"]
    /// Не название: «отметь, что клей уже куплен» — клей.
    private static let markNoise: Set<String> = [
        "что", "я", "мы", "уже", "все", "как", "по", "за", "и", "пожалуйста", "у", "меня", "нас", "сегодня", "вчера", "задача", "задачу", "задачи", "дело", "оплату", "оплата", "оплаты", "платеж", "платежа", "платежом",
        "прошла", "прошел", "сделано", "сделана", "сделан", "сделал", "сделала", "сделали", "сделанной", "сделанным", "выполнена", "выполнено", "выполнил", "выполнила", "выполненной", "готова", "готово", "готов", "закрыта", "закрыто", "завершена", "завершено",
        "куплен", "куплена", "куплено", "куплены", "купил", "купила", "купили", "купленным", "купленной", "купленными", "оплачен", "оплачена", "оплачено", "оплачены", "оплатил", "оплатила", "оплатили", "оплаченным", "оплаченной", "заплатил", "заплатила", "заплатили",
        "the", "a", "is", "are", "as", "of", "for", "that", "task", "done", "completed", "finished", "paid", "bought", "payment", "i", "we", "have", "it",
    ]

    /// «Задача сделана», «отметь оплату аванса», «клей куплен», «закрой задачу купить клей», «отметь клей».
    private static func marked(_ said: [Said], _ w: AssistantWords) -> NikaDeed? {
        let first = said[0].word, asks = marking.contains(first)
        guard !isQuestion(w), !w.has(showVerbs), !w.has(["журнал", "дневник", "заметк", "запис", "diary", "note"]), !w.word(["не", "not"]) else { return nil }
        func any(_ list: Set<String>) -> Bool { said.contains { list.contains($0.word) } }
        let amount = moneyAmounts(w).first?.value
        let done: Set<String> = ["сделана", "сделано", "сделан", "сделал", "сделала", "сделали", "выполнена", "выполнено", "выполнил", "выполнила", "готова", "готово", "закрыта", "завершена", "завершено", "сделанной", "выполненной", "done", "completed", "finished"]
        let kind: NikaMark.Kind
        if any(["куплен", "куплена", "куплено", "куплены", "купленным", "купленной", "купленными"]) || asks && any(["купил", "купила", "купили", "bought"]) { kind = .purchase }
        else if any(["оплачен", "оплачена", "оплачено", "оплачены", "оплаченным", "оплаченной"]) || asks && (w.has(["оплат", "платеж", "payment"]) || any(["paid"])) { kind = .payment }
        // «Оплатил аванс» — сумма уже есть в платежах; «оплатил плитку» — спросим, сколько.
        else if any(["оплатил", "оплатила", "оплатили", "заплатил", "заплатила", "заплатили"]), amount == nil, w.has(["аванс", "этап", "предоплат", "платеж"]) { kind = .payment }
        else if w.has(["задач", "task"]) && (asks || any(done)) || ["сделано", "готово", "выполнено", "done"].contains(first) && said[0].ends { kind = .task }
        else if ["отметь", "отметьте", "отметить", "отмечай", "mark"].contains(first), said[1].word != "что", !said[0].ends, amount == nil, said.count <= 6 {
            // «Отметь, что приехали окна», «отметь: привезли плитку» — запись, а не отметка.
            let past = said.dropFirst().contains { word in word.word.count > 4 && ["ли", "ла", "ло"].contains { word.word.hasSuffix($0) } }
            let name = said.dropFirst().filter { !markNoise.contains($0.word) }
            return past || name.isEmpty || w.has(["план", "стен", "plan", "wall"]) ? nil : .mark(NikaMark(name: Said.text(Array(name)), kind: nil))
        } else { return nil }
        // «Добавь задачу», «новая задача» — не отметка.
        guard !w.has(["добав", "созда", "нов", "напомн", "add", "new", "create", "remind"]) else { return nil }
        let money = Set(AssistantText.quantities(w.t).flatMap { w.t[$0.start..<$0.end] })
        let name = said.enumerated().filter { !(($0.offset == 0) && asks) && !markNoise.contains($0.element.word) && !money.contains($0.element.word) && !["руб", "рублей", "рубля", "тысяч", "₽"].contains($0.element.word) }.map(\.element)
        return .mark(NikaMark(name: name.isEmpty ? nil : Said.text(name), kind: kind, amount: kind == .task ? nil : amount))
    }

    /// «Перенеси на пятницу», «сдвинь срок на завтра», «отложи звонок плиточнику на понедельник».
    private static func moved(_ raw: String, _ w: AssistantWords, _ ctx: AssistantContext, now: Date, calendar: Calendar) -> NikaDeed? {
        guard let first = w.t.first, ["перенес", "сдвин", "отлож", "передвин", "move", "postpone", "reschedul"].contains(where: { first.hasPrefix($0) }),
              mentions(w).isEmpty, let hit = NikaWhen.find(in: raw, now: now, calendar: calendar) else { return nil }
        let noise: Set<String> = ["задачу", "задача", "дело", "срок", "срока", "сроки", "напоминание", "платеж", "оплату", "ее", "его", "это", "эту", "на", "к", "the", "task", "it", "this", "to", "deadline", "reminder", "payment"]
        let name = Said.list(hit.rest).dropFirst().filter { !noise.contains($0.word) }
        return .move(NikaMark(name: name.isEmpty ? nil : Said.text(Array(name)), kind: w.has(["платеж", "оплат", "payment"]) ? .payment : .task), to: hit.when)
    }

    // MARK: Закупка

    /// «Добавь в закупку два мешка клея», «внеси клей и затирку в список покупок», “add two bags of glue to the shopping list”.
    private static func bought(_ said: [Said], _ w: AssistantWords) -> NikaDeed? {
        guard ["добав", "внес", "запиш", "допиш", "впиш", "включ", "полож", "add", "put"].contains(where: { said[0].word.hasPrefix($0) }), !w.has(["задач", "дел", "смет", "task", "todo", "estimate"]) else { return nil }
        let targets = ["закупк", "покупк", "покупок", "shopping", "purchase", "procurement", "список", "списк", "list"]
        guard said.contains(where: { word in targets.contains { word.word.hasPrefix($0) } }) else { return nil }
        // «В список покупок», «to the shopping list» — вместе с предлогом.
        var gone = Set<Int>([0])
        for (i, word) in said.enumerated() where targets.contains(where: { word.word.hasPrefix($0) }) {
            gone.insert(i)
            var k = i - 1
            while k > 0, ["в", "во", "to", "the", "my", "our", "мой", "наш", "нашу", "мою"].contains(said[k].word) { gone.insert(k); k -= 1 }
        }
        let rest = said.enumerated().filter { !gone.contains($0.offset) }.map(\.element.raw).joined(separator: " ")
        let list = NikaPurchase.list(rest.trimmingCharacters(in: CharacterSet(charactersIn: " :,.")))
        return list.isEmpty ? nil : .buy(list)
    }

    // MARK: Позвонить и написать

    /// «Позвони Сергею», «напиши прорабу, что плитка приехала». Без имени и без слов сообщения хватает команды `contact`.
    private static func reached(_ said: [Said], _ w: AssistantWords, _ ctx: AssistantContext) -> NikaDeed? {
        let first = said[0].word, message = messageVerbs.contains(first) || sendVerbs.contains(first) && w.has(["смс", "sms", "сообщен", "message"])
        guard message || callVerbs.contains(first) else { return nil }
        var to = Array(said.dropFirst()), text: String?
        if let cut = to.firstIndex(where: \.ends) {
            text = Said.text(to[(cut + 1)...])
            to = Array(to[...cut])
        } else if let cut = to.firstIndex(where: { ["что", "чтобы", "that"].contains($0.word) }), cut > 0 {
            text = Said.text(to[(to[cut].word == "чтобы" ? cut : cut + 1)...])
            to = Array(to[..<cut])
        }
        let known = contact(AssistantWords([first] + to.map(\.word)))
        var role: String?, trade: String?
        if case .contact(let r, let t, _)? = known { role = r; trade = t }
        // Имя: с заглавной буквы или знакомое; слова роли и имя самой помощницы — не имя.
        let own = ctx.assistantName.lowercased().replacingOccurrences(of: "ё", with: "е")
        let name = to.filter { word in
            guard word.word.count > 1, word.word != own, !["нике", "максу", "смс", "sms", "мне", "нам", "a", "to", "the"].contains(word.word) else { return false }
            let alone = AssistantWords([word.word])
            guard !contactRoles.contains(where: { alone.has($0.1) }), !contactTrades.contains(where: { alone.has($0.1) || alone.word($0.2) }) else { return false }
            return word.raw.first?.isUppercase == true || NikaPeople.isName(word.word)
        }
        guard !name.isEmpty && name.count <= 3 || role != nil || trade != nil else { return nil }
        if text?.isEmpty == true { text = nil }
        guard !name.isEmpty || message && text != nil else { return nil }
        return .reach(NikaReach(name: name.isEmpty ? nil : name.map { $0.raw.trimmingCharacters(in: .punctuationCharacters) }.joined(separator: " "), role: role, trade: trade, message: message, text: message ? text : nil))
    }

    // MARK: Задача со сроком

    /// «Напомни завтра позвонить плиточнику», «поручи Сергею купить клей к пятнице». Без срока и без исполнителя — прежняя команда.
    private static func dated(_ raw: String, _ w: AssistantWords, now: Date, calendar: Calendar) -> NikaDeed? {
        guard case .task(let whole)? = object(raw, w) ?? fallbackTask(raw, w) else { return nil }
        let hit = NikaWhen.find(in: whole, now: now, calendar: calendar)
        var title = Said.list(hit?.rest ?? whole), who: String?
        if ["поручи", "поручить", "назначь"].contains(title.first?.word ?? ""), title.count > 2 {
            title.removeFirst()
            // До глагола — кому: «Сергею купить клей».
            if let verb = title.firstIndex(where: { word in word.word.count > 3 && ["ть", "ти", "чь"].contains { word.word.hasSuffix($0) } }), (1...3).contains(verb) {
                who = title[..<verb].map { $0.raw.trimmingCharacters(in: .punctuationCharacters) }.joined(separator: " ")
                title.removeFirst(verb)
            }
        }
        guard hit != nil || who != nil, !title.isEmpty else { return nil }
        return .task(Said.text(title), when: hit?.when, who: who)
    }
}
