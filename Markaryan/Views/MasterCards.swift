import SwiftUI
import UIKit

// MARK: - Мастера карточками: кто это, что умеет, цена, когда свободен и его настоящие работы
// Свои — из книги и команды, новые — из каталога «Проверено замерами» города. Чего не знаем — не придумываем: «цену спросите», «когда
// свободен, спросите». Работы у своих — из ваших объектов, у чужих — те, что показали принявшие их заказчики.

/// Принятая работа из своих объектов: файлы «было» и «стало» — на этом iPhone.
struct ShownWork: Identifiable, Equatable {
    var id: UUID
    var title: String
    var object: String
    var days: Int
    var price: Double?
    var before: URL?
    var after: URL?
    var date: Date?

    /// Что уходит в каталог: без объекта, адреса и имён.
    var json: [String: Any] {
        var out: [String: Any] = ["title": title, "days": days]
        if let price, price > 0 { out["price"] = Int(price) }
        return out
    }
}

struct MasterCard: Identifiable, Equatable {
    let id: String
    let name: String
    var trades: [Trade] = []
    var company = ""
    var phone: String?
    var telegram: String?
    /// Уже переведено: «свободен с 12 янв.», «занят у вас до 3 февр.»; пусто — не знаем.
    var free = ""
    /// «от 1 400 ₽ за м²»; пусто — не знаем.
    var price = ""
    var rating: TenderRating?
    var stars: Int?
    var own: [ShownWork] = []
    var shown: [ContractorWork] = []
    var contact: CraftContact?
    var catalog: VerifiedContractor?
    var isOwn: Bool { catalog == nil }
}

extension AppStore {
    /// Работы этого человека во всех объектах (или только в одном): сначала те, что можно показать, — с фото.
    func pastWorks(contactID: UUID?, name: String, phone: String? = nil, in object: UUID? = nil) -> [ShownWork] {
        var out: [ShownWork] = []
        let key = phone.flatMap(PhoneRU.normalize)
        for workspace in projectWorkspaces where object == nil || workspace.id == object {
            guard let works = workspace.works else { continue }
            let members = Set((workspace.team ?? []).filter { member in
                contactID != nil && member.contactID == contactID || key != nil && member.phone.flatMap(PhoneRU.normalize) == key || ContractorKit.same(member.name, name)
            }.map(\.id))
            func file(_ id: UUID?) -> URL? { id.flatMap { id in workspace.projectPhotos.first { $0.id == id } }.flatMap { projectPhotoURL($0) } }
            for item in works.schedule where item.kind == .work && item.status == .done && (item.assigneeID.map(members.contains) ?? ContractorKit.same(item.assignee, name)) {
                let calendar = Calendar.current, end = item.doneAt ?? item.end
                let days = max(1, (calendar.dateComponents([.day], from: calendar.startOfDay(for: item.start), to: calendar.startOfDay(for: end)).day ?? 0) + 1)
                let caption = item.title + (item.place.isEmpty ? "" : " · " + item.place), before = AppStore.beforePhoto(item, in: workspace)
                let after = works.handover(item.id)?.photos.first ?? workspace.projectPhotos.filter { $0.caption == caption && $0.id != before }.max { $0.date < $1.date }?.id
                out.append(ShownWork(id: item.id, title: item.titleWithPlace, object: workspace.displayName, days: days, before: file(before), after: file(after), date: end))
            }
        }
        func rank(_ work: ShownWork) -> Int { (work.before == nil ? 1 : 0) + (work.after == nil ? 1 : 0) }
        return out.sorted { rank($0) != rank($1) ? rank($0) < rank($1) : ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    /// До какого дня человек занят в ваших объектах; nil — свободен или дел нет.
    func busyUntil(contactID: UUID?, name: String) -> Date? {
        var last: Date?
        let today = Calendar.current.startOfDay(for: Date())
        for workspace in projectWorkspaces {
            let members = Set((workspace.team ?? []).filter { contactID != nil && $0.contactID == contactID || ContractorKit.same($0.name, name) }.map(\.id))
            for item in workspace.works?.schedule ?? [] where item.kind == .work && item.status != .done && (item.assigneeID.map(members.contains) ?? ContractorKit.same(item.assignee, name)) && item.end >= today {
                last = max(last ?? item.end, item.end)
            }
        }
        return last
    }

    func masterCard(_ contact: CraftContact) -> MasterCard {
        var card = MasterCard(id: "own-" + contact.id.uuidString, name: contact.name, trades: contact.trades, company: contact.company ?? "", phone: contact.phone, telegram: contact.telegram)
        if let busy = busyUntil(contactID: contact.id, name: contact.name) { card.free = String(format: "занят у вас до %@".tr, WorksWaiting.day(busy)) }
        if let quote = contact.datedQuotes.first?.quote { card.price = String(format: "называл %@".tr, CalculationEngine.money(quote.amount)) + (quote.scope.isEmpty ? "" : ": " + quote.scope) }
        card.stars = contact.rating
        card.own = pastWorks(contactID: contact.id, name: contact.name, phone: contact.phone)
        card.contact = contact
        return card
    }

    static func masterCard(_ master: VerifiedContractor) -> MasterCard {
        var card = MasterCard(id: "catalog-" + master.id, name: master.name, trades: (master.trades ?? []).compactMap(Trade.init(rawValue:)), company: master.company ?? "", phone: master.phone)
        let reader = DateFormatter()
        reader.locale = Locale(identifier: "en_US_POSIX")
        reader.dateFormat = "yyyy-MM-dd"
        if let day = master.freeFrom.flatMap(reader.date(from:)) { card.free = day <= Date() ? "свободен сейчас".tr : String(format: "свободен с %@".tr, WorksWaiting.day(day)) }
        if let from = master.priceFrom, from > 0 { card.price = String(format: "от %1$@ за %2$@".tr, CalculationEngine.money(from), master.priceUnit ?? "м²") }
        card.rating = master.rating
        card.shown = master.works ?? []
        card.catalog = master
        return card
    }
}

// MARK: - Колода

/// Одна карточка на экране: вбок — следующий, «Позвать» — сообщение с просьбой приехать.
struct MasterDeck: View {
    let cards: [MasterCard]
    let call: (MasterCard) -> Void
    @State private var at = 0
    @State private var works: MasterCard?
    @Environment(\.dynamicTypeSize) private var type
    /// Листание режет всё, что выше полосы: с крупным шрифтом растёт и она.
    @ScaledMetric(relativeTo: .headline) private var tall: CGFloat = 452

    var body: some View {
        VStack(spacing: 12) {
            if type.isAccessibilitySize { ForEach(cards) { face($0) } } else { pages }
        }
        .onChange(of: cards.map(\.id)) { _, _ in at = 0 }
        .sensoryFeedback(.selection, trigger: at)
        .sheet(item: $works) { MasterWorksSheet(card: $0) }
    }

    @ViewBuilder private var pages: some View {
        TabView(selection: $at) {
            ForEach(cards.indices, id: \.self) { index in face(cards[index]).padding(.horizontal, 4).tag(index) }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(height: max(452, tall))
        if cards.count > 1 {
            HStack(spacing: 6) { ForEach(cards.indices, id: \.self) { Circle().fill($0 == at ? Theme.ink : Theme.track).frame(width: 7, height: 7) } }
                .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: "\(at + 1) / \(cards.count)"))
        }
    }

    private func face(_ card: MasterCard) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                MWAvatar(name: card.name, size: 84)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: card.name).maketFont(26, .semibold, relativeTo: .title).tracking(-0.6).foregroundStyle(Theme.ink).lineLimit(2).minimumScaleFactor(0.7)
                    Text(verbatim: card.trades.isEmpty ? card.company : card.trades.prefix(3).map { $0.title.tr }.joined(separator: ", ")).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            fact("calendar", card.free.isEmpty ? "Когда свободен, спросите".tr : card.free, known: !card.free.isEmpty)
            fact("rublesign", card.price.isEmpty ? "Цену назовёт после осмотра".tr : card.price, known: !card.price.isEmpty)
            if card.isOwn {
                fact("person.crop.circle.badge.checkmark", card.stars.map { String(format: "ваша оценка: %lld из 5".tr, $0) } ?? "ваш мастер".tr, known: true)
            } else if let rating = card.rating, let share = rating.share {
                fact("ruler", String(format: "%lld %% проверок в норме · объектов: %lld".tr, Int((share * 100).rounded()), rating.objects), known: true)
            }
            Spacer(minLength: 0)
            shelf(card)
            PrimaryButton(title: "Позвать посмотреть", icon: "paperplane.fill") { call(card) }
        }
        .padding(18)
        .frame(maxHeight: .infinity, alignment: .top)
        .softCard()
    }

    private func fact(_ symbol: String, _ text: String, known: Bool) -> some View {
        Label { Text(verbatim: text).lineLimit(2) } icon: { Image(systemName: symbol).frame(width: 24) }
            .font(.headline.weight(known ? .semibold : .regular)).foregroundStyle(known ? Theme.ink : Theme.muted)
    }

    /// Две последние работы картинками; нажали — все, с «было» и «стало».
    @ViewBuilder private func shelf(_ card: MasterCard) -> some View {
        let count = card.own.count + card.shown.count
        if count > 0 {
            Button { Haptics.tap(); works = card } label: {
                HStack(spacing: 10) {
                    ForEach(card.own.filter { $0.after != nil }.prefix(2)) { WorkShot(file: $0.after, link: nil).frame(width: 74, height: 74) }
                    ForEach(Array(card.shown.filter { $0.after != nil }.prefix(2)), id: \.self) { WorkShot(file: nil, link: $0.after).frame(width: 74, height: 74) }
                    Text(verbatim: String(format: "Работ: %lld".tr, count)).font(.headline).foregroundStyle(Theme.ink)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
                }
                .frame(minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .accessibilityLabel(Text(verbatim: String(format: "Работ: %lld".tr, count)))
        }
    }
}

/// Снимок работы: файл этого iPhone или картинка каталога.
struct WorkShot: View {
    let file: URL?
    let link: String?
    @State private var image: UIImage?

    var body: some View {
        Theme.panelRaised
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else if let link, let url = URL(string: link) {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let shown): shown.resizable().scaledToFill()
                        case .failure: Image(systemName: "photo").foregroundStyle(Theme.faint)
                        default: ProgressView()
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .task(id: file) {
                guard let file else { return }
                image = await Task.detached(priority: .utility) { (try? Data(contentsOf: file)).flatMap { PhotoQuality.downsample($0, maxPixel: 900) } }.value
            }
            .accessibilityHidden(true)
    }
}

/// Все работы человека: было, стало, сколько длилось и сколько стоило.
struct MasterWorksSheet: View {
    let card: MasterCard
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(card.isOwn ? "Из ваших объектов: фото, которые сняли вы и он." : "Каждую принял заказчик и сам согласился показать. Чужие фото сюда не добавить.").captionStyle()
                    ForEach(card.own) { work in
                        pair(work.title, line(work.object, work.days, work.price, nil), before: (work.before, nil), after: (work.after, nil))
                    }
                    ForEach(card.shown, id: \.self) { work in
                        let checks = work.checks.flatMap { all in work.ok.map { String(format: "в норме %1$lld из %2$lld".tr, $0, all) } }
                        pair(work.title, line(work.city?.tr ?? "", work.days, work.price, checks), before: (nil, work.before), after: (nil, work.after))
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 14)
                .readableWidth()
            }
            .screenBackground()
            .pageTitle(String(format: "Работы: %@".tr, card.name))
            .windowBar { dismiss() }
        }
    }

    private func line(_ place: String, _ days: Int?, _ price: Double?, _ checks: String?) -> String {
        [place, days.map { ScheduleWords.days($0) } ?? "", price.map { CalculationEngine.money($0) } ?? "", checks ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func pair(_ title: String, _ note: String, before: (URL?, String?), after: (URL?, String?)) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if before.0 != nil || before.1 != nil { shot(before, "Было") }
                if after.0 != nil || after.1 != nil { shot(after, "Стало") }
            }
            Text(verbatim: title).font(.headline).foregroundStyle(Theme.ink)
            if !note.isEmpty { Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted) }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .accessibilityElement(children: .combine)
    }

    private func shot(_ image: (URL?, String?), _ word: String) -> some View {
        WorkShot(file: image.0, link: image.1).frame(maxWidth: .infinity).frame(height: 170).overlay(alignment: .bottomLeading) { MaketTag(word, kind: .photo).padding(8) }
    }
}

// MARK: - «Скажите, что сломалось»

/// Сказали или сняли — видно, кто нужен, и что сделать прямо сейчас.
struct TroubleCard: View {
    /// Кто нужен и своими словами — что случилось.
    let found: (Trade, String) -> Void
    @EnvironmentObject private var store: AppStore
    @StateObject private var ear = VoiceCommandRecognizer()
    @ObservedObject private var eyes = TroubleEyes.shared
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var network = AppNetwork.shared
    @Environment(\.openPlace) private var open
    @State private var words = ""
    /// На какие слова ответ ниже; поправили их — он уже не про то.
    @State private var answered: String?
    @State private var trouble: Trouble?
    @State private var camera = false
    @State private var shot: UIImage?
    @FocusState private var typing: Bool

    private var clean: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isAnswered: Bool { answered == clean }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Что случилось?").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
            HStack(spacing: 8) {
                TextField(ear.listening ? "Говорите…" : "Течёт под раковиной", text: $words, axis: .vertical).lineLimit(1...3).font(.body).submitLabel(.search).submits($words, look)
                    .focused($typing).padding(.horizontal, 14).frame(minHeight: 56).fieldSurface(focused: typing)
                // Пусто или уже ответили — говорим, есть новые слова — ищем.
                let search = !ear.listening && !clean.isEmpty && !isAnswered
                Button {
                    Haptics.tap()
                    if ear.listening { ear.stop(); look() } else if search { look() } else { typing = false; words = ""; eyes.clear(); Task { await ear.start() } }
                } label: { Image(systemName: ear.listening ? "stop.fill" : search ? "magnifyingglass" : "mic.fill").font(.title3.weight(.semibold)).frame(width: 56, height: 56).maketActionPlate(true) }
                    .buttonStyle(PressScaleStyle(scale: 0.95)).accessibilityLabel(ear.listening ? "Остановить запись" : search ? "Найти" : "Сказать")
            }
            DictationProblem(voice: ear)
            if isAnswered {
                if let trouble { answer(trouble) }
                else { Text("Не поняли, кто нужен. Выберите ниже или скажите иначе.").font(.subheadline).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true) }
            }
            seeing
        }
        .padding(16).softCard()
        .onChange(of: ear.text) { _, text in if ear.listening { words = text } }
        // Договорили — ответ сам, без второй кнопки.
        .task(id: words) {
            guard ear.listening, clean.count > 4 else { return }
            try? await Task.sleep(for: .milliseconds(1300))
            guard !Task.isCancelled else { return }
            ear.stop()
            look()
        }
        .onAppear { eyes.isShown = true; eyes.collect(); follow(eyes.phase) }
        .onDisappear { eyes.isShown = false; ear.stop() }
        .onChange(of: eyes.phase) { _, phase in follow(phase) }
        .fullScreenCover(isPresented: $camera) { CameraCaptureView(image: $shot).ignoresSafeArea() }
        .onChange(of: shot) { _, image in
            guard let image else { return }
            shot = nil
            eyes.start(image, price: billing.gate(.photoQuestion, online: network.online).price, object: store.activeProjectID)
        }
    }

    /// Снимок: ход, ошибка с повтором или кнопка с ценой.
    @ViewBuilder private var seeing: some View {
        if eyes.busy {
            HStack(alignment: .top, spacing: 10) {
                ProgressView()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Смотрим на фото…").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: AIWait.photoQuestion.text { $0.tr }.leave).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            if case .failed(let reason) = eyes.phase {
                Text(verbatim: reason).font(.subheadline).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
                MaketButton(title: "Повторить", icon: "arrow.clockwise", primary: false, fill: true) { eyes.again() }
            }
            if !(isAnswered && trouble != nil), CameraAccess.ready { photo }
        }
    }

    private var photo: some View {
        let gate = billing.gate(.photoQuestion, online: network.online)
        var topUp = false
        if case .topUp = gate.action { topUp = true }
        return VStack(alignment: .leading, spacing: 6) {
            MaketButton(title: "Снять поломку".tr + " · " + MaketPriceTag.words(gate.price.credits), icon: "camera", primary: false, fill: true) {
                if topUp { open(.credits) } else { camera = true }
            }
            .disabled(!gate.enabled && !topUp)
            if let note = gate.note { Text(verbatim: note).font(.footnote).foregroundStyle(Theme.muted) }
        }
    }

    private func answer(_ trouble: Trouble) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label { Text(verbatim: String(format: "Нужен: %@".tr, trouble.who.tr)).font(.headline) } icon: { Image(systemName: trouble.trade.icon) }.foregroundStyle(Theme.ink)
            if !trouble.first.isEmpty {
                Text(trouble.first.tr).font(trouble.urgent ? .headline : .subheadline).foregroundStyle(trouble.urgent ? Theme.danger : Theme.inkSecondary)
                if trouble.urgent, trouble.trade == .plumber { MaketLink("Что делать по порядку") { open(.handsFree) } }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(trouble.urgent ? Theme.dangerTint : Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
    }

    private func look() {
        typing = false
        guard !clean.isEmpty else { return }
        eyes.clear()
        show(Trouble.find(clean), for: clean)
    }

    private func show(_ next: Trouble?, for said: String) {
        withAnimation(.snappy) { trouble = next; answered = said }
        if let next { Haptics.success(); found(next.trade, said) } else { Haptics.warning() }
    }

    /// По снимку: что сломано — словами, а что сделать сейчас — теми же правилами.
    private func follow(_ phase: TroubleEyes.Phase?) {
        guard case .seen(let seen) = phase else { return }
        let said = seen.what.trimmingCharacters(in: .whitespacesAndNewlines)
        guard answered != said else { return }
        words = said
        show(seen.trouble, for: said)
    }
}

/// Снимок поломки смотрит ИИ, даже если с экрана ушли: вернулись — ответ на месте, второй раз кредиты не тратятся.
@MainActor final class TroubleEyes: ObservableObject {
    enum Phase: Equatable { case looking, seen(Seen), failed(String) }

    struct Seen: Decodable, Equatable {
        var what: String
        var trade: String

        var trouble: Trouble? {
            let said = Trouble.find(what)
            guard let trade = Trade(rawValue: trade), said?.trade != trade else { return said }
            return Trouble(trade: trade, urgent: false, first: "")
        }
    }

    static let shared = TroubleEyes()
    static let tool = "trouble"

    @Published private(set) var phase: Phase?
    /// Карточка на экране: ответ она покажет сама.
    var isShown = false
    private var image: UIImage?
    private var launch: AILaunch?

    var busy: Bool { phase == .looking }

    /// Ответ, который пришёл, пока приложение было закрыто.
    func collect() {
        guard phase == nil, let answer = PaidDelivery.take(tool: Self.tool), let seen = try? JSONDecoder().decode(Seen.self, from: answer.data) else { return }
        phase = .seen(seen)
    }

    func start(_ image: UIImage, price: AIPrice, object: UUID?) {
        guard !busy, !ExampleHouse.shared.stops(.photoQuestion) else { return }
        self.image = image
        launch = AILaunch(.photoQuestion, price: price, place: AIPlace(title: "", planID: nil, objectID: object))
        again()
    }

    /// Тот же снимок: оборвалась связь — и тот же запуск, готовый ответ сервер отдаёт без второй оплаты.
    func again() {
        guard !busy, let image, let launch else { return }
        phase = .looking
        Task {
            do {
                let seen = try await launch.run { try await Self.look(image) }
                phase = .seen(seen)
                guard !isShown else { return }
                UndoCenter.shared.ready(seen.trouble.map { String(format: "Нужен: %@".tr, $0.who.tr) } ?? seen.what) { AppNavigator.shared.open(.findMaster) }
            } catch {
                self.launch = launch.next(after: error)
                phase = .failed(error.localizedDescription)
                Haptics.warning()
                if isShown { HelperCenter.shared.noted(error, action: "Снять поломку") } else { HelperCenter.shared.failed(error, action: "Снять поломку") { self.again() } }
            }
        }
    }

    func clear() { if !busy { (phase, image, launch) = (nil, nil, nil) } }

    private static func look(_ image: UIImage) async throws -> Seen {
        guard let base = AIServerConfig.baseURL else { throw ClaudeError.api("Проверка по фото работает через сервер приложения.") }
        let trades = Trade.allCases.map(\.rawValue)
        let schema: [String: Any] = ["type": "object", "required": ["what", "trade"], "properties": ["what": ["type": "string"], "trade": ["type": "string", "enum": trades]]]
        let system = """
        Человек снял поломку в доме. what — что сломано, одной короткой фразой до 8 слов, на языке интерфейса; trade — какой мастер нужен, из списка.
        Не видно поломки — так и напиши в what. Причину и цену не выдумывай.
        """
        let data = try await ServerAIClient(base: base).structured(system: system, turns: [ClaudeTurn(role: .user, text: "Что сломано и кто нужен? Язык ответа: \(AppLanguage.code).", image: image)],
                                                                   toolName: tool, toolDescription: "Поломка и мастер", schema: schema, maxTokens: 800)
        return try JSONDecoder().decode(Seen.self, from: data)
    }
}

// MARK: - «Показать комнату издалека»

/// Звонок по видео с показом экрана: мастер видит камеру вместе с размерами рулетки. Звонит обычный мессенджер, своего видеозвонка в
/// приложении нет — так и говорим; кому видео неудобно — та же комната ссылкой с размерами.
struct RemoteShowSheet: View {
    var name = ""
    var phone: String?
    var telegram: String?
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        MaketFitSheet {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Показать комнату по видео", note: "Мастер увидит камеру и размеры прямо на картинке")
                MaketStep(1, title: "Позвоните по видео", text: "FaceTime, Telegram или WhatsApp") { call }
                MaketStep(2, title: "Включите показ экрана", text: "Кнопка в самом звонке: «Поделиться экраном»") { EmptyView() }
                MaketStep(3, title: "Откройте рулетку", text: "Меряйте при мастере: он видит то же, что и вы") {
                    MaketButton(title: "Открыть рулетку", icon: "ruler", fill: true) { AppNavigator.shared.open(.ruler) }
                }
                if let room = store.floorPlans.first {
                    MaketActionGroup { MaketActionRow(symbol: "link", title: "Или отправить комнату с размерами", detail: "план и фото, видео не нужно") { AppNavigator.shared.open(.sendRoom(room.id)) } }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
    }

    @ViewBuilder private var call: some View {
        let number = phone.flatMap(PhoneRU.normalize), chat = ContactActions.telegramURL(handle: telegram, phone: phone)
        if number != nil || chat != nil {
            MaketButtonRow {
                if let number, let url = URL(string: "facetime://" + number) { MaketButton(title: "FaceTime", icon: "video", primary: false) { ContactActions.open(url) } }
                if let chat { MaketButton(title: "Telegram", icon: "paperplane", primary: false) { ContactActions.open(chat) } }
            }
        } else { EmptyView() }
    }
}
