import SwiftUI

// MARK: - Пять шагов договора
//
// В каждом поле уже стоит разумное из объекта, поправить можно любое, у каждого правила — одна фраза, зачем оно хозяину.
// Что поправили руками, само уже не меняется (правила — WorkContract.swift).

// MARK: Детали

/// Поле с подписью сверху: что это, видно и когда уже заполнено.
struct ContractField: View {
    /// Русский ключ.
    let title: String
    var prompt = ""
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    var content: UITextContentType?
    var capitals: TextInputAutocapitalization = .sentences
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).accessibilityHidden(true)
            TextField(title.tr, text: $text, prompt: Text(prompt.tr), axis: .vertical)
                .font(.body.weight(.medium)).foregroundStyle(Theme.ink)
                .keyboardType(keyboard).textContentType(content).textInputAutocapitalization(capitals)
                .lineLimit(1...3).submitLabel(.done).focused($focused)
                .padding(.horizontal, 14).padding(.vertical, 12).frame(minHeight: 50)
                .fieldSurface(14, focused: focused)
                // Длинный адрес виден целиком, но «Готово» на клавиатуре — это готово, а не новая строка.
                .onChange(of: text) { _, now in
                    guard now.contains(where: \.isNewline) else { return }
                    text = now.split(whereSeparator: \.isNewline).joined(separator: " ")
                    focused = false
                }
        }
    }
}

/// Сумма или число: тысячи видны пробелами, пока не печатают; пустое поле — ноль.
struct ContractNumberField: View {
    /// Русский ключ — для голоса.
    let title: String
    @Binding var value: Double
    var suffix = ""
    var size: CGFloat = 18
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            TextField(title.tr, text: $text, prompt: Text(verbatim: "0"))
                .keyboardType(.decimalPad)
                .maketFont(size, .black, relativeTo: size > 24 ? .title : .headline, digits: true)
                .foregroundStyle(Theme.ink)
                .minimumScaleFactor(0.6)
                .focused($focused)
            if !suffix.isEmpty {
                Text(suffix).maketFont(size, .bold, relativeTo: size > 24 ? .title : .headline).foregroundStyle(Theme.muted).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14).frame(minHeight: size > 24 ? 64 : 50)
        .fieldSurface(14, focused: focused)
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .onAppear { text = shown(value) }
        .onChange(of: text) { _, now in
            guard focused else { return }
            value = min(99_999_999_999, max(0, CalculationEngine.parse(now) ?? 0))
        }
        // Сумму пересчитали сами (сняли работу, взяли из сметы) — поле показывает новую.
        .onChange(of: value) { _, now in if !focused { text = shown(now) } }
        .onChange(of: focused) { _, on in if !on { text = shown(value) } }
    }

    private func shown(_ value: Double) -> String { value > 0 ? CalculationEngine.inputText(value) : "" }
}

/// Карточка шага: заголовок, зачем это хозяину, и поля.
struct ContractCard<Content: View>: View {
    /// Русские ключи.
    let title: String
    var why = ""
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                SectionHeader(title, inCard: true)
                if !why.isEmpty { Text(why.tr).captionStyle().fixedSize(horizontal: false, vertical: true).padding(.horizontal, 2) }
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }
}

/// Кнопки в ряд с переносом. Кнопка шире экрана не бывает: длинная фраза и крупный шрифт переносятся внутри неё.
struct ContractFlow: Layout {
    var spacing: CGFloat = 8

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            var size = view.sizeThatFits(.unspecified)
            if size.width > width { size = view.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0, x + size.width > width { x = 0; y += tall + spacing; tall = 0 }
            frames.append(CGRect(x: x, y: y, width: min(size.width, width), height: size.height))
            x += size.width + spacing
            tall = max(tall, size.height)
            widest = max(widest, min(x - spacing, width))
        }
        return (frames, CGSize(width: widest, height: y + tall))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { rows(proposal.width ?? 340, subviews).size }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, rows(bounds.width, subviews).frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }
}

/// Кнопка-вариант или готовая фраза: выбранная — жёлтая; длинная — в несколько строк.
struct ContractChip: View {
    /// Русский ключ или уже переведённое.
    let title: String
    var icon: String?
    var selected = false
    let action: () -> Void

    init(_ title: String, icon: String? = nil, selected: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.selected = selected
        self.action = action
    }

    var body: some View {
        Button { Haptics.selection(); action() } label: {
            HStack(spacing: 7) {
                if let icon { Image(systemName: icon).font(.footnote.weight(.heavy)).accessibilityHidden(true) }
                Text(title.tr).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.weight(.bold))
            .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 44)
            .maketChoice(selected)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Готовые варианты кнопками в ряд; своё значение, которого среди них нет, — тоже видно.
struct ContractChips<Value: Hashable>: View {
    @Binding var selection: Value
    /// Значение и подпись (уже на языке приложения).
    let items: [(value: Value, title: String)]

    var body: some View {
        ContractFlow() {
            ForEach(items.indices, id: \.self) { index in
                ContractChip(items[index].title, selected: items[index].value == selection) { selection = items[index].value }
            }
        }
    }
}

// MARK: - 1. С кем договор?

struct ContractMasterStep: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var editor: ContractEditor
    @State private var showAll = false
    @State private var showPapers = false
    /// Нажали «Вписать другого» — имени ещё нет.
    @State private var typing = false

    private var contract: WorkContract { editor.contract }
    private var name: String { contract.master.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Человек не из списка: имя вписывают сами.
    private var isOwn: Bool { typing || (editor.person == nil && contract.masterID == nil && !name.isEmpty) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !editor.people.isEmpty { list } else if editor.pool != nil { nobody }
            if isOwn || !name.isEmpty || (editor.people.isEmpty && editor.pool != nil) { master }
            owner.id(ContractAnchor.owner)
            place.id(ContractAnchor.address)
            papers
        }
        .sheet(isPresented: $showPapers) { ContractPapersSheet(editor: editor) }
    }

    // MARK: Список

    private var list: some View {
        let people = editor.people
        let shown = showAll ? people : people.enumerated().filter { $0.offset < 4 || editor.isPicked($0.element) }.map(\.element)
        return VStack(spacing: 0) {
            ForEach(shown) { person in
                personRow(person)
                MWDivider()
            }
            if shown.count < people.count {
                Button { withAnimation(.snappy) { showAll = true } } label: {
                    Text(String(format: "Показать всех: %lld".tr, people.count)).font(.subheadline.weight(.bold)).maketWordLink()
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                MWDivider()
            }
            otherRow("square.and.pencil", "Вписать другого", isOn: isOwn && !typedIsEmpty) { typeOwn() }
            MWDivider()
            otherRow("person.crop.circle", "Из Контактов iPhone", isOn: false) { importContact() }
        }
        .padding(.horizontal, 14).softCard()
    }

    private var typedIsEmpty: Bool { !typing && name.isEmpty }

    private func personRow(_ person: ContractPerson) -> some View {
        let on = !typing && editor.isPicked(person)
        return Button {
            Haptics.selection()
            typing = false
            withAnimation(.snappy) { editor.pick(person) }
        } label: {
            HStack(spacing: 12) {
                MWAvatar(name: person.name, size: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(person.name).font(.cardTitle).foregroundStyle(Theme.ink)
                    let note = self.note(person)
                    if !note.isEmpty { Text(note).captionStyle() }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                MaketCheckMark(on: on)
            }
            .padding(.vertical, 10).frame(minHeight: 62).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func note(_ person: ContractPerson) -> String {
        if let offer = person.offer, offer.total > 0 { return String(format: "вы выбрали его цену: %@".tr, CalculationEngine.money(offer.total)) }
        let place = person.memberID == nil ? "из «Моих мастеров»".tr : ""
        return [person.note, place].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func otherRow(_ symbol: String, _ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(Theme.accent).frame(width: 46)
                Text(title.tr).font(.cardTitle).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading)
                if isOn { MaketCheckMark(on: true) }
            }
            .frame(minHeight: 56).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// В команде и записной книжке никого — сразу поля и «Контакты».
    private var nobody: some View {
        MaketActionGroup {
            MaketActionRow(symbol: "person.crop.circle", title: "Из Контактов iPhone", detail: "имя и телефон впишутся сами") { importContact() }
        }
    }

    private func typeOwn() {
        guard !isOwn else { return }
        typing = true
        withAnimation(.snappy) { editor.typeOwn() }
    }

    private func importContact() {
        ContactImporter.pick { contact in
            typing = true
            editor.typeOwn(name: contact.name, phone: contact.phone.map(PhoneRU.display) ?? "")
        }
    }

    // MARK: Как записать

    private var master: some View {
        ContractCard(title: "Мастер в договоре", why: "Пишите полностью, как в паспорте: иначе по договору не понять, с кого спросить.") {
            ContractChips(selection: $editor.contract.master.kind, items: WorkContract.Party.Kind.allCases.map { ($0, $0.title.tr) })
            ContractField(title: contract.master.kind == .company ? "Название фирмы" : "Фамилия, имя, отчество",
                          prompt: contract.master.kind == .company ? "ООО «Ремонт»" : "Петров Олег Николаевич",
                          text: $editor.contract.master.name, content: contract.master.kind == .company ? .organizationName : .name, capitals: .words)
            phone
            if contract.master.kind != .person {
                ContractField(title: "ИНН, если знаете", prompt: "по нему проверяют самозанятых и фирмы", text: $editor.contract.master.taxID, keyboard: .numberPad)
            }
            if contract.masterID == nil {
                Toggle(isOn: $editor.joinsTeam) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Добавить в команду объекта").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text("Телефон, дела и платежи мастера будут под рукой.").captionStyle()
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: 44)
            }
        }
    }

    /// Телефон участника команды меняют в его карточке — здесь он просто виден.
    @ViewBuilder private var phone: some View {
        let known = store.projectTeam.first { $0.id == contract.masterID }?.phone ?? ""
        if known.isEmpty {
            ContractField(title: "Телефон мастера", prompt: "+7", text: $editor.papers.masterPhone, keyboard: .phonePad, content: .telephoneNumber)
        } else {
            HStack(spacing: 10) {
                Image(systemName: "phone").font(.body.weight(.bold)).foregroundStyle(Theme.muted).accessibilityHidden(true)
                Text(PhoneRU.display(known)).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Text("из команды").captionStyle()
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
        }
    }

    private var owner: some View {
        ContractCard(title: "Заказчик — вы", why: "Пустое можно вписать и от руки: в договоре останется линия.") {
            ContractField(title: "Ваши фамилия, имя, отчество", prompt: "Иванова Елена Сергеевна", text: $editor.contract.owner.name, content: .name, capitals: .words)
            ContractField(title: "Ваш телефон", prompt: "+7", text: $editor.contract.ownerPhone, keyboard: .phonePad, content: .telephoneNumber)
        }
    }

    private var place: some View {
        ContractCard(title: "Где работаем", why: "Адрес стоит в первом пункте: договор — про этот объект и никакой другой.") {
            ContractField(title: "Адрес объекта", prompt: "город, улица, дом, квартира", text: $editor.contract.address, content: .fullStreetAddress)
        }
    }

    private var papers: some View {
        let isEmpty = editor.papers.owner.isEmpty && editor.papers.master.isEmpty
        return MaketActionGroup {
            MaketActionRow(symbol: "person.text.rectangle", title: "Паспортные данные",
                           detail: isEmpty ? "по желанию: хранятся только на этом iPhone" : "вписаны, хранятся только на этом iPhone") { showPapers = true }
        }
    }
}

/// Паспорта сторон — только если человек сам хочет их вписать.
struct ContractPapersSheet: View {
    @ObservedObject var editor: ContractEditor
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    Text("Паспортные данные").screenTitleStyle().fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    CircleGlassButton("xmark", label: "Закрыть") { close() }
                }
                VStack(alignment: .leading, spacing: 10) {
                    fact("hand.raised", "Вписывать не обязательно. С паспортом мастера проще найти, если дойдёт до спора.")
                    fact("iphone", "Хранятся только на этом iPhone: второй участник объекта их не увидит, на сервер они не уходят.")
                    fact("doc.text", "В самом документе они будут — значит, мастер увидит и ваши.")
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
                passport("Паспорт мастера", $editor.papers.master)
                passport("Ваш паспорт", $editor.papers.owner)
                if !(editor.papers.master.isEmpty && editor.papers.owner.isEmpty) {
                    Button(role: .destructive) { clear() } label: { MaketButtonFace(title: "Стереть паспортные данные", icon: "trash", kind: .danger) }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                }
            }
            .padding(16).padding(.bottom, 20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .contractBar { PrimaryButton(title: "Готово", icon: "checkmark") { close() } }
        .holdsScreen(true)
        .onDisappear { editor.flush() }
    }

    private func fact(_ symbol: String, _ text: String) -> some View {
        Label { Text(text.tr).font(.subheadline).foregroundStyle(Theme.ink) } icon: { Image(systemName: symbol).foregroundStyle(Theme.accent) }
            .fixedSize(horizontal: false, vertical: true)
    }

    private func passport(_ title: String, _ value: Binding<ContractPapers.Passport>) -> some View {
        ContractCard(title: title) {
            ContractField(title: "Серия и номер", prompt: "00 00 000000", text: value.number, keyboard: .numbersAndPunctuation)
            ContractField(title: "Кем и когда выдан", text: value.issued)
            ContractField(title: "Адрес регистрации", text: value.address, content: .fullStreetAddress)
        }
    }

    private func clear() {
        let before = editor.papers
        editor.papers.master = .init()
        editor.papers.owner = .init()
        UndoCenter.shared.offer("Паспортные данные стёрты".tr) { [weak editor] in editor?.papers = before }
    }

    private func close() {
        editor.flush()
        dismiss()
    }
}

// MARK: - 2. Что делаем?

struct ContractWorksStep: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var editor: ContractEditor
    /// Сметы ещё нет — предложить посчитать.
    let openEstimate: (() -> Void)?
    @State private var opened: Set<String> = []
    @State private var editing: WorkContract.Work?
    @State private var newTitle = ""
    @FocusState private var typing: Bool

    /// Больше строк — этапы свёрнуты: видно, сколько отмечено в каждом.
    private static let folding = 24

    private struct Stage: Identifiable {
        let id: String
        let options: [ContractOption]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let pool = editor.pool {
                let sources = editor.sources
                if sources.origins.isEmpty {
                    if openEstimate != nil { noEstimate }
                } else {
                    origins(sources)
                    list(sources.options[origin(sources)] ?? [])
                }
                own(known: Set((sources.options[origin(sources)] ?? []).map(\.key)), isAlone: pool.values.allSatisfy(\.isEmpty) && sources.origins.isEmpty)
            } else {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Собираем работы из вашей сметы…").captionStyle()
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
            }
        }
        .sheet(item: $editing) { work in ContractWorkSheet(work: work, editor: editor) }
        // Написали работу и убрали клавиатуру, не нажав «плюс», — она уже в списке, а не потерялась.
        .onChange(of: typing) { _, now in if !now { add() } }
    }

    /// Список, который показан: из него же собран договор; его больше нет (удалили смету) — первый из тех, что есть.
    private func origin(_ sources: ContractSources) -> WorkContract.Origin {
        sources.origins.contains(editor.contract.worksFrom) ? editor.contract.worksFrom : sources.origins.first ?? .own
    }

    // MARK: Откуда

    @ViewBuilder private func origins(_ sources: ContractSources) -> some View {
        let all = sources.origins, now = origin(sources)
        if all.count > 1 {
            VStack(alignment: .leading, spacing: 8) {
                Text("Откуда взять работы").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).padding(.horizontal, 2)
                ContractFlow() {
                    ForEach(all) { item in
                        ContractChip(chip(item, count: sources.options[item]?.count ?? 0), selected: item == now) { take(item) }
                    }
                }
            }
        } else {
            Text(only(now)).captionStyle().padding(.horizontal, 2)
        }
    }

    private func chip(_ origin: WorkContract.Origin, count: Int) -> String { "\(title(origin)) · \(count)" }

    /// «Список — из сметы комнат.»
    private func only(_ origin: WorkContract.Origin) -> String {
        let name = title(origin)
        let small = name.prefix(1).lowercased() + String(name.dropFirst())
        return String(format: "Список — %@.".tr, small)
    }

    private func title(_ origin: WorkContract.Origin) -> String {
        switch origin {
        case .offer: return "Из предложения мастера".tr
        case .documents: return "Из сметы по документам".tr
        case .rooms: return "Из сметы комнат".tr
        case .schedule: return "Из графика работ".tr
        case .own: return "Свои".tr
        }
    }

    private func take(_ origin: WorkContract.Origin) {
        let before = editor.contract
        guard before.worksFrom != origin || before.works.isEmpty else { return }
        var next = before
        next.take(origin, from: editor.sources, master: ContractMaster(id: before.masterID, name: before.master.name, trades: editor.person?.trades ?? []))
        withAnimation(.snappy) { editor.contract = next }
        opened = []
        // Галочки, которые ставили руками, заменились — их можно вернуть.
        if before.worksTouched { UndoCenter.shared.offer("Список работ заменён".tr) { [weak editor] in editor?.contract = before } }
    }

    // MARK: Список

    private func stages(_ options: [ContractOption]) -> [Stage] {
        var order: [String] = [], groups: [String: [ContractOption]] = [:]
        for option in options {
            if groups[option.stage] == nil { order.append(option.stage) }
            groups[option.stage, default: []].append(option)
        }
        // График и предложение мастера: этап у каждой строки свой или его нет — одним списком.
        guard order.count > 1, order.count * 2 <= options.count + 1 else { return [Stage(id: "", options: options)] }
        return order.map { Stage(id: $0, options: groups[$0] ?? []) }
    }

    private func list(_ options: [ContractOption]) -> some View {
        // Отмеченную могли поправить: показываем так, как она записана в договоре.
        let taken = Dictionary(editor.contract.works.map { ($0.source, $0) }, uniquingKeysWith: { first, _ in first })
        let order = options.map(\.key), folds = options.count > Self.folding
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(stages(options)) { stage in
                let isOpen = !folds || opened.contains(stage.id) || stage.id.isEmpty
                VStack(spacing: 0) {
                    if !stage.id.isEmpty { stageHead(stage, count: stage.options.filter { taken[$0.key] != nil }.count, order: order, folds: folds, isOpen: isOpen) }
                    if isOpen {
                        ForEach(stage.options) { option in
                            if option.id != stage.options.first?.id || !stage.id.isEmpty { MWDivider() }
                            workRow(option, work: taken[option.key], order: order)
                        }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 4).softCard()
            }
        }
    }

    private func stageHead(_ stage: Stage, count: Int, order: [String], folds: Bool, isOpen: Bool) -> some View {
        let all = count == stage.options.count, spoken = all ? "Снять все".tr : "Отметить все".tr
        let face = HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(stage.id.tr).font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
                Text(String(format: "отмечено %lld из %lld".tr, count, stage.options.count)).captionStyle()
            }
            .multilineTextAlignment(.leading)
            if folds { Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted).accessibilityHidden(true) }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 54).contentShape(Rectangle())
        return HStack(spacing: 8) {
            if folds {
                Button {
                    Haptics.selection()
                    withAnimation(.snappy) { if !opened.insert(stage.id).inserted { opened.remove(stage.id) } }
                } label: { face }
                    .buttonStyle(.plain)
                    .accessibilityHint(isOpen ? "Свернуть" : "Показать работы")
            } else {
                face.accessibilityElement(children: .combine)
            }
            Button(all ? "Снять все" : "Все") {
                Haptics.selection()
                withAnimation(.snappy) { editor.contract.setWorks(stage.options, on: !all, order: order) }
            }
            .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            .accessibilityLabel("\(spoken): \(stage.id.tr)")
        }
    }

    private func workRow(_ option: ContractOption, work: WorkContract.Work?, order: [String]) -> some View {
        let isOn = work != nil
        return HStack(spacing: 4) {
            Button {
                Haptics.selection()
                withAnimation(.snappy) { editor.contract.setWork(option, on: !isOn, order: order) }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    MaketCheckMark(on: isOn).padding(.top, 1)
                    workText(work ?? option.work, isOn: isOn)
                }
                .padding(.vertical, 11).frame(minHeight: 52).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isOn ? .isSelected : [])
            if let work { pencil(work) }
        }
    }

    private func workText(_ work: WorkContract.Work, isOn: Bool) -> some View {
        let format = ContractFormat.app, cost = WorkContract.cost(work, materials: editor.contract.materials)
        let volume = work.quantity == nil ? "" : ContractDocument.volume(work, format)
        let details = [work.place, volume, cost > 0 ? format.money(cost) : ""].filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 2) {
            Text(work.title.trNumbers).font(.body.weight(.semibold)).foregroundStyle(isOn ? Theme.ink : Theme.muted)
            if !details.isEmpty { Text(details).captionStyle() }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func pencil(_ work: WorkContract.Work) -> some View {
        Button { Haptics.tap(); editing = work } label: {
            Image(systemName: "pencil").font(.body.weight(.bold)).foregroundStyle(Theme.accent).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(format: "Изменить: %@".tr, work.title.trNumbers))
    }

    // MARK: Свои

    private func own(known: Set<String>, isAlone: Bool) -> some View {
        // Здесь же — работы, которых в списке больше нет: смету с тех пор пересчитали.
        let works = editor.contract.works.filter { !known.contains($0.source) }, ideas = self.ideas
        return ContractCard(title: isAlone ? "Впишите работы" : "Чего нет в списке", why: "Обычными словами: «перенести розетку», «собрать кухню».") {
            if !works.isEmpty {
                VStack(spacing: 0) {
                    ForEach(works) { work in
                        HStack(spacing: 4) {
                            workText(work, isOn: true).padding(.vertical, 10)
                            pencil(work)
                            Button { Haptics.tap(); withAnimation(.snappy) { editor.contract.removeWork(work.id) } } label: {
                                Image(systemName: "xmark").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted).frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(format: "Убрать: %@".tr, work.title.trNumbers))
                        }
                        MWDivider()
                    }
                }
            }
            HStack(spacing: 8) {
                TextField("Какая работа", text: $newTitle, prompt: Text("перенести розетку"))
                    .font(.body.weight(.medium)).foregroundStyle(Theme.ink)
                    .submitLabel(.done).focused($typing).onSubmit(add)
                    .padding(.horizontal, 14).frame(minHeight: 50).fieldSurface(14, focused: typing)
                Button { add() } label: {
                    Image(systemName: "plus").font(.headline.weight(.black)).frame(width: 50, height: 50).maketActionPlate(!clean(newTitle).isEmpty)
                }
                .buttonStyle(PressScaleStyle(scale: 0.95)).disabled(clean(newTitle).isEmpty)
                .accessibilityLabel("Добавить работу")
            }
            if !ideas.isEmpty {
                ContractFlow() {
                    ForEach(ideas, id: \.self) { idea in
                        ContractChip(idea.trNumbers, icon: "plus") { withAnimation(.snappy) { editor.contract.keepWork(.init(title: idea)) } }
                    }
                }
            }
        }
    }

    private func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func add() {
        let title = clean(newTitle)
        guard !title.isEmpty else { return }
        Haptics.tap()
        withAnimation(.snappy) { editor.contract.keepWork(.init(title: title)) }
        newTitle = ""
    }

    /// Работы, которые обычно делает этот мастер, — когда сметы нет и вписывать нужно всё.
    private var ideas: [String] {
        guard editor.sources.origins.isEmpty else { return [] }
        let trades = editor.person?.trades ?? [], taken = Set(editor.contract.works.map(\.title))
        let common = ["Демонтаж плитки", "Гипсовая штукатурка по маякам до 20 мм", "Электроточка под ключ", "Плитка на стены", "Покраска стен в 2 слоя", "Укладка ламината или замковой доски"]
        let own = trades.isEmpty ? [] : WorksPriceBook.base.map(\.title).filter { trades.contains(Trade.classify($0).rawValue) }
        return (own.isEmpty ? common : own).filter { !taken.contains($0) }.prefix(6).map { $0 }
    }

    private var noEstimate: some View {
        MaketActionGroup {
            MaketActionRow(symbol: "function", title: "Посчитать смету", detail: "тогда работы, объёмы и цена впишутся сами", clip: "smeta") { openEstimate?() }
        }
    }
}

/// Одна работа договора: название, место, объём и цена.
struct ContractWorkSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var editor: ContractEditor
    @State private var work: WorkContract.Work
    /// Название — на языке приложения; не тронули — в договоре остаётся русский ключ прайса.
    @State private var title: String
    @State private var quantity: Double
    @State private var price: Double

    private static let units = ["м²", "пог. м", "шт.", "точка", "компл."]

    init(work: WorkContract.Work, editor: ContractEditor) {
        _work = State(initialValue: work)
        _title = State(initialValue: work.title.trNumbers)
        _quantity = State(initialValue: work.quantity ?? 0)
        _price = State(initialValue: work.price ?? 0)
        self.editor = editor
    }

    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isEmpty: Bool { cleanTitle.isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    Text("Работа в договоре").screenTitleStyle().fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    CircleGlassButton("xmark", label: "Закрыть") { dismiss() }
                }
                ContractField(title: "Что сделать", prompt: "перенести розетку", text: $title)
                VStack(alignment: .leading, spacing: 8) {
                    ContractField(title: "Где", prompt: "санузел, кухня", text: $work.place)
                    if !rooms.isEmpty {
                        ContractFlow() {
                            ForEach(rooms, id: \.self) { room in ContractChip(room, selected: work.place == room) { work.place = room } }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Сколько").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    ContractNumberField(title: "Сколько", value: $quantity, suffix: work.unit.tr)
                    ContractFlow() {
                        ForEach(Self.units, id: \.self) { unit in ContractChip(unit, selected: work.unit == unit) { work.unit = unit } }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Цена этой работы").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    ContractNumberField(title: "Цена этой работы", value: $price, suffix: "₽")
                    Text(work.labor > 0 ? String(format: "Пусто — возьмём по смете: %@.".tr, CalculationEngine.money(WorkContract.cost(bare, materials: editor.contract.materials)))
                         : "Пусто — цена только в общей сумме договора.".tr).captionStyle().fixedSize(horizontal: false, vertical: true)
                }
                Button(role: .destructive) { remove() } label: { MaketButtonFace(title: "Убрать из договора", icon: "trash", kind: .danger) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            .padding(16).padding(.bottom, 20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .contractBar {
            PrimaryButton(title: "Готово", icon: "checkmark") { save() }.disabled(isEmpty)
            if isEmpty { MaketDisabledReason("Напишите, что сделать").frame(maxWidth: .infinity, alignment: .leading) }
        }
    }

    private var bare: WorkContract.Work {
        var copy = work
        copy.price = nil
        return copy
    }

    /// Названия комнат — чтобы место не печатать.
    private var rooms: [String] {
        var out: [String] = []
        for plan in store.floorPlans where !out.contains(plan.name.tr) { out.append(plan.name.tr) }
        return Array(out.prefix(8))
    }

    private func save() {
        if cleanTitle != work.title.trNumbers { work.title = cleanTitle }
        work.place = work.place.trimmingCharacters(in: .whitespacesAndNewlines)
        work.quantity = quantity > 0 ? quantity : nil
        work.price = price > 0 ? price : nil
        editor.contract.keepWork(work)
        dismiss()
    }

    private func remove() {
        editor.contract.removeWork(work.id)
        dismiss()
    }
}

// MARK: - 3. Сколько и когда платить?

struct ContractMoneyStep: View {
    @ObservedObject var editor: ContractEditor
    @State private var editing: WorkContract.Payment?

    private var contract: WorkContract { editor.contract }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            price
            plans
            payments
            if !contract.works.isEmpty { details }
        }
        .sheet(item: $editing) { payment in ContractPaymentSheet(payment: payment, editor: editor) }
    }

    // MARK: Цена

    private var price: some View {
        ContractCard(title: "Цена договора", why: "Твёрдая: посреди ремонта она не вырастет, пока вы сами не согласитесь.") {
            ContractNumberField(title: "Цена договора", value: amount, suffix: "₽", size: 32)
            MaketModeSwitch(ContractChoices.materials(short: true), selection: materials)
            hint
        }
    }

    private var amount: Binding<Double> {
        Binding { editor.contract.price } set: { value in
            var next = editor.contract
            next.price = value.rounded()
            next.priceFrom = .own
            editor.contract = next
        }
    }

    private var materials: Binding<WorkContract.Materials> {
        Binding { editor.contract.materials } set: { value in
            var next = editor.contract
            next.materials = value
            next.worksChanged()
            editor.contract = next
        }
    }

    /// Откуда сумма и насколько ей верить.
    @ViewBuilder private var hint: some View {
        let estimate = contract.estimate.map(WorkContract.roundSum), unpriced = contract.unpriced.count
        VStack(alignment: .leading, spacing: 8) {
            switch contract.priceFrom {
            case .offer: note("Сумма из предложения мастера, которое вы выбрали.".tr)
            case .payments: note("Сумма из раздела «Платежи».".tr)
            case .works, .schedule:
                if contract.price > 0 { note("Это сумма по смете приложения. Мастер назвал другую — впишите её.".tr) }
            case .own:
                if let estimate, abs(estimate - contract.price) >= 1 {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(String(format: "По смете эти работы стоят %@.".tr, CalculationEngine.money(estimate))).captionStyle().fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button("Поставить") {
                            Haptics.selection()
                            var next = editor.contract
                            next.priceFrom = .works
                            next.recount()
                            editor.contract = next
                        }
                        .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                    }
                }
            }
            if unpriced > 0, contract.price > 0, contract.priceFrom != .own {
                note(String(format: "Работ без цены: %lld — договоритесь о них и поправьте сумму.".tr, unpriced), symbol: "exclamationmark.triangle")
            }
        }
    }

    private func note(_ text: String, symbol: String = "info.circle") -> some View {
        Label { Text(text) } icon: { Image(systemName: symbol) }.captionStyle().fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Как платить

    private var plans: some View {
        let sources = editor.sources
        var choices: [MaketChoice<WorkContract.Plan>] = []
        if !sources.payments.isEmpty {
            let count = ContractWords.payments(sources.payments.count), total = CalculationEngine.money(sources.paymentsTotal)
            choices.append(.init(id: .existing, symbol: "banknote", title: "Как в «Платежах»", detail: "\(count) · \(total)"))
        }
        choices += [
            .init(id: .thirds, symbol: "chart.pie", title: "30, 40 и 30 процентов", detail: "Аванс, половина работ и расчёт после приёмки. Подходит большинству ремонтов.",
                  badge: sources.payments.isEmpty ? "Советуем" : nil),
            .init(id: .stages, symbol: "stairs", title: "По этапам", detail: "Небольшой аванс, дальше — за каждый принятый этап. Удобно для долгого ремонта."),
            .init(id: .after, symbol: "checkmark.seal", title: "После работы", detail: "Вся сумма — когда приняли работу. Для дел на день‑два."),
        ]
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Как платить")
            MaketChoiceList(choices, selection: plan)
        }
    }

    private var plan: Binding<WorkContract.Plan> {
        Binding { editor.contract.plan } set: { value in
            let before = editor.contract, sources = editor.sources
            var next = before
            // Платежи из раздела — вместе с их суммой: иначе доли разойдутся с тем, что там записано.
            if value == .existing, sources.paymentsTotal > 0 {
                next.price = sources.paymentsTotal
                next.priceFrom = .payments
            }
            next.apply(value, existing: sources.payments)
            withAnimation(.snappy) { editor.contract = next }
            if before.plan == .own { UndoCenter.shared.offer("Платежи поделены заново".tr) { [weak editor] in editor?.contract = before } }
        }
    }

    // MARK: Платежи

    private var payments: some View {
        let amounts = contract.amounts
        return ContractCard(title: "Платежи") {
            VStack(spacing: 0) {
                ForEach(Array(contract.payments.enumerated()), id: \.element.id) { index, payment in
                    if index > 0 { MWDivider() }
                    paymentRow(index, payment, amount: amounts.indices.contains(index) ? amounts[index] : 0)
                }
            }
            if let first = contract.payments.first, contract.payments.count > 1, first.percent > 50 {
                Label("Аванс больше половины. Если мастер не закончит, вернуть деньги будет трудно.", systemImage: "exclamationmark.triangle")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
            }
            Button {
                withAnimation(.snappy) { editor.contract.addPayment(title: "Ещё платёж", condition: "") }
                // Новый стоит перед последним — сразу спросить, за что он и сколько.
                editing = editor.contract.payments.dropLast().last
            } label: { SecondaryActionLabel(title: "Добавить платёж", icon: "plus") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }

    private func paymentRow(_ index: Int, _ payment: WorkContract.Payment, amount: Double) -> some View {
        let when = [payment.condition.tr, payment.due.map(WorksWaiting.day) ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        let percent = (payment.percent * 10).rounded() / 10, share = CalculationEngine.format(percent)
        return Button { Haptics.tap(); editing = payment } label: {
            HStack(alignment: .top, spacing: 12) {
                Text("\(index + 1)").font(.subheadline.weight(.black)).foregroundStyle(Theme.ink).frame(width: 30, height: 30).quietPlate().accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(payment.title.tr).font(.body.weight(.bold)).foregroundStyle(Theme.ink)
                    if !when.isEmpty { Text(when).captionStyle() }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(CalculationEngine.money(amount)).maketFont(17, .black, relativeTo: .headline, digits: true).foregroundStyle(amount < 1 ? Theme.danger : Theme.ink)
                    Text(verbatim: "\(share) %").captionStyle()
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Theme.faint).padding(.top, 5).accessibilityHidden(true)
            }
            .padding(.vertical, 12).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Изменить платёж")
    }

    // MARK: Цена каждой работы

    private var details: some View {
        let reason = contract.canShowPrices ? nil : "У части работ нет цены — впишите её на шаге «Что делаем»"
        return VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $editor.contract.showsPrices) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Показать цену каждой работы").font(.body.weight(.semibold)).foregroundStyle(reason == nil ? Theme.ink : Theme.muted)
                    Text("Сразу видно, сколько снять, если от работы откажетесь.").captionStyle()
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .disabled(reason != nil)
            if let reason { MaketDisabledReason(reason) }
        }
        .padding(16).softCard()
    }
}

/// Один платёж: за что, когда, сколько.
struct ContractPaymentSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var editor: ContractEditor
    private let id: UUID
    @State private var title: String
    @State private var condition: String
    @State private var due: Date
    @State private var hasDue: Bool
    @State private var amount: Double

    init(payment: WorkContract.Payment, editor: ContractEditor) {
        self.editor = editor
        id = payment.id
        let contract = editor.contract
        let index = contract.payments.firstIndex { $0.id == payment.id }
        _title = State(initialValue: payment.title.tr)
        _condition = State(initialValue: payment.condition.tr)
        _due = State(initialValue: payment.due ?? contract.start ?? Date())
        _hasDue = State(initialValue: payment.due != nil)
        _amount = State(initialValue: index.map { contract.amounts[$0] } ?? 0)
    }

    private static let conditions = ["до начала работ", "когда материалы на объекте", "когда половина работ принята по акту", "после итогового акта"]
    private var isLast: Bool { editor.contract.payments.last?.id == id }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    Text("Платёж").screenTitleStyle().accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    CircleGlassButton("xmark", label: "Закрыть") { dismiss() }
                }
                ContractField(title: "За что", prompt: "Аванс", text: $title)
                VStack(alignment: .leading, spacing: 8) {
                    ContractField(title: "Когда платить", prompt: "после приёмки этапа", text: $condition)
                    ContractFlow() {
                        ForEach(Self.conditions, id: \.self) { item in ContractChip(item, selected: condition == item.tr) { condition = item.tr } }
                    }
                }
                sum
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $hasDue) { Text("Примерная дата").font(.body.weight(.semibold)).foregroundStyle(Theme.ink) }.frame(minHeight: 44)
                    if hasDue { DatePicker("Дата платежа", selection: $due, displayedComponents: .date).frame(minHeight: 44) }
                }
                .padding(.horizontal, 16).padding(.vertical, 8).softCard()
                if editor.contract.payments.count > 1 {
                    Button(role: .destructive) { remove() } label: { MaketButtonFace(title: "Убрать платёж", icon: "trash", kind: .danger) }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                }
            }
            .padding(16).padding(.bottom, 20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .contractBar { PrimaryButton(title: "Готово", icon: "checkmark") { save() } }
    }

    @ViewBuilder private var sum: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Сумма").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            if isLast {
                Text(CalculationEngine.money(amount)).maketFont(24, .black, relativeTo: .title2, digits: true).foregroundStyle(Theme.ink)
                Text("Последний платёж забирает остаток — сумма всегда сойдётся с ценой.").captionStyle().fixedSize(horizontal: false, vertical: true)
            } else {
                ContractNumberField(title: "Сумма", value: $amount, suffix: "₽", size: 24)
                Text("Остальное перейдёт в последний платёж.").captionStyle()
            }
        }
    }

    private func save() {
        var next = editor.contract
        guard let index = next.payments.firstIndex(where: { $0.id == id }) else { return dismiss() }
        let old = next.payments[index]
        let title = self.title.trimmingCharacters(in: .whitespacesAndNewlines), condition = self.condition.trimmingCharacters(in: .whitespacesAndNewlines)
        // Не трогали — остаётся русский ключ: у второго участника свой язык.
        if title != old.title.tr { next.payments[index].title = title.isEmpty ? "Платёж" : title }
        if condition != old.condition.tr { next.payments[index].condition = Self.conditions.first { $0.tr == condition } ?? condition }
        let day = hasDue ? due : nil
        if day != old.due || next.payments[index] != old { next.plan = .own }
        next.payments[index].due = day
        if !isLast, abs(amount - editor.contract.amounts[index]) >= 0.5 { next.setAmount(amount, of: id) }
        editor.contract = next
        dismiss()
    }

    private func remove() {
        let before = editor.contract
        editor.contract.removePayment(id)
        UndoCenter.shared.offer("Платёж убран, доля ушла последнему".tr) { [weak editor] in editor?.contract = before }
        dismiss()
    }
}

// MARK: - 4. Когда начать и закончить?

struct ContractDatesStep: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var editor: ContractEditor

    private var contract: WorkContract { editor.contract }

    var body: some View {
        let dayOff = store.contractDayOff
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 0) {
                DatePicker(selection: start, displayedComponents: .date) { label("Начало") }.frame(minHeight: 60)
                MWDivider()
                DatePicker(selection: finish, displayedComponents: .date) { label("Окончание") }.frame(minHeight: 60)
            }
            .padding(.horizontal, 16).softCard()
            summary(dayOff)
            source
            if contract.datesFrom == .own {
                Button { suggest() } label: { SecondaryActionLabel(title: "Вернуть предложенные сроки", icon: "arrow.uturn.backward") }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
        .onAppear { if contract.start == nil || contract.finish == nil { suggest() } }
    }

    private func label(_ title: String) -> some View { Text(title.tr).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink) }

    private var start: Binding<Date> {
        Binding { editor.contract.start ?? Date() } set: { day in
            // Передвинули начало — конец едет следом: работа от этого короче не стала.
            let old = editor.contract.start ?? day, calendar = Calendar.current
            let shift = calendar.dateComponents([.day], from: calendar.startOfDay(for: old), to: calendar.startOfDay(for: day)).day ?? 0
            set(day, editor.contract.finish.flatMap { calendar.date(byAdding: .day, value: shift, to: $0) })
        }
    }

    private var finish: Binding<Date> {
        Binding { editor.contract.finish ?? editor.contract.start ?? Date() } set: { set(editor.contract.start, $0) }
    }

    private func set(_ start: Date?, _ finish: Date?) {
        var next = editor.contract
        next.setDates(start: start.map(Calendar.current.startOfDay), finish: finish.map(Calendar.current.startOfDay))
        next.datesFrom = .own
        editor.contract = next
    }

    private func suggest() {
        var next = editor.contract
        next.datesFrom = .works
        next.suggestDates(from: editor.sources, master: ContractMaster(id: next.masterID, name: next.master.name, trades: editor.person?.trades ?? []), dayOff: store.contractDayOff)
        editor.contract = next
    }

    private func summary(_ dayOff: @escaping (Date) -> Bool) -> some View {
        let days = contract.workdays(dayOff: dayOff)
        let rest = [contract.start, contract.finish].compactMap { $0 }.first(where: dayOff)
        let isPast = contract.start.map { Calendar.current.startOfDay(for: $0) < Calendar.current.startOfDay(for: Date()) } ?? false
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(ContractWords.workdays(days)).maketFont(24, .black, relativeTo: .title2, digits: true).foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Button("+ неделя запаса") {
                    Haptics.selection()
                    set(contract.start, contract.finish.flatMap { Calendar.current.date(byAdding: .day, value: 7, to: $0) })
                }
                .font(.subheadline.weight(.semibold)).buttonStyle(.quiet).disabled(contract.finish == nil)
            }
            if let rest { Text(String(format: "%@ — выходной.".tr, WorksWaiting.day(rest))).captionStyle() }
            if isPast { Label("Начало уже прошло. Если мастер ещё не начал, поставьте новую дату.", systemImage: "exclamationmark.triangle").captionStyle().fixedSize(horizontal: false, vertical: true) }
        }
        .padding(16).softCard()
    }

    @ViewBuilder private var source: some View {
        let words: String? = {
            switch contract.datesFrom {
            case .schedule: return "Даты — из графика работ."
            case .offer: return "Мастер сам назвал этот срок в своём предложении."
            case .works, .payments: return "Прикинули по объёму работ. Спросите мастера, успеет ли он."
            case .own: return nil
            }
        }()
        if let words { Label(words.tr, systemImage: "info.circle").captionStyle().fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4) }
    }
}

// MARK: - 5. О чём ещё договоримся?

/// Варианты условий — одни и те же на шагах «Сколько платить» и «О чём ещё договоримся».
enum ContractChoices {
    static func materials(short: Bool) -> [MaketChoice<WorkContract.Materials>] {
        [.init(id: .owner, symbol: "cart", title: short ? "Покупаю я" : "Материалы покупаю я", detail: "В цене только работа. Цены и чеки видите сами, мастер на материалах не зарабатывает."),
         .init(id: .included, symbol: "shippingbox", title: short ? "В цене" : "Материалы входят в цену", detail: "Мастер привозит всё сам и отвечает за качество. Попросите чеки."),
         .init(id: .receipts, symbol: "receipt", title: short ? "По чекам" : "Мастер покупает, я плачу по чекам", detail: "Список согласуете заранее, остатки — ваши.")]
    }

    static func waste() -> [MaketChoice<WorkContract.Waste>] {
        [.init(id: .master, symbol: "truck.box", title: "Мастер", detail: "Вывоз входит в цену. В счёт в конце его уже не впишут."),
         .init(id: .owner, symbol: "house", title: "Я", detail: "Мастер складывает мусор в мешки, машину заказываете вы.")]
    }
}

struct ContractTermsStep: View {
    @ObservedObject var editor: ContractEditor

    private var contract: WorkContract { editor.contract }
    private static let phrases = ["Шумные работы — с 10 до 18 часов.", "Ключи мастер возвращает в последний день работ.", "Курить в помещении нельзя.",
                                  "Мастер присылает фото работ каждый вечер."]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            materials.id(ContractAnchor.materials)
            waste.id(ContractAnchor.waste)
            fixing.id(ContractAnchor.fixing)
            warranty.id(ContractAnchor.warranty)
            penalty.id(ContractAnchor.penalty)
            extra.id(ContractAnchor.extra)
        }
    }

    private var materials: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Материалы")
            MaketChoiceList(ContractChoices.materials(short: false), selection: Binding { editor.contract.materials } set: { value in
                let before = editor.contract
                var next = before
                next.materials = value
                next.worksChanged()
                editor.contract = next
                // Цена по смете изменилась вместе с материалами — об этом сказано сразу, а не в готовом документе.
                if next.price != before.price {
                    UndoCenter.shared.offer(String(format: "Цена договора теперь %@".tr, CalculationEngine.money(next.price))) { [weak editor] in editor?.contract = before }
                }
            })
        }
    }

    private var waste: some View {
        ContractCard(title: "Кто вывозит мусор", why: "Мешки в подъезде — частая ссора под конец ремонта.") {
            MaketModeSwitch(ContractChoices.waste(), selection: $editor.contract.waste)
        }
    }

    private var fixing: some View {
        ContractCard(title: "Срок исправления", why: "Нашли замечание при приёмке — мастер исправляет его бесплатно и вовремя.") {
            ContractChips(selection: $editor.contract.fixDays, items: days([3, 7, 14], now: contract.fixDays))
        }
    }

    private var warranty: some View {
        ContractCard(title: "Гарантия", why: "Плитка отвалится через год — мастер вернётся и исправит за свой счёт.") {
            ContractChips(selection: $editor.contract.warrantyMonths, items: months([12, 24, 36, 60], now: contract.warrantyMonths))
        }
    }

    private var penalty: some View {
        ContractCard(title: "Опоздание мастера", why: "Неустойка — причина закончить вовремя, а предел — чтобы мастер согласился её подписать.") {
            ContractChips(selection: $editor.contract.penaltyPercent, items: percents([0, 0.1, 0.5, 1], now: contract.penaltyPercent, zero: "Без неустойки"))
            if contract.penaltyPercent > 0 {
                Text("Предел неустойки").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                ContractChips(selection: $editor.contract.penaltyCap, items: percents([5, 10, 20], now: contract.penaltyCap, zero: nil))
                if contract.price > 0 {
                    Text(String(format: "%@ за день опоздания, всего не больше %@.".tr, CalculationEngine.money(contract.penaltyPerDay), CalculationEngine.money(contract.penaltyLimit)))
                        .font(.body.weight(.bold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var extra: some View {
        ContractCard(title: "Своими словами", why: "О чём договорились отдельно. Каждая строка станет отдельным пунктом.") {
            TextField("Своими словами", text: $editor.contract.extra, prompt: Text("Например: шумные работы — до 18 часов"), axis: .vertical)
                .font(.body.weight(.medium)).foregroundStyle(Theme.ink).lineLimit(3...10)
                .padding(14).fieldSurface(14)
                // Пункт длиннее страницы на бумаге не помещается.
                .onChange(of: editor.contract.extra) { _, text in if text.count > 2000 { editor.contract.extra = String(text.prefix(2000)) } }
            let left = Self.phrases.filter { !contract.extra.contains($0.tr) }
            if !left.isEmpty {
                ContractFlow() {
                    ForEach(left, id: \.self) { phrase in
                        ContractChip(phrase, icon: "plus") {
                            let text = contract.extra.trimmingCharacters(in: .whitespacesAndNewlines)
                            withAnimation(.snappy) { editor.contract.extra = text.isEmpty ? phrase.tr : text + "\n" + phrase.tr }
                        }
                    }
                }
            }
        }
    }

    // MARK: Варианты; своё значение, которого среди них нет (гарантия из предложения мастера), — тоже видно

    private func months(_ values: [Int], now: Int) -> [(value: Int, title: String)] {
        let titles = [12: "1 год", 24: "2 года", 36: "3 года", 60: "5 лет"]
        return Set(values + [now]).sorted().map { ($0, titles[$0]?.tr ?? ContractFormat.app.months($0)) }
    }

    private func days(_ values: [Int], now: Int) -> [(value: Int, title: String)] {
        Set(values + [now]).sorted().map { ($0, ContractFormat.app.days($0)) }
    }

    private func percents(_ values: [Double], now: Double, zero: String?) -> [(value: Double, title: String)] {
        Set(values + [now]).sorted().map { value -> (value: Double, title: String) in
            if value == 0, let zero { return (value, zero.tr) }
            return (value, "\(CalculationEngine.format(value)) %")
        }
    }
}
