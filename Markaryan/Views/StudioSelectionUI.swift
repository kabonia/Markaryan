import SwiftUI

// MARK: - Выбранный предмет (2D и 3D): тёмное меню над ним и лист «Размер | Вид и материал»

/// Рамка выбранного предмета на экране (глобальные координаты) — над ней хозяин экрана ставит тёмное меню.
/// В 3D её пишет сцена (ProStudioScene.swift, с камерой), в 2D — холст плана. nil — привязаться не к чему.
@MainActor
final class StudioAnchor: ObservableObject {
    static let shared = StudioAnchor()
    @Published var rect: CGRect?
}

/// Связь меню над предметом и листа предмета: открыт ли лист и на какой вкладке, «Подобрать товар», «Приблизить».
@MainActor
final class StudioObjectBus: ObservableObject {
    enum Tab: String, Hashable { case size, look }
    static let shared = StudioObjectBus()
    @Published var tab: Tab = .size
    /// Лист предмета на экране. Выбор предмета показывает только меню над ним; лист открывают по просьбе —
    /// кнопка «Изменить» в меню, касание подписи «220 × 95 см», голос. «×» и жест вниз закрывают лист,
    /// выбор и меню остаются. Новый выбор (или снятый) сбрасывает его хозяин экрана.
    @Published var sheetOpen = false
    /// Прежнее «лист стянут до названия»: лист теперь просто закрывается (`sheetOpen`). Оставлено для старых вызовов.
    @Published var collapsed = false
    /// Лист подбора товара: его показывает открытый лист предмета, а без листа — меню над предметом.
    @Published var shopOpen = false
    /// «На плане» из меню предмета: число растёт — холст плана может вписать выбранный предмет (если слушает его).
    @Published var frameRequest = 0

    /// Открыть лист предмета на вкладке.
    func open(_ tab: Tab) {
        self.tab = tab
        collapsed = false
        sheetOpen = true
    }
}

/// Размеры в единицах «Вид и привязки»: «220 × 95 см», числа полей листа предмета и разбор ввода.
/// Показ — через `StudioUnits` (один формат на всю студию), здесь — разбор ввода.
enum StudioSizeText {
    /// Сколько единиц в метре.
    static func scale(_ units: StudioUnits) -> Double { units.factor }

    static func unit(_ units: StudioUnits) -> String { units.title.tr }

    /// Число без единицы: «220», «2,20», «2200».
    static func number(_ meters: Double, _ units: StudioUnits) -> String { units.number(meters) }

    /// «220 × 95 см» в выбранных единицах.
    @MainActor static func pair(_ a: Double, _ b: Double) -> String { StudioPrefs.shared.units.pair(a, b) }

    static func pair(_ a: Double, _ b: Double, _ units: StudioUnits) -> String { units.pair(a, b) }

    /// Ввод поля → метры: «220» при см → 2,2; единица в самом тексте («2,2 м», «95 см», «900 мм») важнее выбранной.
    static func meters(_ text: String, _ units: StudioUnits) -> Double? {
        let lower = text.lowercased()
        var factor = Self.scale(units)
        if lower.contains("мм") || lower.contains("mm") { factor = 1000 }
        else if lower.contains("см") || lower.contains("cm") { factor = 100 }
        else if lower.contains("м") || lower.contains("m") { factor = 1 }
        guard let value = parse(text) else { return nil }
        return value / factor
    }

    /// Число из поля: запятая или точка; nil — не число.
    static func parse(_ text: String) -> Double? {
        let clean = String(text.replacingOccurrences(of: ",", with: ".").filter { $0.isNumber || $0 == "." || $0 == "-" })
        guard !clean.isEmpty, let value = Double(clean), value.isFinite else { return nil }
        return value
    }
}

// MARK: - Тёмное меню над предметом

/// Тёмная капсула над выбранным предметом: «Повернуть» (на 90°), «Копия», «Зеркально», «Удалить» и «Изменить» —
/// у каждой кнопки значок и слово под ним. «Изменить» открывает лист предмета: размер, цвет и материал, замена,
/// «К стене», избранное, товар, вид. Место (над рамкой `StudioAnchor`, внутри экрана) выбирает хозяин экрана.
struct StudioObjectMenu: View {
    @ObservedObject var studio: ProStudioController
    /// Вызывается после «Изменить» (лист уже открыт через `StudioObjectBus`).
    var more: () -> Void
    @ObservedObject private var bus = StudioObjectBus.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Подложка меню: #0F172A.
    static let fill = Color(red: 0.059, green: 0.090, blue: 0.165)
    /// Кнопка «Изменить» чуть светлее подложки: белая дымка 8 % поверх неё.
    static let moreFill = Theme.onAccent.opacity(0.08)
    /// «Удалить» на тёмном: красный темы.
    static let dangerOnDark = Theme.danger

    var body: some View {
        if studio.selectedItem != nil {
            HStack(spacing: 2) {
                action("rotate.right", "Повернуть", voice: "Повернуть на 90°") { studio.rotateSelection(degrees: 90) }
                action("plus.square.on.square", "Копия") { studio.duplicateSelection() }
                action("arrow.left.and.right.righttriangle.left.righttriangle.right", "Зеркально") { flip() }
                action("trash", "Удалить", tint: Self.dangerOnDark) { studio.deleteSelection() }
                editButton
            }
            .padding(4)
            .background(Self.fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: Color.black.opacity(0.28), radius: 14, x: 0, y: 8)
            .fixedSize()
            // Товар без открытого листа предмета (например, по голосу) — лист товара прямо из меню.
            .sheet(isPresented: menuShop) { StudioObjectShopSheet(studio: studio) }
        }
    }

    private var menuShop: Binding<Bool> {
        let bus = bus
        return Binding(get: { bus.shopOpen && !bus.sheetOpen }, set: { if !$0 { bus.shopOpen = false } })
    }

    /// Значок и короткое слово под ним, как в меню комнаты; `voice` — подробнее для VoiceOver.
    private func action(_ icon: String, _ title: String, voice: String? = nil, tint: Color = .white, _ run: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            withAnimation(reduceMotion ? nil : .snappy) { run() }
        } label: {
            Self.label(icon, title, tint: tint)
        }
        .buttonStyle(PressScaleStyle(scale: 0.9))
        .accessibilityLabel(Text(LocalizedStringKey(voice ?? title)))
    }

    /// Вид кнопки капсулы: значок 16 pt и подпись 10,5 pt, не меньше 54 × 50 pt.
    private static func label(_ icon: String, _ title: String, tint: Color) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold))
            Text(LocalizedStringKey(title)).font(.system(size: 10.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
        }
        .foregroundStyle(tint)
        .frame(minWidth: 54, minHeight: 50)
        .padding(.horizontal, 1)
        .contentShape(Rectangle())
    }

    /// «Изменить»: лист предмета на вкладке «Размер» (там же «Вид и материал» и остальные действия).
    private var editButton: some View {
        Button { open(.size) } label: {
            Self.label("slider.horizontal.3", "Изменить", tint: .white)
                .background(Self.moreFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.9))
        .accessibilityLabel(Text("Изменить"))
        .accessibilityHint(Text("Размер, цвет и материал, замена на похожий"))
    }

    /// «Зеркально» на плане почти не видно — короткий тост говорит, что вышло.
    private func flip() {
        studio.flipSelection()
        studio.toast = (studio.selectedItem?.mirrored == true ? "Отражено" : "Как было").tr
    }

    private func open(_ tab: StudioObjectBus.Tab) {
        Haptics.tap()
        withAnimation(reduceMotion ? nil : .snappy) { bus.open(tab) }
        more()
    }

    // MARK: Замена

    /// Чем заменить: записи каталога того же вида; похожие по площади — первыми.
    static func replacements(for item: DesignFurniture) -> [FurnitureCatalog.Entry] {
        let area = max(0.0001, item.width * item.depth)
        let same = FurnitureCatalog.all.filter { $0.kind == item.kind && $0.name != item.name }
        let sorted = same.sorted { abs(log(max(0.0001, $0.width * $0.depth) / area)) < abs(log(max(0.0001, $1.width * $1.depth) / area)) }
        return Array(sorted.prefix(12))
    }

    /// Подпись строки замены: «≈ 54 900 ₽ · 220 × 95 см» (без цены — только размер).
    static func detail(_ entry: FurnitureCatalog.Entry, units: StudioUnits) -> String {
        let size = units.pair(entry.width, entry.depth)
        let price = StudioPriceBook.furniture(entry.item)
        return price > 0 ? "≈ " + StudioMoney.full(price) + " · " + size : size
    }
}

// MARK: - Действия с выбранным предметом

/// Замена, «К стене», избранное, «Показать в 3D / На плане», «Приблизить» — кнопки листа предмета.
@MainActor
enum StudioObjectActions {
    /// Заменить на похожий из каталога; поставленное заменой — тоже «Недавние».
    static func replace(_ studio: ProStudioController, with entry: FurnitureCatalog.Entry, animation: Animation?) {
        Haptics.tap()
        withAnimation(animation) { studio.replaceSelection(with: entry) }
        StudioCatalogMemory.shared.noteUsed(entry.name)
    }

    static func toggleFavourite(_ studio: ProStudioController, _ item: DesignFurniture) {
        let on = StudioCatalogMemory.shared.toggleFavourite(item.name)
        Haptics.success()
        studio.toast = String(format: on ? "«%@» — в избранном".tr : "«%@» — убрано из избранного".tr, item.name.tr)
    }

    /// «Показать в 3D» — камера к предмету; «На плане» — 2D, предмет вписан в экран.
    static func switchView(_ studio: ProStudioController, reduceMotion: Bool) {
        Haptics.tap()
        let animation: Animation? = reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86)
        if studio.mode == .plan {
            withAnimation(animation) { studio.mode = .inside }
            studio.lookAtSelection()
        } else {
            withAnimation(animation) { studio.mode = .plan }
            StudioObjectBus.shared.frameRequest += 1
        }
    }

    /// «Приблизить»: камера 3D подлетает к предмету.
    static func zoom(_ studio: ProStudioController) {
        Haptics.tap()
        studio.lookAtSelection()
    }

    /// Предмет спиной к ближайшей стене, вплотную к ней (как при перетаскивании к стене); nil — стены рядом нет
    /// или предмет не ставится к стене (ковёр, потолочный свет).
    static func wallAligned(_ studio: ProStudioController) -> DesignFurniture? {
        guard let s = studio.selection, studio.rooms.indices.contains(s.room),
              studio.rooms[s.room].furniture.indices.contains(s.item) else { return nil }
        let item = studio.rooms[s.room].furniture[s.item]
        guard !item.isCeiling, !item.isFlat else { return nil }
        let walls = PlanWalls.numbered(studio.rooms[s.room].plan)
        let centre = PlanPoint(x: item.x, y: item.y)
        var best: (side: WallSide, along: Double, offset: Double)?
        for side in walls where side.length >= PlanWalls.minimumLength {
            let projected = side.project(centre)
            guard projected.along > -0.05, projected.along < side.length + 0.05, projected.offset > -0.05 else { continue }
            if best == nil || projected.offset < best!.offset { best = (side, projected.along, projected.offset) }
        }
        guard let best else { return nil }
        var turned = item
        turned.rotation = best.side.itemRotation
        let along = min(max(best.along, 0), best.side.length)
        let target = best.side.point(along, offset: turned.depth / 2 + LayoutRules.wallGap)
        return FurnitureEditor.move(turned, to: target, walls: walls, snap: true)
    }

    /// «К стене»: уже стоит так же (с точностью до миллиметра и десятой градуса) — лишний шаг «Отменить» не нужен.
    static func alignToWall(_ studio: ProStudioController, animation: Animation?) {
        guard let s = studio.selection, let aligned = wallAligned(studio), let item = studio.selectedItem else { return }
        let turn = abs(FurnitureEditor.normalized(aligned.rotation - item.rotation + 180) - 180)
        guard abs(aligned.x - item.x) > 0.001 || abs(aligned.y - item.y) > 0.001 || turn > 0.1 else {
            studio.toast = "Уже у стены".tr
            return
        }
        Haptics.success()
        withAnimation(animation) { studio.replaceFurniture(room: s.room, item: s.item, with: aligned) }
    }
}

// MARK: - Лист предмета

/// Лист выбранного предмета вместо нижней карточки — только когда открыт (`StudioObjectBus.sheetOpen`):
/// название, цена в смете и «подобрать товар», «×»; «Размер» — поля в единицах «Вид и привязки» с −/+ (каждая правка
/// сразу видна и отменяется), «Вид и материал» — цвет и материал. «×» или жест вниз закрывают лист, выбор остаётся.
/// Набранное в поле не теряется: оно уходит в модель, даже если лист закрыли или выбрали другое.
struct StudioObjectSheet: View {
    @ObservedObject var studio: ProStudioController
    /// Лист не выше этого (хозяин экрана: под рельсом справа); что не влезает, прокручивается.
    var maxHeight: CGFloat = .infinity
    /// Прежнее «снять выбор» по «×»: больше не вызывается — «×» закрывает только лист (выбор и меню остаются).
    var close: (() -> Void)? = nil
    @ObservedObject private var bus = StudioObjectBus.shared
    @ObservedObject private var prefs = StudioPrefs.shared
    @ObservedObject private var memory = StudioCatalogMemory.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Высота шапки с вкладками и содержимого вкладки — для прокрутки, когда лист упирается в `maxHeight`.
    @State private var headHeight: CGFloat = 0
    @State private var tabHeight: CGFloat = 0

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 3)

    /// Место под вкладку: лист без шапки, отступов (8 сверху, 14 снизу) и промежутка 12.
    private var tabRoom: CGFloat { max(120, maxHeight - headHeight - 8 - 14 - 12) }

    var body: some View {
        if bus.sheetOpen, let item = studio.selectedItem, let info = studio.selectionInfo {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    header(item, name: info.name, price: info.price)
                    PillSegmented(selection: $bus.tab,
                                  segments: [PillSegment("Размер", value: StudioObjectBus.Tab.size), PillSegment("Вид и материал", value: StudioObjectBus.Tab.look)],
                                  style: .neutral)
                    actionChips(item)
                }
                .background { Self.heightReader { headHeight = $0 } }
                if tabHeight > tabRoom + 0.5 {
                    ScrollView { tabContent(item) }
                        .scrollIndicators(.hidden)
                        .scrollDismissesKeyboard(.interactively)
                        .frame(height: tabRoom)
                } else {
                    tabContent(item)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 14)
            .frame(maxWidth: sizeClass == .regular ? 560 : .infinity, alignment: .leading)
            .background {
                UnevenRoundedRectangle(topLeadingRadius: 26, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 26, style: .continuous)
                    .fill(Theme.panel)
                    .shadow(color: Theme.raisedShadow, radius: 20, x: 0, y: -4)
                    .ignoresSafeArea(edges: .bottom)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .sheet(isPresented: $bus.shopOpen) { StudioObjectShopSheet(studio: studio) }
        }
    }

    /// Вкладка листа; её высота меряется (лист выше места — вкладка прокручивается).
    @ViewBuilder private func tabContent(_ item: DesignFurniture) -> some View {
        Group {
            if bus.tab == .size {
                sizeGrid(item)
            } else {
                StudioObjectLook(studio: studio, item: item)
            }
        }
        .background { Self.heightReader { tabHeight = $0 } }
    }

    private static func heightReader(_ report: @escaping (CGFloat) -> Void) -> some View {
        GeometryReader { box in
            Color.clear
                .onAppear { report(box.size.height) }
                .onChange(of: box.size.height) { _, height in report(height) }
        }
    }

    /// Замечание проверки расстановки к выбранному предмету (узкий проход, закрыта дверь…), переведено.
    private var issueText: String? {
        guard let s = studio.selection else { return nil }
        return studio.issues[s.room]?.first(where: { $0.items.contains(s.item) })?.message.tr
    }

    // MARK: Шапка: ручка, название, цена, «×»; потянуть вниз — закрыть лист

    private func header(_ item: DesignFurniture, name: String, price: Double?) -> some View {
        VStack(spacing: 8) {
            Capsule().fill(Theme.faint.opacity(0.5)).frame(width: 40, height: 5)
                .frame(maxWidth: .infinity, minHeight: 14)
                .contentShape(Rectangle())
                .onTapGesture { closeSheet() }
                .accessibilityElement()
                .accessibilityLabel(Text("Скрыть"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { closeSheet() }
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.system(size: 17, weight: .heavy)).tracking(-0.3).foregroundStyle(Theme.ink)
                        .lineLimit(2).minimumScaleFactor(0.8)
                        .fixedSize(horizontal: false, vertical: true)
                    subtitle(item, price: price)
                    if let issue = issueText {
                        Label(issue, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.danger)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                }
                Spacer(minLength: 8)
                Button { closeSheet() } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.inkSecondary)
                        .frame(width: 36, height: 36).background(Theme.panelRaised, in: Circle())
                        .tapArea(4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Закрыть"))
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 12).onEnded { value in
            if value.translation.height > 60 { closeSheet() }
        })
    }

    /// «в смете: 64 900 ₽ · подобрать товар» (у предмета с товаром — «товар выбран»).
    private func subtitle(_ item: DesignFurniture, price: Double?) -> some View {
        HStack(spacing: 5) {
            if let price {
                Text(String(format: "в смете: %@".tr, StudioMoney.full(price))).foregroundStyle(Theme.muted).monospacedDigit()
                Text(verbatim: "·").foregroundStyle(Theme.faint)
            }
            Button { Haptics.tap(); bus.shopOpen = true } label: {
                Text((item.product == nil ? "подобрать товар" : "товар выбран").tr).foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)
        }
        .font(.system(size: 13, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    // MARK: Действия с предметом: подписанные кнопки под вкладками

    /// «Заменить», «К стене», «Подобрать товар», «На пол», «В избранное», «Показать в 3D» / «На плане», «Приблизить» —
    /// видны сразу, с переносом на вторую строку.
    private func actionChips(_ item: DesignFurniture) -> some View {
        let studio = studio
        let animation: Animation? = reduceMotion ? nil : .snappy
        let options = StudioObjectMenu.replacements(for: item)
        let canAlign = StudioObjectActions.wallAligned(studio) != nil
        let inPlan = studio.mode == .plan
        return ChipFlow(spacing: 8) {
            if !options.isEmpty {
                Menu {
                    ForEach(options) { entry in
                        Button { StudioObjectActions.replace(studio, with: entry, animation: animation) } label: {
                            Text(entry.name.tr)
                            Text(StudioObjectMenu.detail(entry, units: prefs.units))
                        }
                    }
                } label: {
                    StudioObjectChipLabel(icon: "arrow.triangle.2.circlepath", title: "Заменить", menu: true)
                }
                .accessibilityLabel(Text("Заменить на похожий"))
            }
            if canAlign {
                chip("arrow.up.to.line", "К стене", voice: "Поставить вплотную к стене") {
                    StudioObjectActions.alignToWall(studio, animation: animation)
                }
            }
            chip(item.product == nil ? "cart.badge.plus" : "checkmark.seal.fill",
                 item.product == nil ? "Подобрать товар" : "Товар выбран", on: item.product != nil) {
                Haptics.tap()
                bus.shopOpen = true
            }
            // Поднятый предмет (полка, зеркало) — одним касанием обратно на пол; точная высота — поле «Над полом».
            if (item.elevation ?? 0) > 0.001, !item.isCeiling, !item.isFlat {
                chip("arrow.down.to.line", "На пол", voice: "Опустить на пол") {
                    Haptics.selection()
                    studio.setSelectionElevation(0)
                }
            }
            favouriteChip(item)
            chip(inPlan ? "cube" : "square.grid.2x2", inPlan ? "Показать в 3D" : "На плане") {
                StudioObjectActions.switchView(studio, reduceMotion: reduceMotion)
            }
            if !inPlan {
                chip("plus.magnifyingglass", "Приблизить") { StudioObjectActions.zoom(studio) }
            }
        }
    }

    /// «В избранное» — только у предметов каталога; в избранном — подсвечено, касание убирает.
    @ViewBuilder private func favouriteChip(_ item: DesignFurniture) -> some View {
        if StudioCatalogMemory.entry(item.name) != nil {
            let starred = memory.isFavourite(item.name)
            chip(starred ? "star.fill" : "star", starred ? "В избранном" : "В избранное", on: starred,
                 voice: starred ? "Убрать из избранного" : "В избранное") {
                StudioObjectActions.toggleFavourite(studio, item)
            }
        }
    }

    /// Кнопка ряда действий. `title` и `voice` — русские ключи.
    private func chip(_ icon: String, _ title: String, on: Bool = false, voice: String? = nil, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            StudioObjectChipLabel(icon: icon, title: title, on: on)
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .accessibilityLabel(Text(LocalizedStringKey(voice ?? title)))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// «×», ручка, жест вниз: сначала поле отпускает фокус (набранное уходит в модель, пока выбор тот же), потом лист закрывается.
    private func closeSheet() {
        Haptics.tap()
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let bus = bus
        let animation: Animation? = reduceMotion ? nil : .snappy
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            withAnimation(animation) { bus.sheetOpen = false }
        }
    }

    // MARK: «Размер»: ширина, глубина, высота, над полом, поворот, пропорции

    private func sizeGrid(_ item: DesignFurniture) -> some View {
        let units = prefs.units
        let unit = StudioSizeText.unit(units)
        let studio = studio
        let keep = prefs.keepProportions
        // Ввод идёт только тому предмету, для которого его начали (выбор мог смениться при открытой клавиатуре).
        let target = studio.selection
        let name = item.name
        let key = target.map { "\($0.room)-\($0.item)" } ?? ""
        // Шаг −/+: 1 см (в мм — 1 мм); удержание — по 5 шагов.
        let step = units == .mm ? 0.001 : 0.01
        func edit(_ body: @escaping (DesignFurniture) -> Void) {
            Self.apply(studio, to: target, name: name) {
                guard let current = studio.selectedItem else { return }
                body(current)
            }
        }
        func stepped(_ value: Double, _ steps: Int) -> Double { ((value / step).rounded() + Double(steps)) * step }
        return LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 10) {
            StudioNumberCell(title: "Ширина", unit: unit, value: units.number(item.width), commit: { text in
                guard let m = StudioSizeText.meters(text, units) else { return }
                edit { _ in studio.setSelectionSize(width: m, depth: nil, height: nil, keepProportions: keep) }
            }, nudge: { steps in
                edit { current in studio.setSelectionSize(width: stepped(current.width, steps), depth: nil, height: nil, keepProportions: keep) }
            })
            StudioNumberCell(title: "Глубина", unit: unit, value: units.number(item.depth), commit: { text in
                guard let m = StudioSizeText.meters(text, units) else { return }
                edit { _ in studio.setSelectionSize(width: nil, depth: m, height: nil, keepProportions: keep) }
            }, nudge: { steps in
                edit { current in studio.setSelectionSize(width: nil, depth: stepped(current.depth, steps), height: nil, keepProportions: keep) }
            })
            StudioNumberCell(title: "Высота", unit: unit, value: units.number(item.estimatedHeight), commit: { text in
                guard let m = StudioSizeText.meters(text, units) else { return }
                edit { _ in studio.setSelectionSize(width: nil, depth: nil, height: m, keepProportions: keep) }
            }, nudge: { steps in
                edit { current in studio.setSelectionSize(width: nil, depth: nil, height: stepped(current.estimatedHeight, steps), keepProportions: keep) }
            })
            StudioNumberCell(title: "Над полом", unit: unit, value: units.number(item.elevation ?? 0), commit: { text in
                guard let m = StudioSizeText.meters(text, units) else { return }
                edit { _ in studio.setSelectionElevation(m) }
            }, nudge: { steps in
                edit { current in studio.setSelectionElevation(max(0, stepped(current.elevation ?? 0, steps))) }
            })
            StudioNumberCell(title: "Поворот", unit: "°", value: String(Int(FurnitureEditor.normalized(item.rotation).rounded()) % 360), commit: { text in
                guard let degrees = StudioSizeText.parse(text) else { return }
                edit { _ in studio.setSelectionRotation(degrees: degrees) }
            }, nudge: { steps in
                // Поворот — по 15°, удержание — по 75°; ровно на сетке 15°.
                edit { current in
                    let turns = (FurnitureEditor.normalized(current.rotation) / 15).rounded() + Double(steps)
                    studio.setSelectionRotation(degrees: FurnitureEditor.normalized(turns * 15))
                }
            })
            keepCell
        }
        // Другой предмет — новые поля: набранный текст прежнего уходит прежнему (`apply`), фокус не переходит.
        .id(key)
    }

    /// Правка тому предмету, для которого её начали. Выбор мог смениться (касание пустого места, другой предмет) —
    /// тогда он на миг возвращается к этому предмету и сразу восстанавливается: набранное не теряется.
    /// Предмета на месте уже нет (удалён, другой на его номере) — правка не применяется.
    @MainActor static func apply(_ studio: ProStudioController, to target: ProStudioController.Selection?, name: String, _ body: () -> Void) {
        guard let target, studio.rooms.indices.contains(target.room),
              studio.rooms[target.room].furniture.indices.contains(target.item),
              studio.rooms[target.room].furniture[target.item].name == name else { return }
        if studio.selection == target { body(); return }
        let current = studio.selection
        studio.selection = target
        body()
        studio.selection = current
    }

    /// «Пропорции: Вместе / По отдельности» — ширина, глубина и высота меняются вместе или по отдельности.
    private var keepCell: some View {
        let keep = prefs.keepProportions
        let word = keep ? "Вместе" : "По отдельности"
        return VStack(alignment: .leading, spacing: 4) {
            Text("Пропорции").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
            Button { Haptics.selection(); prefs.keepProportions.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: keep ? "lock.fill" : "lock.open").font(.system(size: 12, weight: .bold))
                    Text(LocalizedStringKey(word)).font(.system(size: 14, weight: .bold)).lineLimit(1).minimumScaleFactor(0.75)
                }
                .foregroundStyle(keep ? Theme.accentDeep : Theme.inkSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(keep ? Theme.accentTint : Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(keep ? Theme.accent : Color.clear, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Пропорции"))
            .accessibilityValue(Text(LocalizedStringKey(word)))
            .accessibilityAddTraits(keep ? .isSelected : [])
            .accessibilityHint(Text("Ширина, глубина и высота меняются вместе или каждая отдельно"))
        }
    }
}

/// Вид кнопки ряда действий листа предмета: значок и слово в капсуле 34 pt (касание — 44 pt);
/// включённое (товар выбран, в избранном) — на мятной подложке, у меню — стрелка вниз.
private struct StudioObjectChipLabel: View {
    let icon: String
    /// Русский ключ.
    let title: String
    var on = false
    var menu = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 12, weight: .bold))
            Text(title.tr).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            if menu {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted)
            }
        }
        .foregroundStyle(on ? Theme.accentDeep : Theme.ink)
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(on ? Theme.accentTint : Theme.panelRaised, in: Capsule())
        .contentShape(Capsule())
        .tapArea(5, .vertical)
    }
}

// MARK: - «Подобрать товар»

/// Лист товара для выбранного предмета: маркетплейсы, магазины рядом, «встанет ли». Показывает лист предмета или меню.
struct StudioObjectShopSheet: View {
    @ObservedObject var studio: ProStudioController

    var body: some View {
        if let s = studio.selection, studio.rooms.indices.contains(s.room), studio.rooms[s.room].furniture.indices.contains(s.item) {
            let room = studio.rooms[s.room]
            let before = room.furniture[s.item]
            FurnitureShopSheet(item: shopBinding(s, fallback: before), roomName: room.plan.name, roomKind: room.proposal?.roomKind,
                               context: FurnitureFitContext(plan: room.plan, furniture: room.furniture, index: s.item)) { after in
                studio.toast = Self.shopToast(before: before, after: after)
            }
        }
    }

    /// Правка из листа товара — как правка на плане: один шаг «Отменить», сохранение, 3D и смета.
    private func shopBinding(_ s: ProStudioController.Selection, fallback: DesignFurniture) -> Binding<DesignFurniture> {
        let studio = studio
        return Binding(get: {
            guard studio.rooms.indices.contains(s.room), studio.rooms[s.room].furniture.indices.contains(s.item) else { return fallback }
            return studio.rooms[s.room].furniture[s.item]
        }, set: { value in
            studio.replaceFurniture(room: s.room, item: s.item, with: value)
        })
    }

    /// Что сделал лист товара: выбрал товар, убрал выбор или только подставил размеры и фото.
    private static func shopToast(before: DesignFurniture, after: DesignFurniture) -> String {
        if let product = after.product, product != before.product { return String(format: "Товар выбран: %@".tr, product.title) }
        if after.product == nil, before.product != nil { return "Выбор товара убран".tr }
        return "Сохранено".tr
    }
}

// MARK: - Поле листа: подпись и единица, −, число, +

/// Подпись и единица сверху, ниже — «−  220  +» в серой плашке. Новое число — по «Готово», когда поле отпустили
/// или когда поле ушло с экрана (закрыли лист, выбрали другое): предмет меняется сразу, это один шаг «Отменить».
/// −/+ — шаг без клавиатуры (удержание — быстрее); неверный ввод — поле возвращает прежнее число.
private struct StudioNumberCell: View {
    let title: String
    let unit: String
    let value: String
    let commit: (String) -> Void
    /// Шагов вперёд (+) или назад (−).
    let nudge: (Int) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(LocalizedStringKey(title)).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 2)
                Text(unit).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faint).fixedSize()
                    .accessibilityHidden(true)
            }
            HStack(spacing: 0) {
                StudioStepButton(symbol: "minus", label: String(format: "Уменьшить: %@".tr, title.tr)) { steps in step(-steps) }
                TextField(value, text: $text)
                    .keyboardType(.numbersAndPunctuation)
                    .submitLabel(.done)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.center)
                    .focused($focused)
                    .font(.system(size: 15, weight: .bold)).monospacedDigit()
                    .foregroundStyle(Theme.ink)
                    .onSubmit { focused = false }
                    .accessibilityLabel(Text(LocalizedStringKey(title)))
                    .accessibilityValue(Text(value + " " + unit))
                StudioStepButton(symbol: "plus", label: String(format: "Увеличить: %@".tr, title.tr)) { steps in step(steps) }
            }
            .frame(height: 44)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(focused ? Theme.accent : Color.clear, lineWidth: 1.5))
        }
        .onAppear { text = value }
        .onChange(of: value) { _, fresh in if !focused { text = fresh } }
        .onChange(of: focused) { _, now in if !now { flush() } }
        // Лист закрыли или выбрали другое, пока поле было в фокусе: набранное всё равно уходит в модель.
        .onDisappear { flush() }
    }

    /// Набранное — в модель (один раз); в поле — прежнее число, новое придёт из модели, если правка прошла.
    private func flush() {
        let typed = text.trimmingCharacters(in: .whitespaces)
        text = value
        if !typed.isEmpty, typed != value { commit(typed) }
    }

    /// −/+: сначала набранное (если поле в фокусе), потом шаг от нового числа.
    private func step(_ steps: Int) {
        if focused {
            flush()
            focused = false
        }
        nudge(steps)
    }
}

/// Кнопка −/+ поля: касание — один шаг, удержание — повтор по 5 шагов, пока палец на кнопке.
private struct StudioStepButton: View {
    let symbol: String
    let label: String
    let step: @MainActor (Int) -> Void
    @State private var pressed = false
    @State private var repeater: Task<Void, Never>?

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(Theme.inkSecondary)
            .frame(width: 36, height: 44)
            .contentShape(Rectangle())
            .opacity(pressed ? 0.4 : 1)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in start() }
                .onEnded { _ in stop() })
            .onDisappear { stop() }
            .accessibilityElement()
            .accessibilityLabel(Text(label))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { step(1) }
    }

    private func start() {
        guard !pressed else { return }
        pressed = true
        Haptics.selection()
        step(1)
        let step = step
        repeater = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            while !Task.isCancelled {
                step(5)
                Haptics.selection()
                try? await Task.sleep(nanoseconds: 160_000_000)
            }
        }
    }

    private func stop() {
        pressed = false
        repeater?.cancel()
        repeater = nil
    }
}

// MARK: - «Вид и материал»: цвет и материал предмета (как в прежнем инспекторе)

private struct StudioObjectLook: View {
    @ObservedObject var studio: ProStudioController
    let item: DesignFurniture

    private static let swatchColumns = [GridItem(.adaptive(minimum: 40, maximum: 52), spacing: 8)]
    private static let materialColumns = [GridItem(.adaptive(minimum: 104), spacing: 8)]

    var body: some View {
        if item.asset != nil {
            // Своя модель из файла рисуется своими текстурами — цвет и материал ей не задать.
            Label("Своя 3D‑модель: цвет и материал — из файла", systemImage: "cube.transparent")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.muted)
                .padding(.vertical, 6)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Цвет").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.muted)
                LazyVGrid(columns: Self.swatchColumns, alignment: .leading, spacing: 8) {
                    ForEach(FurnitureEditorView.colors, id: \.0) { hex, name in swatch(hex, name) }
                }
                Text("Материал").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.muted)
                LazyVGrid(columns: Self.materialColumns, alignment: .leading, spacing: 8) {
                    ForEach(FurnitureMaterialCatalog.all) { material in chip(material) }
                }
                if item.color != nil || item.material != nil {
                    Button {
                        Haptics.tap()
                        studio.batch {
                            studio.colorSelected(nil)
                            studio.materialSelected(nil)
                        }
                    } label: {
                        Label("Вернуть исходный вид", systemImage: "arrow.uturn.backward")
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accent)
                            .padding(.horizontal, 12).frame(height: 34)
                            .background(Theme.accentTint, in: Capsule())
                    }
                    .buttonStyle(.pressScale)
                }
            }
        }
    }

    private func swatch(_ hex: String, _ name: String) -> some View {
        let on = item.color?.lowercased() == hex.lowercased()
        return Button { Haptics.selection(); studio.colorSelected(hex) } label: {
            Circle().fill(Color(hex: hex) ?? .gray).frame(width: 32, height: 32)
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))
                .padding(3)
                .overlay(Circle().strokeBorder(on ? Theme.accent : Color.clear, lineWidth: 2))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(name.tr))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func chip(_ material: FurnitureMaterial) -> some View {
        let on = item.material == material.id
        return Button { Haptics.selection(); studio.materialSelected(on ? nil : material.id) } label: {
            HStack(spacing: 6) {
                Circle().fill(Color(hex: material.hex) ?? .gray).frame(width: 16, height: 16)
                    .overlay(Circle().strokeBorder(on ? Color.white.opacity(0.6) : Theme.hairline, lineWidth: 1))
                Text(material.name.tr).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(on ? Color.white : Theme.ink)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .background(on ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.panelRaised), in: Capsule())
        }
        .buttonStyle(.pressScale)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Тёмное меню комнаты

/// Тёмная капсула над подписью комнаты (второе касание подписи или удержание на комнате): переименовать, отделка,
/// размеры стен, удалить. Место выбирает хозяин экрана; `close` — убрать меню.
struct StudioRoomMenu: View {
    @ObservedObject var studio: ProStudioController
    let room: Int
    let close: () -> Void
    @State private var renaming = false
    @State private var name = ""
    @State private var confirmDelete = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(studio: ProStudioController, room: Int, close: @escaping () -> Void) {
        self.studio = studio
        self.room = room
        self.close = close
    }

    var body: some View {
        if studio.rooms.indices.contains(room) {
            let plan = studio.rooms[room].plan
            HStack(spacing: 2) {
                item("pencil", "Переименовать") {
                    name = plan.name.tr
                    renaming = true
                }
                item("paintbrush.fill", "Отделка") { openFinish() }
                item("ruler", "Размеры") { openWalls() }
                if studio.rooms.count > 1 {
                    item("trash", "Удалить", tint: StudioObjectMenu.dangerOnDark) { confirmDelete = true }
                }
            }
            .padding(4)
            .background(StudioObjectMenu.fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: Theme.ink.opacity(0.28), radius: 14, x: 0, y: 8)
            .fixedSize()
            .alert("Переименовать комнату", isPresented: $renaming) {
                TextField("Название", text: $name)
                Button("Готово") { rename(from: plan.name) }
                Button("Отмена", role: .cancel) {}
            }
            .confirmationDialog(Text(String(format: "Удалить «%@»?".tr, plan.name.tr)), isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Удалить комнату", role: .destructive) { delete() }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Мебель и отделка комнаты удалятся вместе с ней. Это можно отменить.")
            }
        }
    }

    /// Кнопка капсулы: значок и короткая подпись под ним, не меньше 44 pt.
    private func item(_ icon: String, _ title: String, tint: Color = Theme.onAccent, _ run: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); run() } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold))
                Text(LocalizedStringKey(title)).font(.system(size: 10.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(tint)
            .frame(minWidth: 64, minHeight: 50)
            .padding(.horizontal, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.9))
    }

    private func rename(from old: String) {
        let fresh = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fresh.isEmpty, fresh != old, fresh != old.tr else { close(); return }
        Haptics.success()
        studio.renameRoom(at: room, to: fresh)
        close()
    }

    /// «Отделка»: комната в фокусе, вкладка «Отделка» нижнего листа.
    private func openFinish() {
        studio.focus = room
        studio.openRequest = "sheet-finish"
        close()
    }

    /// «Размеры»: план, инструмент «Стены» у этой комнаты — касание стены даёт её длину.
    private func openWalls() {
        let animation: Animation? = reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86)
        studio.focus = room
        withAnimation(animation) {
            if studio.mode != .plan { studio.mode = .plan }
            studio.planTool = .walls
        }
        close()
    }

    private func delete() {
        let name = studio.rooms.indices.contains(room) ? studio.rooms[room].plan.name.tr : ""
        if studio.deleteRoom(at: room) {
            Haptics.success()
            // Как в листе «Комнаты»: что удалено — видно, вернуть — «Отменить».
            studio.toast = String(format: "Комната «%@» удалена".tr, name)
        } else {
            Haptics.warning()
            studio.toast = "Это единственная комната — её не убрать".tr
        }
        close()
    }
}
