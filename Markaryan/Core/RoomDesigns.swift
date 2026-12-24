import Foundation

// MARK: - Дизайн комнаты: варианты списком, сравнение двух, какие картинки готовы
// Чистый Foundation (Tests/Room). Выбранный вариант хранит сама комната (`FloorPlan.chosenProposal`); здесь — как показать.
// Строки — русские ключи каталога, `.tr` — в экранах.

// MARK: Варианты

/// Вариант дизайна в списке: номер — по порядку создания, от выбора он не зависит.
struct DesignVariant: Identifiable {
    /// С единицы: «Вариант 1» — самый первый.
    let number: Int
    let proposal: DesignProposal
    /// Этот вариант выбран — его берут прогулка, картинки, студия, чертежи и смета.
    let chosen: Bool
    /// Чем вариант отличается с первого взгляда: стиль, а у одинаковых стилей — название дизайна.
    let caption: String
    var id: UUID { proposal.id }
}

extension DesignProposal {
    /// Вариант собрал сам iPhone — подпись «Простой вариант, бесплатно». У вариантов ИИ, сделанных ранней версией, модель
    /// тоже не записана, поэтому смотрим и на описание: встроенный дизайнер начинает его одинаково.
    var isSimple: Bool { designModel == nil && summary.hasPrefix(OfflineDesigner.summaryStart) }
    /// За вариант платили: его сделал ИИ — и записано, какой.
    var isPaid: Bool { designModel != nil }
}

extension FloorPlan {
    /// Варианты комнаты, новые первыми. Порядок и номера — по дате создания: выбрали другой — карточки не прыгают.
    var designVariants: [DesignVariant] {
        let ordered = proposals.sorted { a, b in
            a.createdAt == b.createdAt ? a.id.uuidString < b.id.uuidString : a.createdAt < b.createdAt
        }
        let chosen = chosenProposal?.id
        func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        var sameStyle: [String: Int] = [:]
        for item in ordered { sameStyle[clean(item.style).lowercased(), default: 0] += 1 }
        return ordered.enumerated().map { index, item in
            let style = clean(item.style), title = clean(item.title)
            let unique = !style.isEmpty && sameStyle[style.lowercased()] == 1
            return DesignVariant(number: index + 1, proposal: item, chosen: item.id == chosen,
                                 caption: unique || title.isEmpty ? style : title)
        }.reversed()
    }

    /// Выбранный вариант с его номером: «Гостиная, вариант 2».
    var chosenVariant: DesignVariant? { designVariants.first(where: \.chosen) }

    /// Отпечаток того, как комната выглядит сейчас: правка стен, выбор другого варианта и правка мебели его меняют.
    /// Для имён картинок в кэше — иначе после выбора варианта показывается снимок прежнего.
    var lookStamp: String {
        func seconds(_ date: Date?) -> Int { Int((date ?? .distantPast).timeIntervalSince1970.rounded()) }
        let design = chosenProposal.map { "\($0.id.uuidString.prefix(8))-\(seconds($0.editedAt))-\($0.furniture.count)" } ?? "none"
        return "\(id.uuidString)-\(seconds(editedAt ?? createdAt))-\(design)"
    }
}

// MARK: Тип комнаты

extension FloorPlan {
    /// «Тип комнаты»: от него нормы, материалы и черновые работы. Тип у вариантов дизайна главнее названия (`RoomKind.detect`),
    /// поэтому меняются оба. Название — свободное среди комнат `rooms`: «Спальня», «Спальня 2». Тип уже такой — всё как было.
    func retyped(_ kind: RoomKind, among rooms: [FloorPlan], at date: Date = Date()) -> FloorPlan {
        guard RoomKind.keyword(name) != kind || RoomKind.detect(plan: self, proposal: chosenProposal) != kind else { return kept(as: kind) }
        let taken = Set(rooms.filter { $0.id != id }.map { $0.name.lowercased() })
        var free = kind.purposeTitle, number = 2
        while taken.contains(free.lowercased()) {
            free = "\(kind.purposeTitle) \(number)"
            number += 1
        }
        var out = kept(as: kind)
        out.name = free
        out.editedAt = date
        return out
    }

    /// «Переименовать»: название, какое написал человек, и тип, который он выбрал (nil — не выбирал). `editedAt` меняет
    /// только новый тип — с ним другие нормы и материалы; от названия готовые рендеры не устаревают.
    func renamed(_ name: String, kind: RoomKind?, at date: Date = Date()) -> FloorPlan {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let before = chosenProposal == nil ? RoomKind.fromScan(self) : RoomKind.detect(plan: self, proposal: chosenProposal)
        var out = kind.map { kept(as: $0) } ?? self
        if let kind, kind != before { out.editedAt = date }
        if !clean.isEmpty { out.name = clean }
        return out
    }

    /// Тип — у комнаты и у всех её вариантов: они не должны спорить. Название не трогаем.
    private func kept(as kind: RoomKind) -> FloorPlan {
        var out = self
        out.kind = kind.rawValue
        out.proposals = proposals.map { proposal in
            guard proposal.roomKind != kind.rawValue || proposal.roomPurpose != kind.purposeTitle else { return proposal }
            var retyped = proposal
            retyped.roomKind = kind.rawValue
            retyped.roomPurpose = kind.purposeTitle
            return retyped
        }
        return out
    }
}

// MARK: Правки сходятся, оплаченный дизайн остаётся

extension FloorPlan {
    /// Комната, которую сохраняет редактор со своей копией (студия, правка плана), — и то, что пришло в хранилище, пока её
    /// правили: новый вариант от ИИ и новые рендеры. Правки — из копии. Порядок вариантов, то есть какой выбран, — из
    /// хранилища: его меняет «Выбрать» (`AppStore.chooseDesign`), копия о нём может не знать. `arrived` — варианты, которые
    /// положил ИИ: в копии их нет просто потому, что её взяли раньше; остальные, которых в копии нет, убрал сам редактор.
    func keepingArrived(in stored: FloorPlan, arrived: Set<UUID>) -> FloorPlan {
        let mine = Dictionary(proposals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let known = Set(stored.proposals.map(\.id))
        var out = self
        out.proposals = stored.proposals.compactMap { proposal -> DesignProposal? in
            guard var kept = mine[proposal.id] else { return arrived.contains(proposal.id) ? proposal : nil }
            if let fresh = proposal.presentation, fresh.createdAt > (kept.presentation?.createdAt ?? .distantPast) { kept.presentation = fresh }
            return kept
        } + proposals.filter { !known.contains($0.id) }
        return out
    }
}

// MARK: Сравнить

/// «Сравнить»: чем один вариант отличается от другого — строки «слева и справа» и мебель, которая есть только в одном.
struct DesignComparison: Equatable {
    enum Value: Equatable {
        case text(String)
        case count(Int)
        /// «от и до», ₽.
        case money(low: Double, high: Double)
        case none
    }

    struct Row: Identifiable, Equatable {
        /// «style», «floor», «walls», «ceiling», «furniture», «price».
        let id: String
        /// Русский ключ: «Стиль», «Пол»…
        let title: String
        let left: Value
        let right: Value
        var same: Bool { left == right }
    }

    /// Предмет, которого в другом варианте нет (или меньше).
    struct Extra: Identifiable, Equatable {
        let name: String
        let count: Int
        var id: String { name }
    }

    let rows: [Row]
    let onlyLeft: [Extra]
    let onlyRight: [Extra]
    /// Различий нет совсем (копия варианта).
    var isSame: Bool { rows.allSatisfy(\.same) && onlyLeft.isEmpty && onlyRight.isEmpty }

    /// `price` — во сколько обойдётся вариант, ₽ (смета комнаты); nil — берём бюджет из самого дизайна.
    static func make(_ left: DesignProposal, _ right: DesignProposal,
                     price: ((DesignProposal) -> (low: Double, high: Double)?)? = nil) -> DesignComparison {
        func text(_ value: String) -> Value {
            let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? .none : .text(clean)
        }
        func finish(_ finish: DesignFinish) -> Value { text(finish.material.isEmpty ? finish.details : finish.material) }
        func cost(_ proposal: DesignProposal) -> Value {
            let found = price?(proposal) ?? (proposal.budgetMax > 0 ? (low: proposal.budgetMin, high: proposal.budgetMax) : nil)
            return found.map { .money(low: $0.low, high: $0.high) } ?? .none
        }
        let a = furniture(left), b = furniture(right)
        let all = [
            Row(id: "style", title: "Стиль", left: text(left.style), right: text(right.style)),
            Row(id: "floor", title: "Пол", left: finish(left.floor), right: finish(right.floor)),
            Row(id: "walls", title: "Стены", left: finish(left.walls), right: finish(right.walls)),
            Row(id: "ceiling", title: "Потолок", left: finish(left.ceiling), right: finish(right.ceiling)),
            Row(id: "furniture", title: "Мебель, предметов", left: .count(a.count), right: .count(b.count)),
            Row(id: "price", title: "Сколько стоит", left: cost(left), right: cost(right)),
        ]
        return DesignComparison(rows: all.filter { $0.left != .none || $0.right != .none },
                                onlyLeft: extras(a, against: b), onlyRight: extras(b, against: a))
    }

    /// Мебель, которую видно и покупают: без скрытой подсветки и мелочей на стенах.
    private static func furniture(_ proposal: DesignProposal) -> [DesignFurniture] {
        proposal.furniture.filter { !["hiddenlight", "accessory"].contains($0.model) }
    }

    /// Предметы, которых в `list` больше, чем в `other`: сравниваем по виду («диван» — это диван, как бы его ни назвал ИИ),
    /// показываем название из своего варианта. Крупное — первым.
    private static func extras(_ list: [DesignFurniture], against other: [DesignFurniture]) -> [Extra] {
        var matched: [String: Int] = [:]
        for item in other { matched[item.model, default: 0] += 1 }
        var order: [String] = []
        var counts: [String: Int] = [:]
        // Пары ищем с мелких: против трёх стульев из «три стула и кресло» лишним остаётся кресло — то, что заметно.
        for item in list.sorted(by: { $0.width * $0.depth < $1.width * $1.depth }) {
            if let same = matched[item.model], same > 0 { matched[item.model] = same - 1; continue }
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            if counts[name] == nil { order.append(name) }
            counts[name, default: 0] += 1
        }
        return order.reversed().map { Extra(name: $0, count: counts[$0] ?? 1) }
    }
}

// MARK: Картинки варианта

/// Какие картинки (рендеры) выбранного варианта готовы: «Готово 2 фото из 4», каких ракурсов не хватает, не устарели ли.
struct RoomRenders: Equatable {
    /// Сколько рендеров вышло (кадры, где вместо рендера показан вид из 3D, — в `exact`).
    var ready = 0
    /// Сколько ракурсов заказывали.
    var planned = 0
    /// Сколько кадров — точный вид из 3D: ИИ нарисовал неточно.
    var exact = 0
    /// Номера ракурсов, картинок которых нет совсем.
    var absent: [Int] = []
    /// Что рисовать, если дорисовывать: каких нет совсем и те, что ИИ нарисовал неточно.
    var missing: [Int] = []
    /// Комнату или мебель поправили после картинок: рисовать заново все.
    var outdated = false
    /// Рендеры сделаны, но на этом iPhone их нет: они у соавтора объекта или их удалили в «Моих файлах».
    var elsewhere = false

    /// Есть что показать.
    var hasPictures: Bool { ready + exact > 0 }
    var isComplete: Bool { ready > 0 && missing.isEmpty && !outdated }
    /// Каких‑то картинок нет — их можно дорисовать, не трогая готовые.
    var isPartial: Bool { hasPictures && !absent.isEmpty && !outdated }

    init() {}

    /// `proposal` — другой вариант вместо выбранного. `exists` — лежит ли картинка на этом iPhone: запись о рендерах есть у
    /// обоих соавторов, а сами файлы — только там, где их делали.
    init(plan: FloorPlan, proposal: DesignProposal? = nil, exists: (SavedPresentation, SavedPresentation.Picture) -> Bool = { _, _ in true }) {
        guard let proposal = proposal ?? plan.chosenProposal, let saved = proposal.presentation else { return }
        let pictures = saved.pictures.enumerated().filter { exists(saved, $0.element) }.map { (shot: $0.element.shot ?? $0.offset, exact: $0.element.isExact) }
        guard !pictures.isEmpty else { elsewhere = !saved.pictures.isEmpty; return }
        exact = pictures.filter(\.exact).count
        ready = pictures.count - exact
        planned = max(saved.shots ?? 0, saved.pictures.count)
        // Прежние версии номеров ракурсов не хранили: какого не хватает, уже не узнать.
        if let shots = saved.shots, shots > 0 {
            let present = Set(pictures.map(\.shot)), drawn = Set(pictures.filter { !$0.exact }.map(\.shot))
            absent = (0..<shots).filter { !present.contains($0) }
            missing = (0..<shots).filter { !drawn.contains($0) }
        }
        if let edited = [plan.editedAt, proposal.editedAt].compactMap({ $0 }).max() { outdated = saved.createdAt < edited }
    }
}

extension SavedPresentation.Picture {
    /// Подпись под картинкой — только ракурс: «Вид от входа». У картинок прежних версий к ракурсу приклеены имя программы
    /// и пометка («Вид от входа · фотореализм (gpt‑image‑2)») — отрезаем на любом языке, на котором их сохранили.
    var caption: String {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let cut = clean.range(of: " · ") else { return clean }
        let head = clean[..<cut.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return head.isEmpty ? clean : head
    }

    /// Точный вид из 3D вместо рендера — и по отметке, и по подписи прежних версий.
    var isExact: Bool {
        if exact == true { return true }
        guard let cut = title.range(of: " · ") else { return false }
        let tail = title[cut.upperBound...].lowercased()
        return !["фотореализм", "photoreal", "fotorrealista", "照片级"].contains { tail.contains($0) } && tail.contains("3d")
    }
}

// MARK: Отделка словами

extension DesignFinish {
    /// Название цвета вместо кода «#E9E4DC»: «светло‑серый». Русский ключ; nil — цвет не задан или это уже слово.
    var colorTitle: String? { RoomColor.title(color) }

    /// Цвет, если ИИ прислал его словом, а не кодом.
    var colorWord: String? {
        let clean = color.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty || RoomColor.isCode(clean) ? nil : clean
    }
}

/// Цвет по коду — обычным словом. Подбор — тот же, что у поиска мебели (`FurnitureShop.colorName`).
enum RoomColor {
    static func isCode(_ text: String) -> Bool {
        let digits = text.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespacesAndNewlines))
        return digits.count == 6 && UInt32(digits, radix: 16) != nil
    }

    /// Русский ключ с «ё»: в запросах магазинам её нет, а на экране — есть.
    static func title(_ code: String) -> String? {
        guard isCode(code), let name = FurnitureShop.colorName(hex: code)?.ru else { return nil }
        let spelled = ["черный": "чёрный", "желтый": "жёлтый", "зеленый": "зелёный", "серо-зеленый": "серо‑зелёный",
                       "светло-серый": "светло‑серый", "дуб": "светлое дерево", "орех": "тёмное дерево"]
        return spelled[name] ?? name
    }
}

// MARK: Вкладка «Дизайн»

/// Полоска выбора на вкладке «Дизайн»: комнаты объекта, последней — «Вся квартира».
enum DesignTab {
    enum Choice: Hashable {
        case room(UUID)
        /// «Вся квартира»: все комнаты объекта, и снятые по одной тоже.
        case whole

        /// Как запомнить выбор до следующего раза.
        var key: String {
            switch self {
            case .room(let id): return "room:" + id.uuidString
            case .whole: return "whole"
            }
        }
    }

    /// Комнаты по порядку; «Вся квартира» — если их хотя бы две.
    static func choices(_ plans: [FloorPlan]) -> [Choice] {
        plans.map { .room($0.id) } + (plans.count > 1 ? [.whole] : [])
    }

    /// Что показать крупно: то, что смотрели в прошлый раз, а его уже нет (или открыли другой объект) — комнату, где
    /// работали последней. nil — комнат нет.
    static func chosen(saved: String, plans: [FloorPlan]) -> Choice? {
        if let known = choices(plans).first(where: { $0.key == saved }) { return known }
        guard let last = plans.map({ touched($0) }).max() else { return nil }
        // Квартиру сняли или завели разом: последняя комната ничем не лучше других — начинаем с гостиной.
        let recent = plans.filter { last.timeIntervalSince(touched($0)) < 60 }
        return (recent.first { RoomKind.keyword($0.name) == .living } ?? (recent.count > 2 ? recent.first : recent.last)).map { .room($0.id) }
    }

    private static func touched(_ plan: FloorPlan) -> Date {
        ([plan.createdAt, plan.editedAt] + plan.proposals.flatMap { [$0.createdAt, $0.editedAt] }).compactMap { $0 }.max() ?? plan.createdAt
    }
}
