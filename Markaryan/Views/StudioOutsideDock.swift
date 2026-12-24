import SwiftUI

// MARK: - Студия «Снаружи»: фасад, кровля, окна, участок и солнце — содержимое нижнего листа
// Следит за самим домом: выбранный цвет, расставленные предметы и счётчики меняются сразу.

struct StudioOutsideDock: View {
    @ObservedObject var studio: ProStudioController
    @ObservedObject var twin: TwinSceneController
    /// 3D‑модель для участка из «Файлов».
    let fromFile: () -> Void

    var body: some View {
        switch studio.outTool {
        case .facade: facade
        case .roof: roof
        case .windows: windows
        case .fence, .yard: yard
        case .sun: sun
        }
    }

    // MARK: Дом

    @ViewBuilder private var facade: some View {
        header("Фасад", String(format: "площадь %@ м²".tr, ProStudioController.metres(twin.twin.wallGross, digits: 0)))
        colors(TwinLook.wallColors, on: twin.look.wallColor) { twin.look.wallColor = $0 }
        chips(TwinFacade.allCases.map { ($0.id, Self.short($0), twin.look.facade == $0) }) { index in twin.look.facade = TwinFacade.allCases[index] }
        note("Видно на доме сразу")
    }

    @ViewBuilder private var roof: some View {
        header("Кровля", String(format: "%@ м²".tr, ProStudioController.metres(twin.twin.roofArea, digits: 0)))
        colors(TwinLook.roofColors, on: twin.look.roofColor) { twin.look.roofColor = $0 }
        chips(TwinCovering.allCases.map { ($0.id, Self.short($0), twin.look.covering == $0) }) { index in twin.look.covering = TwinCovering.allCases[index] }
        note("Видно на доме сразу")
    }

    @ViewBuilder private var windows: some View {
        header("Окна", String(format: "%lld шт.".tr, twin.twin.openings.filter { !$0.isDoor }.count))
        colors(TwinLook.frameColors, on: twin.look.frameColor) { twin.look.frameColor = $0 }
        note("Цвет рам — на всех окнах дома")
    }

    // MARK: Участок: поставить, передвинуть, убрать

    @ViewBuilder private var yard: some View {
        header("Участок", twin.userObjects.isEmpty ? nil : String(format: "добавлено %lld".tr, twin.userObjects.count))
        if twin.movingObject != nil { moving }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
            ForEach(TwinSceneController.plotKinds, id: \.kind) { item in
                tile(item.title, icon: item.icon) { twin.addUserObject(item.kind) }
            }
            tile("Из файла", icon: "doc.badge.plus", action: fromFile)
        }
        if !twin.userObjects.isEmpty {
            Text("Стоит на участке").maketFont(17, .semibold).foregroundStyle(Theme.ink).padding(.top, 4)
            VStack(spacing: 0) {
                ForEach(twin.userObjects) { object in placed(object, last: object.id == twin.userObjects.last?.id) }
            }
            .padding(.horizontal, 14)
            .softCard()
        }
        let fences = twin.twin.surroundingObjects.filter { $0.kind == "fence" }
        if !fences.isEmpty {
            // Забор, который попал в съёмку дома.
            let hidden = fences.allSatisfy { twin.state(of: $0.id).hidden }
            Toggle(isOn: Binding(get: { !hidden }, set: { on in for fence in fences { twin.setHidden(fence.id, !on) } })) {
                Text("Забор со съёмки").maketFont(17, .semibold).foregroundStyle(Theme.ink)
            }
            .padding(.horizontal, 14).frame(minHeight: 56)
            .softCard()
        }
    }

    private func placed(_ object: TwinObject, last: Bool) -> some View {
        let info = TwinSceneController.plotKinds.first { $0.kind == object.kind }
        let own = object.asset.flatMap { ImportedModels.meta($0)?.name }
        let name = own ?? (info?.title ?? "Своя модель").tr
        let moves = twin.movingObject == object.id
        return HStack(spacing: 10) {
            Image(systemName: info?.icon ?? "cube").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.inkSecondary)
                .frame(width: 26).accessibilityHidden(true)
            Text(name).maketFont(16, .semibold).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button { Haptics.tap(); twin.movingObject = moves ? nil : object.id } label: {
                Text(moves ? "Готово" : "Передвинуть").maketFont(15, .semibold, relativeTo: .subheadline)
                    .padding(.horizontal, 12).frame(minHeight: 44)
                    .maketChoice(moves)
            }
            .buttonStyle(.pressScale)
            Button { remove(object, name: name) } label: {
                Image(systemName: "trash").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.danger)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(String(format: "Убрать: %@".tr, name)))
        }
        .frame(minHeight: 56)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
    }

    /// Убирается сразу, а «Отменить» ставит предмет на прежнее место — как на странице дома.
    private func remove(_ object: TwinObject, name: String) {
        let twin = twin, state = twin.objectStates[object.id]
        Haptics.warning()
        twin.removeUserObject(object.id)
        UndoCenter.shared.offer(String(format: "Убрали: %@".tr, name)) { twin.restoreUserObject(object, state: state) }
    }

    private var moving: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.draw.fill").foregroundStyle(Theme.accent).accessibilityHidden(true)
            Text("Ведите пальцем по земле — предмет едет следом").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Готово") { twin.movingObject = nil }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
        }
        .padding(12)
        .softCard()
    }

    // MARK: Солнце

    @ViewBuilder private var sun: some View {
        header("Солнце", "21 июня".tr)
        StudioLightCard(hour: $studio.sunHour, range: 6...21, title: "Время суток")
            .padding(.horizontal, 14).padding(.vertical, 12)
            .softCard()
        note("Как падает свет на участок утром, днём и вечером")
    }

    // MARK: Кусочки

    private func header(_ title: String, _ detail: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.tr).maketFont(20, .semibold, relativeTo: .title3).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            if let detail { Text(detail).maketFont(15, .medium, relativeTo: .subheadline).foregroundStyle(Theme.muted).monospacedDigit() }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text.tr).maketFont(15, .regular, relativeTo: .subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    /// Цвета с подписями: «Графит» понятнее одного кружка.
    private func colors(_ list: [(String, UIColor)], on selected: Int, pick: @escaping (Int) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 4) {
                ForEach(Array(list.enumerated()), id: \.offset) { index, item in
                    let on = index == selected
                    Button { Haptics.selection(); pick(index) } label: {
                        VStack(spacing: 6) {
                            Circle().fill(Color(uiColor: item.1)).frame(width: 40, height: 40)
                                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))
                                .padding(4)
                                .overlay(Circle().strokeBorder(on ? Theme.fill : Color.clear, lineWidth: 3))
                            Text(item.0.tr).maketFont(13, on ? .bold : .medium, relativeTo: .footnote).foregroundStyle(on ? Theme.ink : Theme.muted)
                                .multilineTextAlignment(.center).lineLimit(2)
                        }
                        .frame(width: 82)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.horizontal, -16)
    }

    private func chips(_ items: [(id: String, title: String, on: Bool)], pick: @escaping (Int) -> Void) -> some View {
        ChipFlow(spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                Button { Haptics.selection(); pick(index) } label: {
                    Text(item.title.tr).maketFont(15, .semibold, relativeTo: .subheadline)
                        .padding(.horizontal, 14).frame(minHeight: 44)
                        .maketChoice(item.on)
                }
                .buttonStyle(.pressScale)
                .accessibilityAddTraits(item.on ? .isSelected : [])
            }
        }
    }

    private func tile(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium)).frame(height: 24)
                Text(title.tr).maketFont(13, .semibold, relativeTo: .footnote).lineLimit(2).multilineTextAlignment(.center)
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 76)
            .quietPlate(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.pressScale)
    }

    private static func short(_ facade: TwinFacade) -> String {
        switch facade {
        case .siding: return "Сайдинг"
        case .plaster: return "Штукатурка"
        case .brick: return "Кирпич"
        case .blockhouse: return "Блок‑хаус"
        }
    }

    private static func short(_ covering: TwinCovering) -> String {
        switch covering {
        case .metaltile: return "Металлочерепица"
        case .profroof: return "Профнастил"
        case .seam: return "Фальцевая"
        case .softroof: return "Мягкая черепица"
        }
    }
}
