import SwiftUI

// MARK: - «Раздать мастерам»: каждому только его листы
//
// Электрику — розетки, свет и щиток, плиточнику — раскладка. Кому что ушло, приложение помнит: поменяли план — видно, у кого
// листы устарели, и уходят только новые (Core/DrawingHandout). Само окно отправки — системное: приложение выбирает человек.

/// Мастера объекта и чьи это чертежи.
struct DrawingCrew: Equatable {
    let object: UUID?
    /// Квартира целиком или комната.
    let target: String
    let people: [SendPerson]

    /// Кому раздают листы — по порядку работ.
    static let trades: [SendRecipient] = [.master, .electrician, .plumber, .heating, .tiler, .furniture]

    /// Кто из команды: «Иван»; никого — пусто.
    func name(_ who: SendRecipient) -> String { people.first { $0.recipient == who }?.name ?? "" }

    /// «Поменялись 2 листа». Уже переведено.
    static func changed(_ count: Int) -> String { ScreenText.count(count, "Поменялся %@ лист", "Поменялись %@ листа", "Поменялись %@ листов") }
    static func sheets(_ count: Int) -> String { ScreenText.count(count, "%@ лист", "%@ листа", "%@ листов") }
}

struct DrawingHandoutView: View {
    let crew: DrawingCrew
    let object: String
    let project: () -> DrawingProject
    let std: DrawingStandard
    let rooms: Int
    @Binding var handout: DrawingHandout

    @Environment(\.dismiss) private var dismiss
    /// Проект с проводкой и трубами: считается один раз на все наборы.
    @State private var ready: DrawingProject?
    @State private var prints: [DrawingPrinted] = []
    @State private var failed = false
    @State private var attempt = 0
    @State private var busy: SendRecipient?
    @State private var task: Task<Void, Never>?
    @State private var note: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WindowHeader(title: "Раздать мастерам", note: "Каждому только его листы, без цен.")
                if prints.isEmpty { waiting } else {
                    VStack(spacing: 0) {
                        ForEach(trades) { who in
                            row(who)
                            if who != trades.last { Divider().overlay(Theme.hairline).padding(.leading, 64) }
                        }
                    }
                    .padding(.horizontal, 14)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
                if let note { MaketDisabledReason(note, symbol: "exclamationmark.triangle") }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
            .readableWidth()
        }
        .screenBackground()
        .maketPinned { bottom }
        .presentationDetents([.large])
        .task(id: attempt) { await count() }
        .onDisappear { task?.cancel() }
    }

    @ViewBuilder private var waiting: some View {
        if failed {
            VStack(alignment: .leading, spacing: 8) {
                Text("Не удалось собрать листы").font(.headline).foregroundStyle(Theme.ink)
                Button("Повторить") { attempt += 1 }.buttonStyle(.quiet).frame(minHeight: 44)
            }
        } else {
            HStack(spacing: 12) {
                ProgressView().tint(Theme.accent)
                Text("Собираем листы…").font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 120)
        }
    }

    // MARK: Строки

    /// Мастера, для которых в этом объекте есть листы.
    private var trades: [SendRecipient] { DrawingCrew.trades.filter { !own($0).isEmpty } }
    private func own(_ who: SendRecipient) -> [DrawingPrinted] { DrawingHandout.own(who.drawings, prints) }
    private func change(_ who: SendRecipient) -> DrawingHandout.Change? { handout.change(who.rawValue, own(who)) }

    private func row(_ who: SendRecipient) -> some View {
        let change = change(who), name = crew.name(who)
        return Button { Haptics.tap(); send(who) } label: {
            HStack(spacing: 12) {
                Image(systemName: who.symbol).font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                    .frame(width: 44, height: 44).background(Theme.panelRaised, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: name.isEmpty ? who.name.tr : who.name.tr + " · " + name).font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
                    Text(verbatim: state(who, change)).font(.subheadline)
                        .foregroundStyle(change?.isEmpty == false ? Theme.warning : Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if busy == who { ProgressView().tint(Theme.accent) } else {
                    Image(systemName: change?.isEmpty == true ? "checkmark.circle.fill" : "paperplane.fill").font(.body.weight(.semibold))
                        .foregroundStyle(change?.isEmpty == true ? Theme.success : Theme.accent).accessibilityHidden(true)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .disabled(busy != nil)
        .accessibilityHint(Text("Отправить"))
    }

    /// «6 листов», «Отправлено 12 декабря», «Поменялись 2 листа».
    private func state(_ who: SendRecipient, _ change: DrawingHandout.Change?) -> String {
        guard let change, let sent = handout.sent[who.rawValue] else { return DrawingCrew.sheets(own(who).count) }
        if !change.fresh.isEmpty { return DrawingCrew.changed(change.fresh.count) }
        if !change.gone.isEmpty { return "Часть листов больше не нужна".tr }
        return String(format: "Отправлено %@".tr, sent.date.formatted(.dateTime.day().month(.wide)))
    }

    // MARK: Низ

    /// Кому сейчас: сначала у кого листы устарели, потом кому ещё не отправляли.
    private var next: SendRecipient? {
        trades.first { change($0)?.isEmpty == false } ?? trades.first { change($0) == nil }
    }

    @ViewBuilder private var bottom: some View {
        if let next {
            PrimaryButton(title: busy == nil ? next.button : "Собираем листы…", icon: "paperplane.fill") { send(next) }.disabled(busy != nil)
        } else if !prints.isEmpty {
            PrimaryButton(title: "Готово", icon: "checkmark") { dismiss() }
        }
    }

    // MARK: Дела

    private func count() async {
        failed = false
        let make = HouseBuildBox(value: project), std = std
        do {
            let made = try await SendRunner.background { () -> HouseBuildBox<(DrawingProject, [DrawingPrinted])> in
                let project = make.value().withEngineering(std)
                let sheets = try DrawingExport.build(project: project, std: std)
                return HouseBuildBox(value: (project, DrawingExport.prints(sheets, levels: project.levels.count)))
            }.value
            guard !Task.isCancelled else { return }
            ready = made.0
            withAnimation(.snappy) { prints = made.1 }
            failed = made.1.isEmpty
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
        }
    }

    /// Первый раз — весь набор; потом — только поменявшиеся листы. Всё на месте — набор ещё раз, если попросили.
    private func send(_ who: SendRecipient) {
        guard busy == nil, let ready else { return }
        let all = own(who), change = change(who), name = crew.name(who)
        let fresh = change.map { Set($0.fresh.map(\.id)) }, only = fresh?.isEmpty == false ? fresh : nil
        let words: String?
        if let change, !change.isEmpty { words = DrawingHandout.words(change, name: name, object: object) } else {
            words = SendKit.message([.drawings], for: who, name: name, object: object, in: SendContext(rooms: rooms))
        }
        note = nil
        // Листы убрали, новых нет: файла не нужно, хватит сообщения.
        if let change, change.fresh.isEmpty, !change.gone.isEmpty, let words { share([words], who, all); return }
        busy = who
        let box = HouseBuildBox(value: ready), std = std, had = handout.sent[who.rawValue]
        task = Task {
            defer { busy = nil }
            do {
                let url = try await SendRunner.background { try DrawingExport.handout(box.value, std: std, audience: who.drawings, only: only, had: had) }
                guard !Task.isCancelled else { return }
                share([words as Any?, url].compactMap { $0 }, who, all)
            } catch {
                guard !Task.isCancelled else { return }
                note = "Не удалось собрать файл. Попробуйте ещё раз.".tr
            }
        }
    }

    /// Отметка «отправлено» — только когда человек и правда отправил.
    private func share(_ items: [Any], _ who: SendRecipient, _ all: [DrawingPrinted]) {
        ContactActions.share(items) { sent in
            guard sent else { return }
            Haptics.success()
            withAnimation(.snappy) { handout.note(who.rawValue, all) }
            handout.save(crew.object, crew.target)
        }
    }
}
