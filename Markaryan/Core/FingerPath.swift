import Foundation

// MARK: - Помощь показывает пальцем
// Спросили «как добавить чек?» — на настоящем экране загорается нужная кнопка, нажали — следующая. Здесь — какая за какой и что
// показать сейчас по тому, что видно; рамку кнопки находит экран (Views/FingerTour.swift). Списки «Ещё» — те же, что у вкладок:
// разойдутся — упадёт Tests/FingerPath.

enum FingerPath {
    /// Кнопка: вкладка внизу или любая из надписей (русские ключи).
    enum Step: Hashable, Sendable {
        case tab(AppTab)
        case button([String])
    }

    struct Route: Equatable, Sendable {
        /// Куда ведём.
        var place: AppPlace
        /// Русский ключ: имя места.
        var title: String
        var steps: [Step]
        /// Последняя кнопка — уже на самом экране: «Снять чек».
        var deeper = false
    }

    // MARK: Дорога

    /// Что лежит за «Ещё» каждой вкладки.
    static let menus: [(tab: AppTab, places: [AppPlace])] = [
        (.money, [.estimate, .payments, .shopping, .receipts, .spending, .quoteCheck, .calculators, .price, .compareShops, .countPhoto, .barcode, .stores,
                  .estimateDocs, .houseEstimate, .metalEstimate, .priceSources, .myCalculations, .priceList, .proposal]),
        (.works, [.inbox, .remarks, .acceptance, .reports, .tasks, .team, .contracts, .findMaster, .diary, .checklists, .level, .comparePlan, .comparePrices]),
        (.objects, [.files, .documents, .drawings, .objectMap, .passport, .send, .repairPath, .designPhoto, .studio, .walk, .networks, .materials, .furniture, .openings, .pictures,
                    .movie, .allRooms, .houseFromRooms, .houseYard, .whoSees, .cad]),
    ]

    /// «Добавить комнату»: что видно сразу и что — за «Ещё способы».
    static let ways: [(place: AppPlace, title: String, more: Bool)] = [
        (.scanRoom, "Скан комнаты", false), (.ruler, "Рулетка", false), (.area, "Площадь", false), (.bubbleLevel, "Уровень", false), (.item3D, "Предмет в 3D", false),
        (.pile, "Сколько кубов в куче", false), (.planPhoto, "План по фото", false), (.roomBySize, "По размерам", false), (.drawRoom, "Нарисовать комнату", false),
        (.roomByPhotos, "Размеры по фото", true), (.readyRoom, "Готовая комната", true), (.houseOutside, "Дом снаружи", true), (.importRoom, "Из файла", true),
    ]

    /// Главная кнопка на самом экране: ради неё туда и шли.
    static let deals: [(place: AppPlace, title: String)] = [
        (.receipts, "Снять чек"), (.remarks, "Снять замечание"), (.team, "Добавить мастера"), (.whoSees, "Пригласить"), (.reports, "Отчёт за день"), (.shopping, "Добавить"),
    ]

    /// Экран внутри другого экрана: чей он и как называется его строка.
    static let inner: [(place: AppPlace, inside: AppPlace, title: String)] = [
        (.wallSticker, .passport, "Наклейка на щиток"), (.invite, .team, "Пригласить"), (.scanReceipt, .receipts, "Снять чек"), (.newRemark(), .remarks, "Снять замечание"),
    ]

    /// Дорога от вкладок до места; nil — кнопками туда не показываем (профиль, настройки, одна комната). `fresh` — ничего ещё не
    /// начато: на «Объектах» тогда только «Снять свою комнату» и «Другие способы», «Ещё» нет.
    static func route(to place: AppPlace, fresh: Bool = false) -> Route? {
        guard let name = name(place) else { return nil }
        if fresh, place == .scanRoom { return Route(place: place, title: name, steps: [.tab(.objects), .button(["Снять свою комнату"])]) }
        guard fresh else { return usual(place, name) }
        return usual(place, name).flatMap { $0.steps.prefix(2) == [.tab(.objects), .button(["Ещё"])] ? nil : $0 }
    }

    private static func usual(_ place: AppPlace, _ name: String) -> Route? {
        if let own = inner.first(where: { $0.place == place }), var way = route(to: own.inside) {
            if way.deeper { way.steps.removeLast() }
            return Route(place: place, title: name, steps: way.steps + [.button([own.title])])
        }
        if place == .addRoom { return Route(place: place, title: name, steps: [.tab(.objects), .button(adding)]) }
        if let way = ways.first(where: { $0.place == place }) {
            // Первая комната: кнопка вкладки сразу ведёт к скану.
            let first = place == .scanRoom ? adding + ["Снять первую комнату"] : adding
            return Route(place: place, title: name, steps: [.tab(.objects), .button(first)] + (way.more ? [.button(["Ещё способы"])] : []) + [.button([way.title])])
        }
        guard let menu = menus.first(where: { $0.places.contains(place) }) else { return nil }
        let deal = deals.first { $0.place == place }.map { [Step.button([$0.title])] } ?? []
        return Route(place: place, title: name, steps: [.tab(menu.tab), .button(["Ещё"]), .button(place == .objectMap ? whole : [name])] + deal, deeper: !deal.isEmpty)
    }

    private static let adding = ["Добавить комнату", "Другие способы"]
    private static let whole = ["Вся квартира", "Весь дом", "Всё помещение"]
    private static func name(_ place: AppPlace) -> String? { AppGuide.places.first { AppGuide.destination($0.id)?.key == place.key }?.ru }

    /// Все дороги, которые умеем показать.
    static var all: [Route] {
        (menus.flatMap(\.places) + ways.map(\.place) + inner.map(\.place) + [.addRoom]).compactMap { route(to: $0) }
    }

    // MARK: Вопрос

    /// «Как добавить чек?», «покажи пальцем, где график» — id места, куда показать; nil — это не о кнопках приложения.
    static func asked(_ phrase: String) -> String? {
        let text = phrase.lowercased().replacingOccurrences(of: "ё", with: "е")
        var words = text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let points = text.contains("пальцем") || text.contains("point me") || text.contains("show me how")
        words.removeAll { ["пальцем", "мне", "пожалуйста", "ника", "тут", "здесь", "в", "приложении", "please", "me", "nika"].contains($0) }
        guard let first = words.first, points || ["как", "how"].contains(first), words.count <= 8 else { return nil }
        // «Как лучше», «как выбрать» — совет, а не дорога.
        guard !words.contains(where: { word in ["лучш", "выбр", "правильн", "дешевл", "стоит", "дела", "better", "choose", "much", "many"].contains { word.hasPrefix($0) } }) else { return nil }
        words.removeAll { ["как", "где", "покажи", "показать", "можно", "мы", "я", "и", "свой", "свою", "новый", "новую", "новое", "how", "to", "do", "i", "can", "show", "where", "a", "an", "the", "is", "new", "my"].contains($0) }
        guard !words.isEmpty else { return nil }
        for (id, sets) in phrases where sets.contains(where: { set in set.allSatisfy { stem in words.contains { $0.hasPrefix(stem) } } }) { return id }
        let rest = words.filter { word in !verbs.contains { word.hasPrefix($0) } }
        for list in [words, rest] where !list.isEmpty {
            if let id = AppGuide.find(list), let place = AppGuide.destination(id), route(to: place) != nil { return id }
        }
        return nil
    }

    private static let verbs = ["откр", "найт", "добав", "сдела", "созда", "посмотр", "увид", "запис", "постав", "посчит", "рассчит", "состав", "провер", "отправ", "загруз", "снят", "сня",
                                "open", "find", "add", "make", "create", "see", "check", "send", "write", "take"]

    /// Как спрашивают о деле, а не об имени экрана: все основы набора есть в вопросе.
    private static let phrases: [(id: String, stems: [[String]])] = [
        ("scan", [["скан"], ["отскан"], ["просканир"], ["обмер", "комнат"], ["сня", "комнат"], ["замер", "комнат"], ["scan", "room"], ["measure", "room"]]),
        ("planPhoto", [["план", "фото"], ["план", "бумаг"], ["plan", "photo"]]),
        ("roomBySize", [["комнат", "размер"], ["room", "size"]]),
        ("drawRoom", [["нарис", "комнат"], ["draw", "room"]]),
        ("scanReceipt", [["чек", "добав"], ["чек", "сня"], ["чек", "запис"], ["чек", "загруз"], ["receipt", "add"], ["receipt", "scan"]]),
        ("newRemark", [["замечан", "добав"], ["замечан", "запис"], ["замечан", "сня"], ["замечан", "сдела"], ["дефект", "запис"], ["issue", "add"], ["defect", "add"]]),
        ("invite", [["пригла"], ["пуст", "мастер"], ["дать", "доступ"], ["откр", "доступ"], ["подел", "объект"], ["invite"], ["share", "project"], ["give", "access"]]),
        ("whoSees", [["закр", "доступ"], ["убра", "доступ"], ["close", "access"], ["revoke", "access"]]),
        ("team", [["добав", "мастер"], ["добав", "бригад"], ["add", "contractor"], ["add", "worker"]]),
        ("estimate", [["смет", "посчит"], ["смет", "сдела"], ["смет", "состав"], ["смет", "получ"], ["estimate", "make"], ["estimate", "get"]]),
        ("quoteCheck", [["смет", "провер"], ["quote", "check"], ["estimate", "check"]]),
        ("send", [["отправ", "чертеж"], ["отправ", "файл"], ["send", "drawing"], ["send", "file"]]),
        ("contracts", [["договор", "состав"], ["договор", "сдела"], ["договор", "заключ"], ["contract", "make"], ["contract", "write"]]),
        ("reports", [["отчет", "отправ"], ["отчет", "сдела"], ["отчет", "день"], ["daily", "report"]]),
        ("acceptance", [["принят", "работ"], ["принят", "ремонт"], ["accept", "work"]]),
        ("wallSticker", [["наклейк"], ["sticker"]]),
        ("purchase", [["добав", "закуп"], ["список", "покуп"], ["shopping", "list"]]),
    ]

    // MARK: Что показать сейчас

    /// Где сейчас кнопка шага.
    enum Seen: Equatable, Sendable { case inside, above, below }

    enum Hint: Equatable, Sendable {
        /// Подсветить кнопку этого шага.
        case press(Int)
        /// Она есть, но за краем экрана.
        case scroll(Int, up: Bool)
        /// Ушли не туда: до вкладок отсюда не дотянуться.
        case lost
        case done
    }

    /// - Parameters:
    ///   - seen: кнопки шагов, которые есть на верхнем экране.
    ///   - here: ключ открытого места; nil — чужое окно.
    ///   - reached: самый дальний шаг, который уже подсвечивали.
    static func hint(_ route: Route, seen: [Int: Seen], here: String?, tabsShown: Bool, reached: Int) -> Hint {
        let last = route.steps.count - 1, home = route.steps.first.flatMap { step -> AppTab? in if case .tab(let tab) = step { return tab } else { return nil } }
        if here == route.place.key {
            guard route.deeper, let now = seen[last] else { return .done }
            return now == .inside ? .press(last) : .scroll(last, up: now == .above)
        }
        // Нажали кнопку на самом экране — открылось то, за чем шли.
        if route.deeper, reached == last { return .done }
        // «Ещё» есть на каждой вкладке: на чужой это не та кнопка.
        let away = here != nil && here != home.map { AppPlace.tab($0).key }
        // Самая дальняя из видимых: нижние шаги остались под окном «Ещё».
        let known = seen.keys.filter { $0 > (away ? 1 : 0) && !(route.deeper && $0 == last) }.sorted(by: >)
        if let step = known.first(where: { seen[$0] == .inside }) { return .press(step) }
        if let step = known.first, let side = seen[step] { return .scroll(step, up: side == .above) }
        guard tabsShown, let home else { return .lost }
        return here == AppPlace.tab(home).key ? .scroll(1, up: false) : .press(0)
    }
}
