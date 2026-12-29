import SwiftUI
import UIKit

// MARK: - Акт приёмки: состав, замечания, подписи пальцем хозяина и мастера, PDF
//
// Открыть акт — ещё не создать: запись появится после правки или подписи. С первой подписью он застывает — числа, замечания и
// день в нём больше не меняются. Правила — Core/RoomAcceptance.swift.

enum ActFileError: LocalizedError {
    case noSpace
    var errorDescription: String? { "Не удалось сохранить файл. Проверьте, есть ли место на iPhone.".tr }
}

struct AcceptanceActView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    private let actID: UUID?
    private let room: UUID?
    private let renewed: Bool
    private let signsAtOnce: Bool
    /// Пришли из чек‑листа: «Проверить комнату» возвращает в него.
    private let fromList: Bool

    @State private var act: RoomAcceptanceAct?
    @State private var loaded = false
    @State private var signing: ActSigner?
    @State private var question: RoomAcceptance.SignQuestion?
    @State private var asking = false
    @State private var checking = false
    @State private var sending = false
    @AppStorage("acceptance.renewed") private var renewedRaw = ""

    /// Акт по номеру: «Ждут вас», «Документы», платёж.
    init(actID: UUID) {
        self.actID = actID
        room = nil; renewed = false; signsAtOnce = false; fromList = false
    }

    /// Акт места из «Приёмки»: сохранённый или черновик.
    init(room: UUID?, renewed: Bool = false, signsAtOnce: Bool = false, fromList: Bool = false) {
        actID = nil
        self.room = room; self.renewed = renewed; self.signsAtOnce = signsAtOnce; self.fromList = fromList
    }

    var body: some View {
        Group {
            if let act { content(act) } else if loaded {
                MaketEmptyState(symbol: "trash", title: "Акт удалён", button: "Назад", page: true) { dismiss() }
            } else { Color.clear.screenBackground() }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Акт приёмки")
        // Вернулись из чек‑листа или замечания — числа в акте уже другие.
        .onAppear { if loaded { fresh() } else { load() } }
        .onDisappear { if let act, !act.isSigned { store.keepAct(act) } }
        // Второй участник подписал или дописал замечание, пока акт открыт.
        .onChange(of: store.objectWorks.acts) { _, acts in
            guard let id = act?.id, let fresh = acts.first(where: { $0.id == id }), fresh.isSigned else { return }
            act = fresh
        }
        .sheet(item: $signing) { signer in signature(signer) }
        .navigationDestination(isPresented: $checking) {
            PlaceStep { AcceptanceChecklist(placeID: act?.roomID ?? room, renewed: renewed, fromAct: true) }
        }
        .confirmationDialog(questionTitle, isPresented: $asking, titleVisibility: .visible) { questionButtons } message: { Text(questionText) }
    }

    // MARK: Данные

    private func load() {
        guard !loaded else { return }
        loaded = true
        fresh()
        // Открыли по номеру, а одна подпись уже стоит — сразу ко второй; «Не принято» только показываем.
        let waitsSecond = actID != nil && act?.isSigned == true && act?.refused == false
        guard signsAtOnce || waitsSecond, let act, !act.signedByBoth else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            sign()
        }
    }

    /// Самый свежий акт: пока он открыт, второй человек мог дописать замечание.
    private func fresh() {
        if let act, act.isSigned { return }
        if let act { store.keepAct(act) }
        if let id = act?.id ?? actID, store.objectWorks.acts.contains(where: { $0.id == id }) {
            store.refreshAct(id)
            act = store.objectWorks.acts.first { $0.id == id }
        } else if actID == nil {
            act = store.act(for: room, renewed: renewed)
        }
    }

    private var state: RoomAcceptance { store.roomAcceptance(act?.roomID ?? room, renewed: renewed) }

    // MARK: Экран

    private func content(_ act: RoomAcceptanceAct) -> some View {
        let lines = store.objectWorks.lines(of: act)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if act.refused { refused(act) }
                sheet(act, lines)
                if !act.isSigned, !store.masters.isEmpty {
                    Text("Кто делал работу").font(.subheadline).foregroundStyle(Theme.muted).padding(.top, 2).padding(.bottom, -6)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) { ForEach(store.masters) { member in masterChip(member, on: act.executorID == member.id) } }.padding(.vertical, 1)
                    }
                    .scrollClipDisabled()
                }
                if act.isSigned {
                    Label("Подписанный акт не меняется. Ошиблись — удалите его в «Ещё» и подпишите новый.", systemImage: "lock")
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                if act.signedByBoth { next(act) }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: "Акт приёмки".tr, subtitle: act.room + " · " + (act.signedAt.map(WorksWaiting.day) ?? "не подписан".tr), back: { dismiss() }) { menu(act) }
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .maketPinned { footer(act) }
    }

    @ViewBuilder private func menu(_ act: RoomAcceptanceAct) -> some View {
        Button { AcceptanceActPDF.share(act, store: store) } label: { Label(act.isSigned ? "Отправить PDF" : "Черновик PDF", systemImage: "doc") }
        if act.refused || act.signedByBoth {
            Button { renew(act) } label: { Label("Новая приёмка", systemImage: "arrow.clockwise") }
        }
        if store.objectWorks.acts.contains(where: { $0.id == act.id }) {
            Button(role: .destructive) { store.deleteAct(act.id) { self.act = nil; dismiss() } } label: { Label("Удалить акт", systemImage: "trash") }
        }
    }

    private func refused(_ act: RoomAcceptanceAct) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Работа не принята", systemImage: "exclamationmark.triangle.fill").font(.cardTitle).foregroundStyle(Theme.danger)
            Text("Когда мастер исправит, проверьте ещё раз и подпишите новый акт. Этот останется.").captionStyle()
            MaketButton(title: "Новая приёмка", icon: "arrow.clockwise", primary: false, fill: true) { renew(act) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16).softCard()
    }

    private func renew(_ act: RoomAcceptanceAct) {
        renewedRaw = RenewedAcceptance.adding(act.roomID?.uuidString ?? "whole", to: renewedRaw)
        if actID == nil { dismiss() } else { open(act.roomID.map { .acceptRoom($0) } ?? .acceptance) }
    }

    /// Сам акт — листом бумаги: правят и подписывают прямо на нём.
    private func sheet(_ act: RoomAcceptanceAct, _ lines: [ActLine]) -> some View {
        PaperCard {
            Text("Акт приёмки").maketFont(22, .bold, relativeTo: .title2).tracking(-0.5).accessibilityAddTraits(.isHeader)
            Text(verbatim: act.room + ", " + (act.signedAt ?? Date()).formatted(date: .long, time: .omitted)).font(.subheadline).foregroundStyle(PaperTone.muted)
                .padding(.top, 2).padding(.bottom, 12)
            PaperLine()
            field("Что сделали", text: \.works, placeholder: "плитка, затирка, герметик")
            PaperLine()
            field("Мастер", text: \.executor, placeholder: "имя или фирма")
            if act.checked > 0 {
                PaperLine()
                HStack(alignment: .firstTextBaseline) {
                    Text("Проверено").font(.subheadline).foregroundStyle(PaperTone.muted)
                    Spacer(minLength: 8)
                    Text(String(format: "Пунктов: %lld · в порядке: %lld".tr, act.checked, act.passed)).font(.subheadline.weight(.semibold))
                }
                .padding(.vertical, 12)
            } else if !act.isSigned {
                // Подписать можно и без чек‑листа, но нули в акте выглядят как «ничего не смотрели».
                PaperLine()
                Button { Haptics.tap(); goCheck() } label: {
                    HStack(spacing: 8) {
                        Text("По чек‑листу ещё не проверяли").font(.subheadline).foregroundStyle(PaperTone.muted)
                        Spacer(minLength: 8)
                        Text("Проверить").font(.subheadline.weight(.semibold)).foregroundStyle(PaperTone.ink).underline()
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if !lines.isEmpty { PaperLine(); remarks(lines, act) }
            if lines.contains(where: { !$0.closed }) { PaperLine(); holding(act, lines) }
            PaperLine(strong: true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Итог").font(.subheadline).foregroundStyle(PaperTone.muted)
                TextField("Итог", text: binding(\.verdict), axis: .vertical).font(.body.weight(.semibold)).foregroundStyle(PaperTone.ink).disabled(act.isSigned)
            }
            .padding(.vertical, 12)
            HStack(alignment: .top, spacing: 10) {
                signBox("Вы — хозяин".tr, data: act.ownerSignature, at: act.ownerSignedAt, waits: act.ownerSignature == nil && !act.isSigned) { sign() }
                signBox(act.executor.isEmpty ? "Мастер".tr : act.executor, data: act.executorSignature, at: act.executorSignedAt,
                        waits: act.ownerSignature != nil && act.executorSignature == nil) { signing = .executor }
            }
        }
    }

    private func masterChip(_ member: ObjectTeamMember, on: Bool) -> some View {
        Button {
            Haptics.selection()
            act?.executor = member.name
            act?.executorID = member.id
        } label: {
            Text(member.name).font(.subheadline.weight(.semibold)).lineLimit(1).padding(.horizontal, 15).frame(minHeight: 44).maketChoice(on)
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func field(_ title: String, text key: WritableKeyPath<RoomAcceptanceAct, String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.tr).font(.subheadline).foregroundStyle(PaperTone.muted)
            TextField(text: binding(key), axis: .vertical) { Text(placeholder.tr).foregroundStyle(PaperTone.muted) }
                .font(.body.weight(.medium)).foregroundStyle(PaperTone.ink).disabled(act?.isSigned ?? false)
        }
        .padding(.vertical, 12).frame(minHeight: 48)
    }

    private func binding(_ key: WritableKeyPath<RoomAcceptanceAct, String>) -> Binding<String> {
        Binding(get: { act?[keyPath: key] ?? "" }, set: { value in
            guard let now = act, !now.isSigned, now[keyPath: key] != value else { return }
            act?[keyPath: key] = value
            if key == \RoomAcceptanceAct.executor { act?.executorID = store.projectTeam.first { ContractorKit.same($0.name, value) }?.id }
        })
    }

    private func remarks(_ lines: [ActLine], _ act: RoomAcceptanceAct) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: "Замечания".tr + ": \(lines.count)").font(.subheadline).foregroundStyle(PaperTone.muted)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "\(line.number). " + line.title).font(.body.weight(.medium))
                    let caption = line.caption(whole: act.roomID == nil)
                    if !caption.isEmpty { Text(caption).font(.subheadline).foregroundStyle(line.closed ? PaperTone.green : PaperTone.muted) }
                    let photos = [line.before, line.after].compactMap { $0 }
                    if !photos.isEmpty { WorksPhotos(ids: photos, columns: 3, height: 86, about: String(format: "замечание №%1$lld «%2$@»".tr, line.number, line.title)) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 12)
    }

    /// Что исправить, к какому дню и сколько удержать до этого. Сумму предлагаем, меняет её человек.
    private func holding(_ act: RoomAcceptanceAct, _ lines: [ActLine]) -> some View {
        let open = lines.filter { !$0.closed }, due = open.compactMap(\.due).max(), sum = act.hold ?? store.suggestedHold(act)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: due.map { String(format: "Исправить до %@".tr, WorksWaiting.day($0)) } ?? "Исправить".tr).font(.subheadline).foregroundStyle(PaperTone.muted)
                Spacer(minLength: 8)
                Text(verbatim: "\(open.count)").font(.subheadline.weight(.semibold))
            }
            HStack(alignment: .firstTextBaseline) {
                Text("Удержать до исправления").font(.subheadline).foregroundStyle(PaperTone.muted)
                Spacer(minLength: 8)
                if act.isSigned {
                    Text(verbatim: (act.hold ?? 0) > 0 ? CalculationEngine.money(act.hold ?? 0) : "нет".tr).font(.subheadline.weight(.semibold))
                } else {
                    TextField(text: Binding(get: { sum.map { String(Int(min($0, 999_999_999))) } ?? "" }, set: { self.act?.hold = Double(String($0.filter(\.isNumber).prefix(9))) ?? 0 })) { Text("сумма").foregroundStyle(PaperTone.muted) }
                        .keyboardType(.numberPad).multilineTextAlignment(.trailing).font(.body.weight(.semibold)).foregroundStyle(PaperTone.ink).frame(width: 120)
                    Text(verbatim: CalculationEngine.currencySymbol).font(.body.weight(.semibold))
                }
            }
            .frame(minHeight: 44)
            if !act.isSigned, act.hold == nil, sum != nil { Text("Предложили по платежу этому мастеру: поменяйте, как договоритесь.").font(.footnote).foregroundStyle(PaperTone.muted) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
    }

    /// Место подписи на листе: пусто — распишитесь здесь, есть — сама подпись и время.
    private func signBox(_ name: String, data: Data?, at: Date?, waits: Bool, sign: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button { if waits { Haptics.tap(); sign() } } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    shape.fill(Color.white)
                    shape.strokeBorder(waits ? PaperTone.ink : PaperTone.line, style: StrokeStyle(lineWidth: waits ? 1.5 : 1, dash: data == nil ? [5, 4] : []))
                    if let data, let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFit().padding(8)
                    } else {
                        Text(waits ? "Распишитесь здесь" : "ждём подпись").font(.footnote).foregroundStyle(PaperTone.muted).multilineTextAlignment(.center).padding(8)
                    }
                }
                .frame(height: 92)
                Text(verbatim: name).font(.subheadline.weight(.semibold)).foregroundStyle(PaperTone.ink).lineLimit(2)
                if let at { Text(verbatim: at.formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundStyle(PaperTone.muted) }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Не .disabled: тот бледнит и слова, «ждём подпись» было не прочесть.
        .allowsHitTesting(waits)
        .accessibilityElement(children: .combine)
        .accessibilityRemoveTraits(waits ? [] : .isButton)
        .accessibilityLabel(Text(verbatim: name + ", " + (at.map { String(format: "подписано %@".tr, $0.formatted(date: .abbreviated, time: .shortened)) } ?? "ждём подпись".tr)))
    }

    // MARK: Что дальше

    /// Ближайший платёж этого мастера; нет его — раздел «Платежи», а удержание осталось только на бумаге: об этом говорим.
    private func next(_ act: RoomAcceptanceAct) -> some View {
        let line = store.actPayment(act), stage = line?.stage
        let isPlaced = store.paymentStages.contains { $0.actIDs?.contains(act.id) == true }
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Что дальше")
            MaketActionGroup {
                MaketActionRow(symbol: "banknote", title: "Отметить оплату", detail: stage.map { $0.payee.isEmpty ? $0.title.tr : $0.title.tr + " · " + $0.payee } ?? "раздел «Платежи»", clip: "pay") {
                    if let line {
                        store.holdPayment(line, by: act)
                        open(.payment(line.id))
                    } else { open(.payments) }
                }
            }
            if line == nil, !isPlaced, (act.hold ?? 0) > 0 {
                Text("Платежа этому мастеру нет, поэтому удержание записано только в акте.").captionStyle()
            }
        }
    }

    // MARK: Жёлтая кнопка

    @ViewBuilder private func footer(_ act: RoomAcceptanceAct) -> some View {
        if act.signedByBoth {
            PrimaryButton(title: sending ? "Готовим акт…" : "Отправить акт", icon: "paperplane.fill") { AcceptanceActPDF.share(act, store: store, busy: $sending) }.disabled(sending)
        } else if act.ownerSignature != nil {
            PrimaryButton(title: "Дать подписать мастеру", icon: "signature") { signing = .executor }
            Text("Передайте телефон мастеру — он распишется пальцем.").captionStyle().multilineTextAlignment(.center)
        } else {
            PrimaryButton(title: "Подписать", icon: "signature") { sign() }
        }
    }

    /// Перед подписью — свежий акт и вопрос, если комнату не проверяли или есть «Не принимать».
    private func sign() {
        fresh()
        guard let act, !act.signedByBoth else { return }
        if act.ownerSignature != nil { signing = .executor; return }
        if !act.isSigned, let ask = state.signQuestion {
            question = ask
            asking = true
        } else { signing = .owner }
    }

    private var questionTitle: String {
        switch question {
        case .rejects: return "Подписать акт «Не принято»?".tr
        case .unfinished: return "Подписать, не закончив проверку?".tr
        case .notChecked, nil: return "Подписать без проверки?".tr
        }
    }

    private var questionText: String {
        switch question {
        case .rejects(let count): return String(format: "Замечаний «Не принимать»: %lld. Пока их не исправят, работа не принята.".tr, count)
        case .unfinished(let done, let total): return String(format: "Проверено по списку: %lld из %lld.".tr, done, total)
        case .notChecked, nil: return "Чек‑лист займёт пять минут — потом спорить будет сложнее.".tr
        }
    }

    @ViewBuilder private var questionButtons: some View {
        switch question {
        case .rejects:
            Button("Подписать «Не принято»", role: .destructive) { signing = .owner }
            Button("Открыть замечания") { open(.remarks) }
        case .unfinished:
            Button("Продолжить проверку") { goCheck() }
            Button("Подписать так") { signing = .owner }
        case .notChecked, nil:
            Button((act?.roomID ?? room) == nil ? "Начать проверку" : "Проверить комнату") { goCheck() }
            Button("Осмотрел сам, замечаний нет") {
                store.lookedAround(state.place)
                fresh()
                signing = .owner
            }
        }
        Button("Отмена", role: .cancel) {}
    }

    private func goCheck() { if fromList { dismiss() } else { checking = true } }

    private func signature(_ signer: ActSigner) -> some View {
        let name = act?.executor ?? ""
        let title = signer == .owner ? "Ваша подпись".tr : (name.isEmpty ? "Подпись мастера".tr : String(format: "Подпись: %@".tr, name))
        return SignatureSheet(title: title) { png in
            guard let now = act else { return }
            let signed = store.signAct(now, by: signer, png: png)
            act = signed
            if signed.signedByBoth || signer == .owner { renewedRaw = RenewedAcceptance.removing(signed.roomID?.uuidString ?? "whole", from: renewedRaw) }
            Haptics.success()
        }
        .presentationDetents([.medium, .large])
    }
}

extension ActSigner: Identifiable { var id: String { rawValue } }

/// Подпись пальцем: белый лист, тёмный штрих; «Готово» отдаёт PNG.
struct SignatureSheet: View {
    let title: String
    var done: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var strokes: [[CGPoint]] = []
    @State private var current: [CGPoint] = []

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                GeometryReader { proxy in
                    ZStack {
                        RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Color.white)
                        RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1)
                        Rectangle().fill(Theme.Day.faint.opacity(0.4)).frame(height: 1).offset(y: proxy.size.height * 0.25)
                        Path { path in
                            for stroke in strokes + [current] { add(stroke, to: &path) }
                        }
                        .stroke(Theme.Day.ink, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                        if strokes.isEmpty && current.isEmpty {
                            Text("Распишитесь пальцем").foregroundStyle(Theme.Day.faint)
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { current.append($0.location) }
                        .onEnded { _ in strokes.append(current); current = [] })
                    .onAppear { size = proxy.size }
                    .onChange(of: proxy.size) { _, new in size = new }
                }
                .frame(height: 220)
                MaketLink("Стереть", chevron: false) { strokes = []; current = [] }.disabled(strokes.isEmpty)
            }
            .padding(20)
            .screenBackground()
            .pageTitle(Text(title))
            .holdsScreen(!strokes.isEmpty)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") {
                        if let data = render() { done(data); Haptics.success() }
                        dismiss()
                    }
                    .disabled(strokes.isEmpty)
                }
            }
        }
    }

    @State private var size: CGSize = CGSize(width: 320, height: 220)

    private func add(_ stroke: [CGPoint], to path: inout Path) {
        guard let first = stroke.first else { return }
        path.move(to: first)
        if stroke.count == 1 { path.addLine(to: CGPoint(x: first.x + 0.5, y: first.y + 0.5)) }
        for point in stroke.dropFirst() { path.addLine(to: point) }
    }

    /// PNG штриха на прозрачном фоне.
    private func render() -> Data? {
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            cg.setStrokeColor(UIColor(Theme.Day.ink).cgColor)
            cg.setLineWidth(3)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            for stroke in strokes {
                guard let first = stroke.first else { continue }
                cg.move(to: first)
                if stroke.count == 1 { cg.addLine(to: CGPoint(x: first.x + 0.5, y: first.y + 0.5)) }
                for point in stroke.dropFirst() { cg.addLine(to: point) }
                cg.strokePath()
            }
        }
        return image.pngData()
    }
}

/// Файлы приёмки рисуются в фоне: два десятка снимков — не мгновение, экран при этом живой.
private enum ActFile {
    @MainActor private static var isMaking = false

    /// Готовый файл — в «Отправить»; не получилось — говорим почему, а не молчим. Второе нажатие второго файла не начинает.
    @MainActor static func share(busy: Binding<Bool>? = nil, _ make: @escaping @MainActor () async -> URL?) {
        guard !isMaking else { return }
        isMaking = true
        busy?.wrappedValue = true
        Task {
            let url = await make()
            isMaking = false
            busy?.wrappedValue = false
            if let url { ContactActions.share([url]) } else { HelperCenter.shared.failed(ActFileError.noSpace) }
        }
    }

    /// Снимок размера печати и снова в JPEG: иначе он ляжет в PDF без сжатия, и такой файл не отправить.
    static func picture(_ file: URL) -> UIImage? {
        ReelImages.downsample(file, maxPixel: 1200).flatMap { UIImage(cgImage: $0).jpegData(compressionQuality: 0.8) }.flatMap(UIImage.init(data:))
    }
}

/// PDF акта приёмки: состав, итог, замечания с фото и подписи. Всегда светлый — как на печати.
enum AcceptanceActPDF {
    /// «Отправить акт». `busy` — кнопка, которая ждёт файл.
    @MainActor static func share(_ act: RoomAcceptanceAct, store: AppStore, busy: Binding<Bool>? = nil) {
        ActFile.share(busy: busy) { await make(act: act, store: store) }
    }

    /// Замечания — какими были в день подписи (`lines(of:)`). Без подписей файл так и называется: черновик. `object` — чей акт,
    /// если открыт не этот объект («Выгрузить всё»): имя, адрес, замечания и фото берём у него.
    @MainActor static func make(act: RoomAcceptanceAct, store: AppStore, object: ProjectWorkspace? = nil) async -> URL? {
        let works = object.map { $0.works ?? ObjectWorks() } ?? store.objectWorks
        let photos = object?.projectPhotos ?? store.projectPhotos
        let place = object.flatMap { store.objectName($0.id) } ?? store.projectDisplayName
        let address = (object?.passport ?? store.passport).address
        let rows = works.lines(of: act).map { line in
            (line: line, shots: [line.before, line.after].compactMap { id in photos.first { $0.id == id }.flatMap(store.projectPhotoURL) })
        }
        return try? await SendRunner.background { draw(act, rows, place: place, address: address) }
    }

    private static func draw(_ act: RoomAcceptanceAct, _ rows: [(line: ActLine, shots: [URL])], place: String, address: String) -> URL? {
        let name = act.isSigned ? "Акт приёмки".tr : "Черновик акта".tr
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 40
        let safe = act.room.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        let url = ExportFiles.url([name, safe].filter { !$0.isEmpty }.joined(separator: "-") + ".pdf")
        let ink = UIColor(Theme.paperInk), muted = UIColor(Theme.paperMuted)
        func attrs(_ size: CGFloat, _ weight: UIFont.Weight, _ color: UIColor) -> [NSAttributedString.Key: Any] {
            [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
        }
        func draw(_ text: String, _ y: inout CGFloat, size: CGFloat = 12, weight: UIFont.Weight = .regular, color: UIColor? = nil, height: CGFloat = 18) {
            // Длинный итог или список работ занимает столько строк, сколько нужно, — в подписанном акте ничего не обрезано.
            let style = attrs(size, weight, color ?? ink), width = page.width - margin * 2
            let need = (text as NSString).boundingRect(with: CGSize(width: width, height: 600), options: .usesLineFragmentOrigin, attributes: style, context: nil).height
            let tall = max(height, ceil(need))
            (text as NSString).draw(in: CGRect(x: margin, y: y, width: width, height: tall), withAttributes: style)
            y += tall + 4
        }
        do {
            try UIGraphicsPDFRenderer(bounds: page).writePDF(to: url) { context in
                context.beginPage()
                var y = margin
                draw("Акт приёмки работ".tr, &y, size: 20, weight: .semibold, height: 28)
                let when = act.signedAt.map { $0.formatted(date: .long, time: .omitted) } ?? "не подписан".tr
                let head = [act.room, place, address, when].filter { !$0.isEmpty }
                draw(head.joined(separator: " · "), &y, size: 11, color: muted)
                if act.refused { draw("Работа не принята".tr, &y, weight: .semibold) }
                y += 8
                draw(String(format: "Работы: %@".tr, act.works.isEmpty ? "—" : act.works), &y)
                draw(String(format: "Мастер: %@".tr, act.executor.isEmpty ? "—" : act.executor), &y)
                draw(String(format: "Проверено пунктов: %lld, в порядке: %lld".tr, act.checked, act.passed), &y)
                draw(act.verdict, &y, weight: .semibold, height: 36)
                if let hold = act.hold, hold > 0, rows.contains(where: { !$0.line.closed }) {
                    draw(String(format: "Удержать до исправления замечаний: %@".tr, CalculationEngine.money(hold)), &y, weight: .semibold)
                }
                y += 6
                for (line, shots) in rows {
                    if y > page.height - 260 { context.beginPage(); y = margin }
                    draw(String(format: "Замечание %lld: %@".tr, line.number, line.title), &y, weight: .semibold)
                    let caption = line.caption(whole: act.roomID == nil)
                    if !caption.isEmpty { draw(caption, &y, size: 11, color: muted) }
                    var x = margin
                    for shot in shots {
                        autoreleasepool {
                            guard let image = ActFile.picture(shot) else { return }
                            let frame = CGRect(x: x, y: y, width: 150, height: 112)
                            context.cgContext.saveGState()
                            UIBezierPath(roundedRect: frame, cornerRadius: 6).addClip()
                            let k = max(frame.width / image.size.width, frame.height / image.size.height)
                            image.draw(in: CGRect(x: frame.midX - image.size.width * k / 2, y: frame.midY - image.size.height * k / 2,
                                                  width: image.size.width * k, height: image.size.height * k))
                            context.cgContext.restoreGState()
                            x += 160
                        }
                    }
                    if x > margin { y += 120 }
                }
                if y > page.height - 170 { context.beginPage(); y = margin }
                y = max(y + 10, page.height - 170)
                let half = (page.width - margin * 2 - 20) / 2
                for (index, item) in [("Хозяин".tr, act.ownerSignature, act.ownerSignedAt), (act.executor.isEmpty ? "Мастер".tr : act.executor, act.executorSignature, act.executorSignedAt)].enumerated() {
                    let x = margin + CGFloat(index) * (half + 20)
                    if let data = item.1, let image = UIImage(data: data) {
                        // Подпись — в своих пропорциях: сплющенная не похожа на настоящую.
                        let k = min(half / max(image.size.width, 1), 70 / max(image.size.height, 1))
                        image.draw(in: CGRect(x: x, y: y + 70 - image.size.height * k, width: image.size.width * k, height: image.size.height * k))
                    }
                    UIColor(Theme.paperStroke).setFill()
                    UIRectFill(CGRect(x: x, y: y + 74, width: half, height: 1))
                    let caption = item.0 + (item.2.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "")
                    (caption as NSString).draw(in: CGRect(x: x, y: y + 80, width: half, height: 16), withAttributes: attrs(10, .regular, muted))
                }
                (String(format: "Подготовлено в приложении «%@»".tr, Brand.name) as NSString)
                    .draw(in: CGRect(x: margin, y: page.height - 34, width: page.width - margin * 2, height: 14), withAttributes: attrs(8, .regular, muted))
            }
            return url
        } catch {
            return nil
        }
    }
}

/// «Список дефектов»: проверки с фото и нормами и замечания, записанные руками. Это не акт — подписей двух сторон в нём нет.
enum DefectListPDF {
    @MainActor static func share(checks: [AcceptanceCheck], remarks: [Remark]? = nil, store: AppStore) {
        let known = Set(checks.compactMap(\.remarkID))
        let own = (remarks ?? store.objectWorks.remarks).filter { !known.contains($0.id) }.sorted { $0.number < $1.number }
        let rows = own.map { (remark: $0, place: [store.roomName(of: $0), $0.place].filter { !$0.isEmpty }.joined(separator: ", ")) }
        let used = Set(checks.compactMap(\.photoID) + own.compactMap(\.beforePhoto))
        let shots = Dictionary(store.projectPhotos.filter { used.contains($0.id) }.compactMap { photo in store.projectPhotoURL(photo).map { (photo.id, $0) } }) { first, _ in first }
        let object = store.projectDisplayName
        let head = [store.inObject ? object : "", store.passport.address, Date().formatted(date: .long, time: .shortened)].filter { !$0.isEmpty }.joined(separator: " · ")
        ActFile.share { try? await SendRunner.background { pdf(checks, rows, shots, object: object, head: head) } }
    }

    private static func pdf(_ checks: [AcceptanceCheck], _ remarks: [(remark: Remark, place: String)], _ shots: [UUID: URL], object: String, head: String) -> URL? {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842), m: CGFloat = 40
        let ink = Brand.markInk, muted = UIColor(Theme.Day.muted), danger = UIColor(Theme.Day.danger)
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            var y: CGFloat = 0
            func newPage() { ctx.beginPage(); y = m }
            func text(_ s: String, _ font: UIFont, _ color: UIColor = ink, gap: CGFloat = 4) {
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
                let rect = (s as NSString).boundingRect(with: CGSize(width: page.width - 2 * m, height: 2000), options: .usesLineFragmentOrigin, attributes: attrs, context: nil)
                if y + rect.height > page.height - m { newPage() }
                (s as NSString).draw(in: CGRect(x: m, y: y, width: page.width - 2 * m, height: rect.height + 2), withAttributes: attrs)
                y += rect.height + gap
            }
            func picture(_ id: UUID?) {
                autoreleasepool {
                    guard let image = id.flatMap({ shots[$0] }).flatMap(ActFile.picture) else { return }
                    let w = min(300, page.width - 2 * m), h = w * image.size.height / max(1, image.size.width)
                    if y + h > page.height - m { newPage() }
                    image.draw(in: CGRect(x: m, y: y, width: w, height: h))
                    y += h + 10
                }
            }
            newPage()
            text("Список замечаний".tr, .boldSystemFont(ofSize: 20))
            text(head, .systemFont(ofSize: 11), muted, gap: 12)
            // Номера строк, которые ещё не исправлены: и проверки, и замечания, записанные руками.
            let bad: [Int] = checks.enumerated().filter { $0.element.isOpen }.map { $0.offset + 1 }
            let open: [Int] = remarks.enumerated().filter { !$0.element.remark.isClosed }.map { checks.count + $0.offset + 1 }
            let numbers = bad + open
            text(String(format: "Проверок: %lld. Замечаний: %lld. В норме: %lld.".tr, checks.count, numbers.count, checks.filter(\.ok).count), .systemFont(ofSize: 11), gap: 14)
            for (i, c) in checks.enumerated() {
                text("\(i + 1). \(c.room.tr): \(c.title.tr) — " + (c.ok ? "в норме" : c.fixed ? "исправлено" : "Замечание").tr, .boldSystemFont(ofSize: 11.5), c.ok ? ink : danger)
                if let measure = c.measureText { text(measure, .boldSystemFont(ofSize: 10.5), c.ok ? ink : danger) }
                text(c.detail.tr, .systemFont(ofSize: 10.5))
                if !c.norm.isEmpty { text(String(format: "Норма (справочно): %@".tr, c.norm.tr), .italicSystemFont(ofSize: 9.5), muted) }
                picture(c.photoID)
                y += 6
            }
            for (i, row) in remarks.enumerated() {
                let remark = row.remark, place = row.place
                let state = (remark.isClosed ? "исправлено" : "Замечание").tr
                text("\(checks.count + i + 1). " + [place, remark.title].filter { !$0.isEmpty }.joined(separator: ": ") + " — " + state, .boldSystemFont(ofSize: 11.5), remark.isClosed ? ink : danger)
                if !remark.detail.isEmpty { text(remark.detail, .systemFont(ofSize: 10.5)) }
                picture(remark.beforePhoto)
                y += 6
            }
            y += 10
            if !numbers.isEmpty {
                let list = numbers.map { "\($0)" }.joined(separator: ", ")
                text(String(format: "Требуется устранить замечания № %@ до подписания акта приёма‑передачи или оплаты этапа.".tr, list), .boldSystemFont(ofSize: 11))
            }
            // Откуда числа: лидар (и старые замеры ровности — они все лидаром) или ручные замеры рейкой, уровнем, щупом.
            let byLidar = checks.contains { $0.lidar == true || ($0.kind == .flatness && $0.measure == nil) }
            let byHand = checks.contains { $0.measure != nil && $0.lidar != true }
            let source = [byLidar ? "Измерения ровности выполнены лидаром iPhone (точность ±2 мм) с усреднением; спорные места рекомендуется подтвердить 2‑метровым правилом.".tr : nil,
                          byHand ? "Ручные замеры — рейкой, уровнем или щупом, как указано в пункте.".tr : nil].compactMap { $0 }.joined(separator: " ")
            text((source.isEmpty ? "" : source + " ") + "Пункты СП и ГОСТ приведены справочно: обязательны те требования, что записаны в договоре и проектной документации, — сверьте редакцию норм. Документ — техническое заключение собственника для предъявления замечаний.".tr, .systemFont(ofSize: 9), muted, gap: 20)
            text("Собственник".tr + ": ____________________        " + "Представитель подрядчика или застройщика".tr + ": ____________________", .systemFont(ofSize: 10.5))
            text(String(format: "Подготовлено в приложении «%@»".tr, Brand.name), .systemFont(ofSize: 9), muted)
        }
        // «Ленина 5/1» — косая черта в имени файла стала бы папкой, и акт не сохранился бы.
        let safe = String(object.components(separatedBy: CharacterSet(charactersIn: "/\\:\n")).joined(separator: "-").prefix(80))
        let url = ExportFiles.url("\("Список замечаний".tr) — \(safe.isEmpty ? Brand.name : safe).pdf")
        do { try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]); return url } catch { return nil }
    }
}
