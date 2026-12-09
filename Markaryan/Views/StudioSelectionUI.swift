import SwiftUI

// MARK: - Выбранный предмет (2D и 3D): тёмное меню над ним и лист «Размер | Вид и материал»

/// Рамка выбранного предмета на экране (глобальные координаты) — над ней хозяин экрана ставит тёмное меню.
/// В 3D её пишет сцена (ProStudioScene.swift, с камерой), в 2D — холст плана. nil — привязаться не к чему.
@MainActor
final class StudioAnchor: ObservableObject {
    static let shared = StudioAnchor()
    @Published var rect: CGRect?
}

/// Связь меню над предметом и листа предмета: открытая вкладка, свёрнут ли лист, «Подобрать товар».
@MainActor
final class StudioObjectBus: ObservableObject {
    enum Tab: String, Hashable { case size, look }
    static let shared = StudioObjectBus()
    @Published var tab: Tab = .size
    /// Лист стянут вниз до строки с названием.
    @Published var collapsed = false
    /// Лист подбора товара (показывает лист предмета).
    @Published var shopOpen = false
}

/// Размеры в единицах «Вид и привязки»: «220 × 95 см», числа полей листа предмета и разбор ввода.
enum StudioSizeText {
    /// Сколько единиц в метре.
    static func scale(_ units: StudioUnits) -> Double { units == .m ? 1 : (units == .mm ? 1000 : 100) }

    static func unit(_ units: StudioUnits) -> String { units.title.tr }

    /// Число без единицы: «220», «2,20», «2200».
    static func number(_ meters: Double, _ units: StudioUnits) -> String {
        guard meters.isFinite else { return "0" }
        if units == .m { return PlanEditor.meters(meters) }
        return String(Int(max(-1_000_000, min(1_000_000, (meters * scale(units)).rounded()))))
    }

    /// «220 × 95 см» в выбранных единицах.
    @MainActor static func pair(_ a: Double, _ b: Double) -> String { pair(a, b, StudioPrefs.shared.units) }

    static func pair(_ a: Double, _ b: Double, _ units: StudioUnits) -> String {
        number(a, units) + " × " + number(b, units) + " " + unit(units)
    }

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

/// Тёмная капсула над выбранным предметом: повернуть на 90°, копия, отразить, удалить и «ещё».
/// Место (над рамкой `StudioAnchor`, внутри экрана) выбирает хозяин экрана.
struct StudioObjectMenu: View {
    @ObservedObject var studio: ProStudioController
    /// «Точные размеры» и «Вид и материал» из «ещё»: развернуть лист предмета (вкладку меню уже выбрало).
    var more: () -> Void
    @ObservedObject private var bus = StudioObjectBus.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Подложка меню: #0F172A.
    static let fill = Color(red: 0.059, green: 0.090, blue: 0.165)

    var body: some View {
        if let item = studio.selectedItem {
            HStack(spacing: 0) {
                action("rotate.right", "Повернуть на 90°") { studio.rotateSelection(degrees: 90) }
                action("plus.square.on.square", "Копия") { studio.duplicateSelection() }
                action("arrow.left.and.right.righttriangle.left.righttriangle.right", "Отразить") { studio.flipSelection() }
                action("trash", "Удалить", tint: Theme.danger) { studio.deleteSelection() }
                Rectangle().fill(Color.white.opacity(0.18)).frame(width: 1, height: 22)
                moreMenu(item)
            }
            .padding(.horizontal, 3)
            .background(Self.fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: Color.black.opacity(0.28), radius: 14, x: 0, y: 8)
            .fixedSize()
        }
    }

    private func action(_ icon: String, _ title: String, tint: Color = .white, _ run: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            withAnimation(reduceMotion ? nil : .snappy) { run() }
        } label: {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.88))
        .accessibilityLabel(Text(LocalizedStringKey(title)))
    }

    private func moreMenu(_ item: DesignFurniture) -> some View {
        Menu {
            Button { open(.size) } label: { Label("Точные размеры", systemImage: "ruler") }
            Button { open(.look) } label: { Label("Вид и материал", systemImage: "paintpalette") }
            let options = Self.replacements(for: item)
            if !options.isEmpty {
                Menu {
                    ForEach(options) { entry in
                        Button(entry.name.tr) { Haptics.tap(); studio.replaceSelection(with: entry) }
                    }
                } label: { Label("Заменить", systemImage: "arrow.triangle.2.circlepath") }
            }
            Button { Haptics.tap(); bus.shopOpen = true } label: {
                Label((item.product == nil ? "Подобрать товар" : "Товар выбран").tr,
                      systemImage: item.product == nil ? "cart.badge.plus" : "checkmark.seal.fill")
            }
            Button { switchView() } label: {
                Label((studio.mode == .plan ? "Показать в 3D" : "На плане").tr, systemImage: studio.mode == .plan ? "cube" : "square.grid.2x2")
            }
        } label: {
            Image(systemName: "chevron.right").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Ещё"))
    }

    private func open(_ tab: StudioObjectBus.Tab) {
        Haptics.tap()
        withAnimation(reduceMotion ? nil : .snappy) {
            bus.tab = tab
            bus.collapsed = false
        }
        more()
    }

    /// «Показать в 3D» — камера к предмету; «На плане» — 2D.
    private func switchView() {
        let animation: Animation? = reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86)
        if studio.mode == .plan {
            withAnimation(animation) { studio.mode = .inside }
            studio.lookAtSelection()
        } else {
            withAnimation(animation) { studio.mode = .plan }
        }
    }

    /// Чем заменить: записи каталога того же вида (шкаф → комод, стеллаж…).
    static func replacements(for item: DesignFurniture) -> [FurnitureCatalog.Entry] {
        Array(FurnitureCatalog.all.filter { $0.kind == item.kind && $0.name != item.name }.prefix(12))
    }
}

// MARK: - Лист предмета

/// Лист выбранного предмета вместо нижней карточки: название, цена в смете и «подобрать товар», «×»;
/// «Размер» — поля в единицах «Вид и привязки» (каждая правка сразу видна и отменяется), «Вид и материал» — цвет
/// и материал. Тянется вниз до строки с названием. Белая подложка со скруглением 26 сверху — своя.
struct StudioObjectSheet: View {
    @ObservedObject var studio: ProStudioController
    /// Лист не выше этого (хозяин экрана: под рельсом справа); что не влезает, прокручивается.
    var maxHeight: CGFloat = .infinity
    var close: () -> Void
    @ObservedObject private var bus = StudioObjectBus.shared
    @ObservedObject private var prefs = StudioPrefs.shared
    @AppStorage("studio.object.keepProportions") private var keep = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Высота шапки с вкладками и содержимого вкладки — для прокрутки, когда лист упирается в `maxHeight`.
    @State private var headHeight: CGFloat = 0
    @State private var tabHeight: CGFloat = 0

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 3)

    /// Место под вкладку: лист без шапки, отступов (8 сверху, 14 снизу) и промежутка 12.
    private var tabRoom: CGFloat { max(120, maxHeight - headHeight - 8 - 14 - 12) }

    var body: some View {
        if let item = studio.selectedItem, let info = studio.selectionInfo {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 12) {
                    header(item, name: info.name, price: info.price)
                    if !bus.collapsed {
                        PillSegmented(selection: $bus.tab,
                                      segments: [PillSegment("Размер", value: StudioObjectBus.Tab.size), PillSegment("Вид и материал", value: StudioObjectBus.Tab.look)],
                                      style: .neutral)
                    }
                }
                .background { Self.heightReader { headHeight = $0 } }
                if !bus.collapsed {
                    if tabHeight > tabRoom + 0.5 {
                        ScrollView { tabContent(item) }
                            .scrollIndicators(.hidden)
                            .scrollDismissesKeyboard(.interactively)
                            .frame(height: tabRoom)
                    } else {
                        tabContent(item)
                    }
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
            .sheet(isPresented: $bus.shopOpen) { shopSheet }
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

    // MARK: Шапка: ручка, название, цена, «×»; потянуть вниз — свернуть до названия

    private func header(_ item: DesignFurniture, name: String, price: Double?) -> some View {
        VStack(spacing: 8) {
            Capsule().fill(Theme.faint.opacity(0.5)).frame(width: 36, height: 5)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { setCollapsed(!bus.collapsed) }
                .accessibilityElement()
                .accessibilityLabel(Text(LocalizedStringKey(bus.collapsed ? "Развернуть" : "Свернуть")))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { setCollapsed(!bus.collapsed) }
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.system(size: 17, weight: .heavy)).tracking(-0.3).foregroundStyle(Theme.ink).lineLimit(1)
                    subtitle(item, price: price)
                    if let issue = issueText {
                        Label(issue, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.danger)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                }
                Spacer(minLength: 8)
                Button { Haptics.tap(); close() } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.inkSecondary)
                        .frame(width: 32, height: 32).background(Theme.panelRaised, in: Circle())
                        .tapArea(6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Закрыть"))
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 12).onEnded { value in
            if value.translation.height > 30 { setCollapsed(true) } else if value.translation.height < -30 { setCollapsed(false) }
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

    private func setCollapsed(_ value: Bool) {
        guard bus.collapsed != value else { return }
        Haptics.selection()
        withAnimation(reduceMotion ? nil : .snappy) { bus.collapsed = value }
    }

    // MARK: «Размер»: ширина, глубина, высота, над полом, поворот, пропорции

    private func sizeGrid(_ item: DesignFurniture) -> some View {
        let units = prefs.units
        let unit = StudioSizeText.unit(units)
        let studio = studio
        let keep = keep
        // Ввод идёт только тому предмету, для которого его начали (выбор мог смениться при открытой клавиатуре).
        let target = studio.selection
        let key = target.map { "\($0.room)-\($0.item)" } ?? ""
        return LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 10) {
            StudioNumberCell(title: "Ширина", unit: unit, value: StudioSizeText.number(item.width, units)) { text in
                guard studio.selection == target, let m = StudioSizeText.meters(text, units) else { return }
                studio.setSelectionSize(width: m, depth: nil, height: nil, keepProportions: keep)
            }
            StudioNumberCell(title: "Глубина", unit: unit, value: StudioSizeText.number(item.depth, units)) { text in
                guard studio.selection == target, let m = StudioSizeText.meters(text, units) else { return }
                studio.setSelectionSize(width: nil, depth: m, height: nil, keepProportions: keep)
            }
            StudioNumberCell(title: "Высота", unit: unit, value: StudioSizeText.number(item.estimatedHeight, units)) { text in
                guard studio.selection == target, let m = StudioSizeText.meters(text, units) else { return }
                studio.setSelectionSize(width: nil, depth: nil, height: m, keepProportions: keep)
            }
            StudioNumberCell(title: "Над полом", unit: unit, value: StudioSizeText.number(item.elevation ?? 0, units)) { text in
                guard studio.selection == target, let m = StudioSizeText.meters(text, units) else { return }
                studio.setSelectionElevation(m)
            }
            StudioNumberCell(title: "Поворот", unit: "°", value: String(Int(FurnitureEditor.normalized(item.rotation).rounded()) % 360)) { text in
                guard studio.selection == target, let degrees = StudioSizeText.parse(text) else { return }
                studio.setSelectionRotation(degrees: degrees)
            }
            keepCell
        }
        // Другой предмет — новые поля: набранный текст и фокус прежнего не переходят к нему.
        .id(key)
    }

    /// «Пропорции: Держать» — ширина, глубина и высота меняются вместе.
    private var keepCell: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Пропорции").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
            Button { Haptics.selection(); keep.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: keep ? "lock.fill" : "lock.open").font(.system(size: 12, weight: .bold))
                    Text("Держать").font(.system(size: 14, weight: .bold)).lineLimit(1).minimumScaleFactor(0.75)
                }
                .foregroundStyle(keep ? Theme.accent : Theme.inkSecondary)
                .frame(maxWidth: .infinity, minHeight: 42)
                .background(keep ? Theme.accentTint : Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Пропорции"))
            .accessibilityAddTraits(keep ? .isSelected : [])
        }
    }

    // MARK: «Подобрать товар»

    @ViewBuilder private var shopSheet: some View {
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

// MARK: - Поле листа: подпись, число и единица

/// Подпись сверху, число и единица в серой плашке. Новое значение — по «Готово» или когда поле отпустили:
/// предмет меняется сразу, это один шаг «Отменить». Неверный ввод — поле возвращает прежнее число.
private struct StudioNumberCell: View {
    let title: String
    let unit: String
    let value: String
    let commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(LocalizedStringKey(title)).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.muted)
                .lineLimit(1).minimumScaleFactor(0.8)
            HStack(spacing: 3) {
                TextField(value, text: $text)
                    .keyboardType(.numbersAndPunctuation)
                    .submitLabel(.done)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .font(.system(size: 16, weight: .bold)).monospacedDigit()
                    .foregroundStyle(Theme.ink)
                    .onSubmit { focused = false }
                    .accessibilityLabel(Text(LocalizedStringKey(title)))
                Text(unit).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted).fixedSize()
            }
            .padding(.horizontal, 10)
            .frame(height: 42)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(focused ? Theme.accent : Color.clear, lineWidth: 1.5))
        }
        .onAppear { text = value }
        .onChange(of: value) { _, fresh in if !focused { text = fresh } }
        .onChange(of: focused) { _, now in
            guard !now else { return }
            let typed = text.trimmingCharacters(in: .whitespaces)
            // Прежнее число сразу; новое придёт из модели, если правка прошла.
            text = value
            if !typed.isEmpty, typed != value { commit(typed) }
        }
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
                        Label("Как в концепции", systemImage: "arrow.uturn.backward")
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
