import SwiftUI

// Тип объекта на экранах: выбор в листе «Новый объект», значок на карточках, секция паспорта,
// чип «Это квартира или дом?» при неуверенном распознавании. Модель — Core/ProjectKind.swift.

extension ProjectKind {
    /// Цвет объёмной плитки.
    var palette: IconPalette {
        switch self {
        case .apartment: .blue
        case .house: .green
        case .premises: .violet
        }
    }
}

extension ProjectWorkspace {
    /// Тип объекта (у старых сохранений до миграции — дом, как было до типов).
    var kind: ProjectKind { passport.kind ?? .house }
}

/// Три плитки в ряд: Квартира · Дом · Помещение. Ничего не выбрано — тип распознается сам.
/// `hint` (по названию и адресу) подсвечивает плитку пунктиром, но не выбирает.
struct ObjectKindPicker: View {
    @Binding var selection: ProjectKind?
    var hint: ProjectKind? = nil

    var body: some View {
        HStack(spacing: 10) {
            ForEach(ProjectKind.allCases) { kind in
                ObjectKindTile(kind: kind, selected: selection == kind, hinted: selection == nil && hint == kind) {
                    Haptics.selection()
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        selection = selection == kind ? nil : kind
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct ObjectKindTile: View {
    let kind: ProjectKind
    let selected: Bool
    let hinted: Bool
    let action: () -> Void

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous) }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                GradientIconTile(kind.symbolFill, palette: kind.palette, size: 44, selected: selected)
                Text(kind.title.tr)
                    .font(.cardTitleSmall)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(kind.pickerSubtitle.tr)
                    .font(.captionSmall)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 132)
            .padding(.horizontal, 6)
            .background(shape.fill(selected ? Theme.accentTint : Theme.panelRaised))
            .overlay(shape.strokeBorder(selected ? Theme.accent : Color.clear, lineWidth: 2))
            .overlay(shape.strokeBorder(hinted ? Theme.accent.opacity(0.7) : Color.clear, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            .contentShape(shape)
        }
        .buttonStyle(.pressScale)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// «Этаж» — необязательно: 0 — не указан.
struct FloorStepperRow: View {
    @Binding var floor: Int
    var title = "Этаж"

    var body: some View {
        Stepper(value: $floor, in: 0...99) {
            HStack {
                Text(title.tr).foregroundStyle(Theme.ink)
                Spacer()
                Text(floor == 0 ? "не указан".tr : "\(floor)")
                    .foregroundStyle(floor == 0 ? Theme.muted : Theme.ink)
                    .monospacedDigit()
            }
        }
    }
}

/// Капсула «Квартира» / «Дом» / «Помещение» на карточках объекта.
struct ObjectKindBadge: View {
    let kind: ProjectKind
    var onDark = false

    var body: some View {
        Label(kind.title.tr, systemImage: kind.symbol)
            .font(.footnote.weight(.heavy))
            .foregroundStyle(onDark ? Color.white : Theme.inkSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(MaketPlate().fill(onDark ? Color.white.opacity(0.18) : Theme.panelRaised))
            .lineLimit(1)
            .fixedSize()
            .accessibilityLabel(Text("Тип объекта: \(kind.title.tr)"))
    }
}

/// Паспорт объекта → «Тип объекта»: Квартира/Дом/Помещение, этаж, этажность и вид из окон.
struct ObjectKindPassportSection: View {
    @EnvironmentObject private var store: AppStore

    private var kindBinding: Binding<ProjectKind> {
        Binding(get: { store.objectKind }, set: { store.setObjectKind($0, source: .user) })
    }
    private var floorBinding: Binding<Int> {
        Binding(get: { store.passport.floor ?? 0 }, set: { store.passport.floor = $0 == 0 ? nil : $0 })
    }
    private var floorsBinding: Binding<Int> {
        Binding(get: { store.passport.floorsInBuilding ?? 0 }, set: { store.passport.floorsInBuilding = $0 == 0 ? nil : $0 })
    }
    private var outlookBinding: Binding<WindowOutlook?> {
        Binding(get: { store.passport.outlook }, set: { store.passport.outlook = $0 })
    }

    var body: some View {
        Section {
            Picker("Тип объекта", selection: kindBinding) {
                ForEach(ProjectKind.allCases) { kind in Text(kind.title.tr).tag(kind) }
            }
            .pickerStyle(.segmented)
            if store.objectKind.inBuilding {
                FloorStepperRow(floor: floorBinding)
                FloorStepperRow(floor: floorsBinding, title: "Этажей в доме")
                Picker("Вид из окон", selection: outlookBinding) {
                    Text("Авто").tag(WindowOutlook?.none)
                    ForEach(WindowOutlook.allCases) { outlook in Text(outlook.title.tr).tag(WindowOutlook?.some(outlook)) }
                }
            }
        } header: {
            Text("Тип объекта")
        } footer: {
            footer
        }
    }

    @ViewBuilder private var footer: some View {
        let setting = store.objectSetting
        VStack(alignment: .leading, spacing: 4) {
            if setting.kind.inBuilding {
                if store.passport.outlook == nil {
                    Text("Авто — по этажу: \(setting.resolvedOutlook.title.tr.lowercased())")
                }
                Text("В прогулке и рендерах — вид из окна с вашего этажа, без участка и фасада.")
            } else {
                Text("В прогулке и рендерах — улица, фасад, кровля и участок.")
            }
            if store.passport.kindSource == .detected {
                let reasons = store.kindGuess.reasons.map(\.tr).joined(separator: ", ")
                if !reasons.isEmpty { Text("Определили автоматически: \(reasons)") }
            }
        }
        .foregroundStyle(Theme.muted)
    }
}

/// «Это квартира или дом?» — один раз, когда тип распознан неуверенно; или тост «Похоже, это дом — …»,
/// когда распознался заново. Ответ запоминается навсегда.
struct ObjectKindAskChip: View {
    @EnvironmentObject private var store: AppStore
    /// Показ засчитан (один раз за жизнь экрана).
    @State private var counted = false
    @State private var changing = false

    var body: some View {
        Group {
            if let notice = store.kindNotice, store.inObject, !changing {
                noticeCard(notice)
            } else if store.shouldAskKind || changing {
                askCard(store.kindGuess)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: store.shouldAskKind)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: store.kindNotice)
    }

    private func askCard(_ guess: ProjectKindGuess) -> some View {
        // Уверенность средняя — спрашиваем «Похоже, это дом. Верно?»; низкая — «Квартира или дом?».
        let leaning = guess.confidence >= 0.45 && !changing
        return VStack(alignment: .leading, spacing: 12) {
            askHeader(guess.kind, leaning: leaning)
            ScrollView(.horizontal, showsIndicators: false) {
                askChips(guess.kind, leaning: leaning)
            }
            .scrollClipDisabled()
        }
        .padding(16)
        .softCard()
        .transition(.move(edge: .top).combined(with: .opacity))
        .onDisappear {
            // Ушёл без ответа — засчитать показ (ответ или крестик уже выключили вопрос — тогда ничего).
            guard !counted else { return }
            counted = true
            store.noteKindAskShown()
        }
    }

    private func askHeader(_ kind: ProjectKind, leaning: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            GradientIconTile(leaning ? kind.symbolFill : "questionmark", palette: leaning ? kind.palette : .blue, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(leaning ? Self.question(kind).tr : "Это квартира или дом?".tr)
                    .font(.cardTitle)
                    .foregroundStyle(Theme.ink)
                Text("От этого зависит прогулка: вид из окна с этажа или улица, фасад и участок")
                    .font(.captionMedium)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            closeButton
        }
    }

    private var closeButton: some View {
        Button {
            Haptics.tap()
            changing = false
            store.dismissKindAsk()
        } label: {
            Image(systemName: "xmark")
                .font(.footnote.weight(.bold))
                .foregroundStyle(Theme.muted)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Больше не спрашивать"))
        .padding(.top, -10)
        .padding(.trailing, -10)
    }

    @ViewBuilder private func askChips(_ kind: ProjectKind, leaning: Bool) -> some View {
        let other = Self.otherAnswer(kind)
        HStack(spacing: 8) {
            if leaning {
                GlassChip("Да", icon: "checkmark", palette: kind.palette) { answer(kind) }
                GlassChip(other.title, icon: other.kind.symbol) { answer(other.kind) }
                GlassChip("Другое", icon: "ellipsis") { withAnimation { changing = true } }
            } else {
                ForEach(ProjectKind.allCases) { item in
                    GlassChip(item.title, icon: item.symbol, palette: item.palette) { answer(item) }
                }
            }
        }
    }

    private static func question(_ kind: ProjectKind) -> String {
        switch kind {
        case .apartment: "Похоже, это квартира. Верно?"
        case .house: "Похоже, это дом. Верно?"
        case .premises: "Похоже, это помещение. Верно?"
        }
    }

    /// «Нет, квартира» / «Нет, дом».
    private static func otherAnswer(_ kind: ProjectKind) -> (title: String, kind: ProjectKind) {
        kind == .house ? ("Нет, квартира", .apartment) : ("Нет, дом", .house)
    }

    private func answer(_ kind: ProjectKind) {
        Haptics.success()
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            changing = false
            store.setObjectKind(kind, source: .user)
        }
        let done = kind.hasExterior ? "Готово — в прогулке улица, фасад и участок" : "Готово — в прогулке вид из окна"
        store.kindNotice = done
        let appStore = store
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if appStore.kindNotice == done { withAnimation { appStore.kindNotice = nil } }
        }
    }

    private func noticeCard(_ notice: String) -> some View {
        HStack(spacing: 12) {
            GradientIconTile(store.objectKind.symbolFill, palette: store.objectKind.palette, size: 36)
            Text(notice.tr)
                .font(.captionMedium)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Изменить") {
                Haptics.tap()
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                    changing = true
                    store.kindNotice = nil
                }
            }
            .font(.captionMedium.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .frame(minHeight: 44)
            Button {
                store.kindNotice = nil
            } label: {
                Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted).frame(width: 36, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Закрыть"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .softCard()
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// Секция «Что это?» листа «Новый объект»: плитки типа и этаж (для квартиры и помещения).
struct ObjectKindFormSection: View {
    @Binding var kind: ProjectKind?
    @Binding var floor: Int
    var hint: ProjectKind? = nil

    var body: some View {
        Section {
            ObjectKindPicker(selection: $kind, hint: hint)
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            if (kind ?? hint)?.inBuilding == true {
                FloorStepperRow(floor: $floor)
            }
        } header: {
            Text("Что это?")
        } footer: {
            Text(kind == nil ? "Не выбрали — определим сами по адресу и скану. Поменять можно в паспорте объекта." : "От типа зависит прогулка и рендеры: у квартиры — вид из окна с этажа, у дома — улица и фасад.")
        }
    }
}

#if DEBUG
/// Кадры типа объекта: «new» — лист «Новый объект», «passport» — паспорт квартиры на 7 этаже,
/// «ask» — объект с неуверенным типом (чип «Это квартира или дом?»), «objects» — объекты трёх типов.
struct ProjectKindDemoRoute: View {
    @EnvironmentObject private var store: AppStore
    let state: String
    @State private var ready = false
    @State private var name = "Квартира на Лесной"
    @State private var address = "ул. Лесная, д. 8, кв. 41"
    @State private var kind: ProjectKind? = .apartment
    @State private var floor = 7

    var body: some View {
        Group {
            if state == "new" {
                NavigationStack { newProjectForm }
            } else if ready && state == "passport" {
                NavigationStack { ObjectPassportView() }
            } else if ready {
                NavigationStack { ProjectsTabView() }
            } else {
                Color.clear
            }
        }
        .onAppear { setUp() }
    }

    private var newProjectForm: some View {
        Form {
            Section("Новый объект") {
                TextField("Например: Квартира на Ленина", text: $name)
                TextField("Адрес или район", text: $address)
            }
            ObjectKindFormSection(kind: $kind, floor: $floor, hint: ProjectKindDetector.textHint(name + " " + address))
        }
        .scrollContentBackground(.hidden)
        .background { MeshBackground() }
        .navigationTitle("Добавить объект")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func setUp() {
        guard !ready, state != "new" else { return }
        switch state {
        case "passport":
            store.createProject(name: "Квартира на Лесной", address: "ул. Лесная, д. 8, кв. 41", kind: nil, floor: 7)
            store.passport.floorsInBuilding = 17
        case "ask":
            store.createProject(name: "Мой объект", address: "", kind: nil, floor: nil)
        default:
            store.createProject(name: "Дача в Хосте", address: "СНТ Ромашка, уч. 14", kind: .house, floor: nil)
            store.createProject(name: "Кафе на Арбате", address: "ул. Арбат, 12", kind: .premises, floor: 1)
            store.createProject(name: "Квартира на Лесной", address: "ул. Лесная, д. 8, кв. 41", kind: .apartment, floor: 7)
        }
        ready = true
    }
}
#endif
