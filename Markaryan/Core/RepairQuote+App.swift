import Foundation

// MARK: - «Сколько стоит ремонт» и открытый объект: комнаты, цены, «Сохранить в объект», куда ведёт «Смета»
// Сами расчёты — RepairQuote, OwnEstimate (с тестами); здесь только данные приложения.

extension AppStore {
    /// Город для цен: выбран или нет. На экране — он, а не `projectCity`: у того есть запасной город.
    var priceCity: PriceCity { PriceCity(city: userRegion?.city, region: userRegion?.region) }

    /// День мастера в этом городе, ₽: по нему цена работ превращается в недели.
    var masterDayRate: Double { WorkSchedule.moscowDayRate * RegionPriceFactor.factor(regionName: userRegion?.region, city: userRegion?.city) }

    /// Комнаты для расчёта: с дизайном — по нему, без дизайна — обычная отделка с работами, которые уже выбраны в комнате.
    func quoteRooms(_ plans: [FloorPlan]? = nil) -> [RepairQuote.Room] {
        (plans ?? floorPlans).map { RepairQuote.room($0, works: roomWorks(for: $0.id)) }
    }

    private func tierOptions(_ hands: [String]??) -> StudioEstimate.Options {
        var settings = RepairQuote.turnkey(objectPriceSettings, tier: .standard)
        if let hands { settings.ownHands = hands }
        return studioEstimateOptions(settings)
    }

    /// Расчёт с тем ремонтом, который выбран в объекте: сумма на «Смете» и в «Моей квартире». Комнат нет — nil.
    func objectQuote() -> RepairQuote? {
        floorPlans.isEmpty ? nil : quote(quoteRooms())
    }

    /// Сумма одной комнаты — вкладка «Смета» комнаты: та же цифра, что в «Сколько стоит ремонт». Щит и вывоз мусора — общие, в неё не входят.
    func roomQuote(_ planID: UUID) -> RepairQuote? {
        floorPlans.first { $0.id == planID }.map { quote(quoteRooms([$0]), whole: false) }
    }

    /// То же, что `objectQuote` и `roomQuote`, но в фоне: на большую квартиру уходят десятки миллисекунд.
    func objectQuoteLater() async -> RepairQuote? { floorPlans.isEmpty ? nil : await quoteLater(quoteRooms()) }

    /// `design` — с другим вариантом дизайна: «Сравнить варианты» и страница варианта.
    func roomQuoteLater(_ planID: UUID, design: DesignProposal? = nil) async -> RepairQuote? {
        guard let plan = floorPlans.first(where: { $0.id == planID }) else { return nil }
        let rooms = design.map { [RepairQuote.room(plan, design: $0, works: roomWorks(for: plan.id))] } ?? quoteRooms([plan])
        return await quoteLater(rooms, whole: false)
    }

    /// Простой, обычный и дорогой ремонт этих комнат — с ценами города и настройками открытого объекта. `whole` false — одна комната.
    /// `hands` — что человек сделает сам, если считают просто площадь; nil — как решено в объекте.
    func repairQuotesLater(_ rooms: [RepairQuote.Room], whole: Bool = true, hands: [String]?? = nil) async -> [RepairQuote] {
        let input = HouseBuildBox(value: (rooms: rooms, options: tierOptions(hands)))
        return await Task.detached(priority: .userInitiated) { HouseBuildBox(value: RepairQuote.tiers(input.value.rooms, options: input.value.options, whole: whole)) }.value.value
    }

    private func quoteLater(_ rooms: [RepairQuote.Room], whole: Bool = true) async -> RepairQuote {
        let input = HouseBuildBox(value: (rooms: rooms, options: studioEstimateOptions()))
        return await Task.detached(priority: .userInitiated) { HouseBuildBox(value: RepairQuote.make(input.value.rooms, options: input.value.options, whole: whole)) }.value.value
    }

    private func quote(_ rooms: [RepairQuote.Room], whole: Bool = true) -> RepairQuote {
        RepairQuote.make(rooms, options: studioEstimateOptions(), whole: whole)
    }

    /// Все комнаты объекта, а у открытых в студии — дизайн прямо из неё: ещё не записанная правка уже в сумме.
    func studioRooms(_ open: [(plan: FloorPlan, proposal: DesignProposal?)]) -> [RepairQuote.Room] {
        let fresh = Dictionary(open.map { ($0.plan.id, RepairQuote.room($0.plan, design: $0.proposal, works: roomWorks(for: $0.plan.id))) }, uniquingKeysWith: { first, _ in first })
        return quoteRooms().map { fresh[$0.plan.id] ?? $0 }
    }

    func objectQuote(_ rooms: [RepairQuote.Room]) -> RepairQuote { quote(rooms) }

    /// «Предложение заказчику» по комнатам — одно и то же из студии и из «Сметы»: без мебели и с ней, если её попросят.
    func roomsProposal(_ quote: RepairQuote, rooms: [RepairQuote.Room], title: String? = nil) -> (result: DocEstimateResult, furnished: DocEstimateResult?) {
        let title = title ?? quote.title(room: quote.whole ? nil : rooms.first?.plan.name.tr), city = priceCity.city
        return (quote.document(title: title, city: city, rooms: rooms),
                quote.goods.lines.isEmpty ? nil : quote.document(title: title, city: city, rooms: rooms, furniture: true))
    }

    /// Город, уровень и состав работ для цены стиля по фото — как у сметы комнаты; свои работы открытого объекта к ней не относятся.
    var styleOptions: StudioEstimate.Options {
        var options = studioEstimateOptions(RepairQuote.turnkey(objectPriceSettings, tier: objectPriceSettings.tier ?? .standard))
        options.ownWorks = []
        return options
    }

    /// От чего зависит сумма по комнатам. Считать — в `.task(id: store.quoteKey)`: на большую квартиру уходят десятки миллисекунд,
    /// при каждой перерисовке этого делать нельзя.
    var quoteKey: Int {
        var hasher = Hasher()
        hasher.combine(activeProjectID)
        // Этаж — это подъём материалов.
        hasher.combine(passport.floor)
        for plan in floorPlans {
            hasher.combine(plan.id)
            // Переименовали «Комнату» в «Санузел» — это уже другая отделка, а отметки правки у названия нет.
            hasher.combine(plan.name)
            hasher.combine(plan.editedAt)
            hasher.combine(plan.netFloorArea)
            hasher.combine(roomWorks(for: plan.id))
            if let design = plan.chosenProposal {
                hasher.combine(design.id)
                hasher.combine(design.roomKind)
                hasher.combine([design.floor, design.walls, design.ceiling])
                hasher.combine(design.furniture)
            }
        }
        hasher.combine(objectPriceSettings)
        hasher.combine(workPriceOverrides)
        hasher.combine(userRegion)
        hasher.combine(RegionPriceFactor.userOverride)
        hasher.combine(priceBook.updatedAt)
        // Цена своей плитки и своей работы в прайсе — тоже в сумме.
        hasher.combine(UserMaterialStore.shared.items)
        hasher.combine(WorksPriceBook.customRates)
        return hasher.finalize()
    }

    /// Забытые работы и всё, от чего они зависят: ничего не поменялось — смету заново не разбираем.
    func keptHints(_ rooms: [(plan: FloorPlan, proposal: DesignProposal?)], estimate: StudioEstimate, in kept: Kept<HintsKey, [EstimateHint]>) -> [EstimateHint] {
        guard activeProjectID != nil else { return [] }
        let key = HintsKey(rooms: rooms.map { Self.hintsHash($0.plan, $0.proposal) }, works: rooms.map { roomWorks(for: $0.plan.id) }, estimate: estimate, settings: objectPriceSettings)
        return kept.value(key) { estimateHints(rooms, estimate: estimate) }
    }

    private static func hintsHash(_ plan: FloorPlan, _ design: DesignProposal?) -> Int {
        var hasher = Hasher()
        hasher.combine(plan.id)
        hasher.combine(plan.name)
        hasher.combine(plan.editedAt)
        hasher.combine(plan.netFloorArea)
        hasher.combine(plan.segments)
        if let design {
            hasher.combine(design.id)
            hasher.combine(design.roomKind)
            hasher.combine([design.floor, design.walls, design.ceiling])
            hasher.combine(design.furniture)
        }
        return hasher.finalize()
    }

    // MARK: Свои работы и окна — одной ценой везде

    /// Свои работы в смете объекта: из «Прайса работ», вписанные руками, материал стены.
    var ownWorks: [ObjectOwnWork] { objectPriceSettings.ownWorks ?? [] }

    /// Добавить свою работу или поправить её; false — нет названия, количества или цены.
    @discardableResult
    func putOwnWork(_ work: ObjectOwnWork) -> Bool {
        var settings = objectPriceSettings
        guard settings.put(work) else { return false }
        objectPriceSettings = settings
        return true
    }

    func removeOwnWork(_ id: UUID) {
        var settings = objectPriceSettings
        settings.removeWork(id)
        objectPriceSettings = settings
    }

    /// «Новая» работа — сразу в «Прайс работ», чтобы не вписывать её в следующий раз. Дальше — `ObjectOwnWork.priced` в смету комнат
    /// или `SmetaWorkspace.addOwn` в готовую. nil — нет названия или цены.
    func addPriceWork(_ title: String, unit: String, price: Double) -> WorkRate? {
        guard let rate = WorksPriceCSV.add(title, unit: unit, price: price) else { return nil }
        objectWillChange.send()
        installPriceHooks()
        return rate
    }

    /// Окно или дверь строками цены — теми же, что в смете: цены города, «Прайс работ» и своя цена по счёту.
    func openingLines(_ segment: PlanSegment) -> (lines: [OpeningPriceLine], source: WorksPriceBook.Source?) {
        let o = studioEstimateOptions()
        return StudioPriceBook.openingLines(for: segment, wallThickness: OpeningTwins.wallThickness(of: segment.id, in: floorPlans) ?? 0,
                                            factor: o.laborFactor, materialsFactor: o.materialsFactor, overrides: o.overrides)
    }

    /// Все окна и двери этих комнат одним списком: общая дверь — один раз, итог — как «Окна» и «Двери» в смете.
    func openingLines(_ plans: [FloorPlan]? = nil) -> [OpeningPriceLine] {
        StudioPriceBook.openingLines(for: plans ?? floorPlans, options: studioEstimateOptions())
    }

    /// «Сохранить в объект»: смета — в «Мои сметы» и в открытый объект; у всей квартиры ещё и какой ремонт и что вошло — в настройки
    /// цен объекта, поэтому «Смета» в студии дальше показывает ту же сумму. `input` — если считали по площади.
    /// Возвращает номер сметы для «Открыть»; не записалась — nil.
    @discardableResult
    func saveRepairQuote(_ quote: RepairQuote, rooms: [RepairQuote.Room], input: RepairQuote.Input? = nil) -> String? {
        var input = input
        // Какой ремонт — всегда из самой суммы, даже если экран передал прошлый выбор.
        input?.tier = quote.tier
        let asked = input?.saved ?? ["rooms": quote.whole ? OwnEstimate.allRooms : rooms.map(\.plan.id.uuidString).joined(separator: ","), "tier": quote.tier.rawValue]
        let title = quote.title(room: quote.whole ? nil : rooms.first?.plan.name.tr)
        let result = quote.document(title: title, city: priceCity.city, rooms: rooms)
        guard let id = DocEstimateCenter.shared.keep(result, .repair, answers: OwnEstimate.answers(asked), object: inObject ? activeProjectID : nil) else { return nil }
        if quote.whole {
            var settings = RepairQuote.turnkey(objectPriceSettings, tier: quote.tier)
            if let input { settings.ownHands = input.hands }
            objectPriceSettings = settings
        }
        if let input { lastInputs[RepairQuote.Input.key] = input.saved }
        return id
    }

    /// Дом посчитан — сразу в «Мои сметы». Открывать `DocEstimateResultView(result: kept.result, saveID: kept.id)`. `house` — номер
    /// обмера, если размеры из него; `previous` — номер сметы, в которой нажали «изменить»: её свои цены и выбор переходят в новую.
    func keepEstimate(_ result: DocEstimateResult, _ form: HouseParams, house: String? = nil, from previous: String? = nil) -> KeptEstimate {
        keepEstimate(result, .house, title: form.savedTitle(result.title), answers: OwnEstimate.answers(form), key: OwnEstimate.answers(form.counted), house: house, from: previous)
    }

    /// То же для навеса, ангара и забора.
    func keepEstimate(_ result: DocEstimateResult, _ form: MetalParams, from previous: String? = nil) -> KeptEstimate {
        keepEstimate(result, .metal, title: form.savedTitle(result.title), answers: OwnEstimate.answers(form), key: OwnEstimate.answers(form.counted), house: nil, from: previous)
    }

    /// Последняя смета по этому обмеру дома — на странице «Дом снаружи»: сумма и «Открыть»; nil — «Посчитать дом».
    func houseEstimate(_ scan: String) -> SavedEstimate? { SavedEstimate.last(ofHouse: scan, in: DocEstimateCenter.shared.saved) }

    /// Чьи цены возьмёт сервер для дома и навеса — до расчёта; строка анкеты — `PriceFacts.freeText`. Нет сети или сервер ещё не умеет
    /// отвечать — nil.
    func housePriceFacts() async -> DocEstimateResult.PriceFacts? {
        guard let base = AIServerConfig.marketURL, var link = URLComponents(url: base.appendingPathComponent("v1/house/prices"), resolvingAgainstBaseURL: false) else { return nil }
        var query = [URLQueryItem(name: "city", value: priceCity.city), URLQueryItem(name: "region", value: priceCity.region)]
        if let lat = userRegion?.latitude, let lon = userRegion?.longitude { query += [URLQueryItem(name: "lat", value: String(lat)), URLQueryItem(name: "lon", value: String(lon))] }
        link.queryItems = query
        guard let url = link.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(DocEstimateResult.PriceFacts.self, from: data)
    }

    /// В «Мои сметы» — всегда, в открытый объект — если это дом (`OwnEstimate.belongs`).
    private func keepEstimate(_ result: DocEstimateResult, _ kind: OwnEstimate, title: String, answers: String, key: String, house: String?, from previous: String?) -> KeptEstimate {
        var result = result
        result.title = title
        // Города нет — сервер считает по Москве и подписывает её: в смете честно остаётся «город не выбран». Подписан другой
        // город — значит, по нему и посчитано: его не прячем.
        if !priceCity.isChosen, RegionPriceFactor.key(result.city) == "москва" { result.city = "" }
        let object = inObject && kind.belongs(toHouse: objectKind == .house) ? activeProjectID : nil
        return KeptEstimate(result: result, id: DocEstimateCenter.shared.keep(result, kind, answers: answers, key: key, object: object, house: house, from: previous))
    }

    /// Куда ведёт «Смета» и какая сумма на плитке. Экрану, который её показывает, нужны `@ObservedObject` на `DocEstimateCenter.shared`
    /// и `ObjectLinks.shared`: сметы меняются там.
    var smetaEntry: SmetaEntry {
        let links = ObjectLinks.shared.links.filter { $0.kind == ObjectLinks.Kind.docEstimate.rawValue }
            .map { SmetaEntry.Link(id: $0.itemID, object: $0.object, addedAt: $0.addedAt) }
        return SmetaEntry.pick(DocEstimateCenter.shared.saved, links: links, object: inObject ? activeProjectID : nil, hasRooms: !floorPlans.isEmpty)
    }

    /// «Ремонт обойдётся от … до …»: у сохранённой сметы — её цены, у комнат — быстрый расчёт; считать нечего — nil. Читает файл
    /// и считает комнаты — звать в `.task`, а не при перерисовке.
    func smetaRange() async -> MoneyRange? {
        switch smetaEntry {
        case .saved(let id, let total):
            guard let sums = DocEstimateCenter.shared.chosen(id)?.result.totals else { return MoneyRange(exact: total) }
            return MoneyRange(low: sums.low.total, typical: sums.typical.total, high: sums.high.total)
        case .rooms: return await objectQuoteLater()?.total
        case .ask: return nil
        }
    }
}

/// Посчитанная и сохранённая смета дома или навеса — для `navigationDestination(item:)`.
struct KeptEstimate: Hashable {
    /// Смета, как её показать: с названием и городом.
    var result: DocEstimateResult
    /// Номер в «Моих сметах»; nil — не записалась (на iPhone нет места): показать можно, сохранить нет.
    var id: String?
}

extension RepairQuote {
    /// Тот же расчёт сметой: открывается, сравнивается и отправляется, как любая другая. Документы — по‑русски, как все файлы смет.
    /// `furniture` — вместе с мебелью дизайна, отдельным последним разделом.
    func document(title: String, city: String, rooms: [Room], furniture: Bool = false) -> DocEstimateResult {
        let missing = furniture ? missingBesideGoods : missing
        var result = (furniture ? furnished : estimate).proposal(title: title, city: city, rooms: rooms.map { (plan: $0.plan, proposal: $0.design) }, spread: true)
        var notes = result.assumptions ?? []
        if isGuessed {
            // Плана ещё нет — ссылаться на него нельзя.
            notes.removeAll { $0.hasPrefix("Размеры помещений") }
            notes.append("Комнаты взяты обычные для такой площади, без замера: по скану или плану будет точнее.")
        }
        notes.append(StudioEstimate.privateNote + ".")
        if city.isEmpty { notes.append("Город не выбран: цены средние по Москве.") }
        if !missing.isEmpty { notes.append("Не вошло: " + missing.map(\.title).joined(separator: ", ") + ".") }
        result.assumptions = notes
        result.prices = .init(city: city, labor: laborFactor)
        return result
    }
}

/// Посчитанное для экрана: держится в `@State` и считается заново, только когда поменялся ключ.
final class Kept<Key: Equatable, Value> {
    private var last: (key: Key, value: Value)?

    func value(_ key: Key, _ make: () -> Value) -> Value {
        if let last, last.key == key { return last.value }
        let value = make()
        last = (key, value)
        return value
    }
}

struct HintsKey: Equatable {
    let rooms: [Int]
    let works: [RoomWorks?]
    let estimate: StudioEstimate
    let settings: ObjectPriceSettings
}
