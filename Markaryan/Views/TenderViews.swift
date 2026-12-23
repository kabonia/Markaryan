import SwiftUI

// MARK: - Запуск тендера из любой сметы

struct TenderStartButton: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = TenderCenter.shared
    let title: String
    var about = ""
    /// Строкой внутри карточки «Что дальше», а не отдельной плашкой.
    var row = false
    let lines: () -> [TenderLineDraft]
    @State private var busy = false
    @State private var createdID: String?
    /// Ошибка этого запуска — только под этой кнопкой (общая ошибка центра не красит другие экраны).
    @State private var error: String?
    @State private var notice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if row {
                MaketActionRow(symbol: "person.3.sequence.fill", title: busy ? "Готовим ссылку…" : "Сравнить цены мастеров",
                               detail: "ссылка 3–5 мастерам: каждый впишет свою цену", clip: "crew") { if !busy { Task { await start() } } }
            } else {
            Button { Task { await start() } } label: {
                HStack(spacing: 12) {
                    GradientIconTile("person.3.sequence.fill", palette: .violet, size: 46)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(busy ? "Готовим тендер…" : "Собрать цены подрядчиков").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        Text("Ссылка 3–5 бригадам: они впишут цену по каждой строке, вы сравните").font(.footnote).foregroundStyle(.white.opacity(0.85))
                    }
                    Spacer(minLength: 0)
                    if busy { ProgressView().tint(.white) } else { Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.white.opacity(0.85)) }
                }
                .padding(14)
                .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 0.8))
            }
            .buttonStyle(PremiumCardPressStyle())
            .disabled(busy)
            }
            if let error { Text(error.tr).font(.footnote).foregroundStyle(Theme.danger) }
            if let notice {
                Label(notice, systemImage: "info.circle").font(.footnote).foregroundStyle(Theme.muted)
            } else if !busy {
                // До отправки: длинная смета уйдёт не целиком — говорим заранее.
                let total = TenderCenter.sendable(lines()).count
                if total > TenderCenter.maxLines {
                    Label(String(format: "В тендер уйдут первые %lld строк из %lld.".tr, TenderCenter.maxLines, total), systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
            }
        }
        .navigationDestination(item: $createdID) { id in TenderDetailView(tenderID: id) }
    }

    private func start() async {
        busy = true
        error = nil
        notice = nil
        defer { busy = false }
        do {
            let made = try await center.create(title: title, about: about, city: store.projectCityOrNil, lines: lines(),
                                               object: store.inObject ? store.activeProjectID : nil)
            Haptics.success()
            if made.total > made.sent {
                notice = String(format: "В тендер ушли первые %lld строк из %lld.".tr, made.sent, made.total)
            }
            createdID = made.id
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Мои тендеры

struct TendersListView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = TenderCenter.shared
    /// Список не загрузился: «Тендеров пока нет» было бы неправдой.
    @State private var failed = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if failed {
                    Label("Тендеры не загрузились: нет связи с сервером. Потяните экран вниз, чтобы повторить.", systemImage: "wifi.slash")
                        .font(.footnote).foregroundStyle(Theme.muted)
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 20)
                }
                if center.tenders.isEmpty {
                    if !failed { emptyState }
                } else {
                    Text("Тендер собирает цены подрядчиков по вашей точной смете: каждый вписывает цену за единицу по строкам, приложение сравнивает и подсказывает, кто честнее.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
                ForEach(center.tenders) { t in
                    NavigationLink { TenderDetailView(tenderID: t.id) } label: {
                        HStack(spacing: 12) {
                            GradientIconTile(t.winner != nil ? "checkmark.seal.fill" : "person.3.sequence.fill", palette: t.winner != nil ? .green : .violet, size: 44)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(t.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                                Text(verbatim: t.winner != nil ? String(format: "Подрядчик выбран: %@".tr, t.winnerBid?.name ?? "")
                                     : String(format: "Предложений: %lld".tr, t.bids.count) + (t.bids.map(\.total).min().map { " · " + String(format: "от %@".tr, CalculationEngine.money($0)) } ?? ""))
                                    .font(.footnote).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                        }
                        .padding(14).softCard(radius: 20)
                    }
                    .buttonStyle(PremiumCardPressStyle())
                }
                // Каталог — только по городу, который выбрал человек (без выбора — не чужой город по умолчанию).
                if let city = store.projectCityOrNil {
                    VerifiedContractorsSection(city: city)
                        .padding(.top, 8)
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground(mesh: false)
        .navigationTitle("Тендеры подрядчиков").navigationBarTitleDisplayMode(.inline)
        .refreshable { failed = !(await center.refresh()) }
        .task { failed = !(await center.refresh()) }
    }

    /// Пусто: что такое тендер и одна главная кнопка — к смете, из которой он собирается.
    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            GradientIconTile("person.3.sequence.fill", palette: .violet, size: 52)
            Text("Тендеров пока нет").font(.title3.weight(.heavy)).tracking(-0.4).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Text("Тендер — это ссылка на вашу смету для 3–5 бригад. Каждая впишет цену по строкам, а приложение сравнит и подскажет, кто честнее.")
                .font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            NavigationLink { DocEstimateHubView() } label: {
                HStack(spacing: 8) {
                    Text("Открыть сметы").font(.headline)
                    Image(systemName: "arrow.right").font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity).frame(minHeight: 54)
                .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(PremiumPressStyle())
            Text("В смете с объёмами работ нажмите «Собрать цены подрядчиков» — тендер появится здесь. Это бесплатно.")
                .font(.footnote).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: Theme.Radius.card)
    }
}

// MARK: - «Проверено замерами»

/// Подрядчики города, которые сами отметили «Показывать меня другим заказчикам» на странице тендера и прошли приёмку
/// по замерам. Рейтинг — доля проверок лидаром в норме, а не отзывы. Нет связи или никого нет — секция не видна.
struct VerifiedContractorsSection: View {
    let city: String
    var trade: Trade? = nil
    @ObservedObject private var book = ContactsBook.shared
    @State private var list: [VerifiedContractor] = []

    init(city: String, trade: Trade? = nil) {
        self.city = city
        self.trade = trade
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !list.isEmpty {
                SectionHeader("Проверено замерами")
                Text("Рейтинг по замерам приёмки, а не по отзывам. Подрядчики сами согласились на показ своих контактов.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                ForEach(list) { c in row(c) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: city + "|" + (trade?.rawValue ?? "")) {
            list = await TenderCenter.shared.directory(city: city, trade: trade?.rawValue)
        }
    }

    private func row(_ c: VerifiedContractor) -> some View {
        let share = c.rating.share ?? 0
        let trades = (c.trades ?? []).compactMap(Trade.init(rawValue:))
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: c.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                if let company = c.company, !company.isEmpty { Text(verbatim: company).font(.footnote).foregroundStyle(Theme.muted) }
                if !trades.isEmpty {
                    Text(verbatim: trades.map { $0.title.tr }.joined(separator: ", ")).font(.footnote).foregroundStyle(Theme.muted).lineLimit(2)
                }
            }
            Label(String(format: "%lld %% проверок в норме · объектов: %lld".tr, Int((share * 100).rounded()), c.rating.objects), systemImage: "ruler.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(share >= 0.9 ? Theme.success : share >= 0.7 ? Theme.gold : Theme.danger)
            HStack(spacing: 10) {
                ContactActionsMenu(name: c.name, phone: c.phone, telegram: nil,
                                   message: String(format: "Здравствуйте, %@! Нашёл вас в каталоге «Проверено замерами» приложения %@. Нужно посчитать работы — удобно обсудить?".tr, c.name, Brand.name))
                if TenderContactSaver.isSaved(c.phone, in: book.contacts) {
                    Label("В моих мастерах", systemImage: "checkmark.circle.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.success)
                } else {
                    Button {
                        TenderContactSaver.save(name: c.name, company: c.company, phone: c.phone, trades: trades,
                                                note: "Каталог «Проверено замерами»".tr, ref: c.id)
                        Haptics.success()
                    } label: {
                        Label("В мои мастера", systemImage: "person.crop.circle.badge.plus").font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                }
                if let s = c.contractorUrl, let url = URL(string: s) {
                    Link(destination: url) { Label("Замеры", systemImage: "ruler").font(.footnote.weight(.semibold)) }
                        .accessibilityLabel(Text("Рейтинг по замерам на сайте"))
                }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 18)
    }
}

/// Подрядчик тендера или каталога → «Мои мастера и магазины» (книга только на этом iPhone, без дублей по номеру).
@MainActor
private enum TenderContactSaver {
    static func isSaved(_ phone: String, in contacts: [CraftContact]) -> Bool {
        guard let key = PhoneRU.normalize(phone) else { return false }
        return contacts.contains { $0.phoneKey == key }
    }

    static func save(name: String, company: String?, phone: String, trades: [Trade], note: String, ref: String, quote: CraftQuote? = nil) {
        var contact = CraftContact()
        contact.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let firm = company?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        contact.company = firm.isEmpty ? nil : firm
        contact.role = firm.isEmpty ? .master : .brigade
        contact.trades = trades
        contact.phone = PhoneRU.normalize(phone) ?? phone
        contact.note = note
        contact.source = "tender"
        contact.sourceRef = ref
        if let quote { contact.quotes = [quote] }
        ContactsBook.shared.upsert(contact)
    }

    /// Специальности подрядчика: что он отметил сам, иначе — по строкам сметы (две самые частые).
    static func trades(of bid: TenderBid, in tender: Tender) -> [Trade] {
        let declared = (bid.trades ?? []).compactMap(Trade.init(rawValue:))
        if !declared.isEmpty { return declared }
        var counts: [Trade: Int] = [:]
        for line in tender.lines { counts[Trade.classify(line.name), default: 0] += 1 }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue }.prefix(2).map(\.key)
    }
}

// MARK: - Сравнение предложений

struct TenderDetailView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = TenderCenter.shared
    @ObservedObject private var book = ContactsBook.shared
    let tenderID: String
    @State private var byLines = false
    @State private var confirm: TenderBid?
    @State private var reviewed: TenderRating?
    /// Согласие заказчика показать итог на странице подрядчика (`publish`); без него — только рейтинг.
    @State private var reviewConsent = false
    /// Перерисовка в момент, когда сервер начинает принимать приёмку: кнопка появляется сама.
    @State private var clock = Date()
    /// Тендера нет на сервере (удалён или открыт на другом устройстве) — два ответа «не найден» подряд.
    @State private var notFound = false
    @State private var notice: String?
    private var tender: Tender? { center.tenders.first { $0.id == tenderID } }

    var body: some View {
        ScrollView {
            if let t = tender {
                VStack(alignment: .leading, spacing: 14) {
                    header(t)
                    if t.bids.isEmpty { waiting(t) } else {
                        Picker("", selection: $byLines) { Text("Предложения").tag(false); Text("По строкам").tag(true) }.pickerStyle(.segmented)
                        if byLines { linesTable(t) } else {
                            ForEach(t.bids.sorted { $0.total < $1.total }) { b in bidCard(b, in: t) }
                        }
                    }
                    if let notice { Label(notice, systemImage: "checkmark.circle.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.success) }
                    if let w = t.winnerBid { afterWork(t, winner: w) }
                    if let e = center.error { Text(e.tr).font(.footnote).foregroundStyle(Theme.danger) }
                }
                .padding(20)
                .animation(.spring(response: 0.4, dampingFraction: 0.85), value: byLines)
            } else if notFound {
                VStack(spacing: 10) {
                    Image(systemName: "questionmark.folder").font(.largeTitle).foregroundStyle(Theme.muted).accessibilityHidden(true)
                    Text("Тендер не найден").font(.headline).foregroundStyle(Theme.ink)
                    Text("Его нет на сервере: тендер удалён или создан на другом устройстве.").font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.top, 60).padding(.horizontal, 24)
            } else {
                // Тендера ещё нет в памяти: без сети — причина под колёсиком (потяните вниз, чтобы повторить), а не вечная загрузка.
                VStack(spacing: 12) {
                    ProgressView()
                    if let e = center.error {
                        Text(e.tr).font(.footnote).foregroundStyle(Theme.danger).multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity).padding(.top, 60).padding(.horizontal, 24)
            }
        }
        .screenBackground(mesh: false)
        .navigationTitle("Тендер").navigationBarTitleDisplayMode(.inline)
        .refreshable { _ = await center.load(tenderID) }
        .task { await poll() }
        .confirmationDialog("Выбрать «\(confirm?.name ?? "")»? Тендер закроется, сумма попадёт в бюджет объекта.", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            Button("Выбрать подрядчика") { if let b = confirm, let t = tender { Task { await choose(b, t) } } }
            Button("Отмена", role: .cancel) { confirm = nil }
        }
    }

    /// Пока ждём предложения — один короткий запрос этого тендера раз в 20 с (не весь список). «Не найден» дважды
    /// подряд — показываем это и перестаём спрашивать.
    private func poll() async {
        var misses = 0
        while !Task.isCancelled {
            let result = await center.load(tenderID)
            switch result {
            case .found:
                misses = 0
            case .missing:
                misses += 1
                if misses >= 2 { notFound = true; return }
            case .failed:
                break
            }
            if tender?.winner != nil { return }
            try? await Task.sleep(for: .seconds(misses > 0 ? 3 : 20))
        }
    }

    /// «12 строк · 3 предложения» — по‑русски со склонением, на других языках — «Lines: 12 · bids: 3».
    private static func counts(_ t: Tender) -> String {
        guard AppLanguage.isRussian else { return String(format: "Строк: %lld · предложений: %lld".tr, t.lines.count, t.bids.count) }
        return "\(t.lines.count) " + ShoppingText.plural(t.lines.count, "строка", "строки", "строк") + " · "
            + "\(t.bids.count) " + ShoppingText.plural(t.bids.count, "предложение", "предложения", "предложений")
    }

    private func header(_ t: Tender) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Тендер по точной смете").font(.footnote.weight(.heavy)).foregroundStyle(Theme.goldLight)
            Text(t.title.tr).font(.system(.title3, design: .default, weight: .bold)).foregroundStyle(.white)
            Text(Self.counts(t) + (t.marketTotal.map { " · " + String(format: "рынок ≈ %@".tr, CalculationEngine.money($0)) } ?? ""))
                .font(.footnote).foregroundStyle(.white.opacity(0.85))
            if let total = center.linesInEstimate(of: t) {
                Label(String(format: "В тендер ушли первые %lld строк из %lld — остальные обсудите с выбранным подрядчиком.".tr, t.lines.count, total),
                      systemImage: "exclamationmark.circle")
                    .font(.footnote).foregroundStyle(.white.opacity(0.9))
            }
            if t.winner == nil, let url = URL(string: t.url) {
                ShareLink(item: url, message: Text("Здравствуйте! Прошу посчитать работы по точной смете (объёмы по 3D‑скану): впишите цену за единицу по строкам — это 5 минут.")) {
                    Label("Отправить ссылку подрядчикам", systemImage: "paperplane.fill").font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity).padding(14).background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).foregroundStyle(Theme.Day.accent)
                }
            }
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 0.8))
        .shadow(color: Theme.raisedShadow, radius: 20, x: 0, y: 12)
    }

    private func waiting(_ t: Tender) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Ждём предложения", systemImage: "hourglass").font(.headline)
            Text("Отправьте ссылку 3–5 бригадам — в SMS, Telegram или WhatsApp. Им не нужно приложение: откроется страница со сметой, они впишут цены — предложения появятся здесь сами.")
                .font(.footnote).foregroundStyle(Theme.muted)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 20)
    }

    private func bidCard(_ b: TenderBid, in t: Tender) -> some View {
        let isWinner = t.winner == b.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(b.name.tr).font(.cardTitle).foregroundStyle(Theme.ink)
                    if let c = b.company, !c.isEmpty { Text(c).font(.footnote).foregroundStyle(Theme.muted) }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(CalculationEngine.money(b.total)).font(.system(.title3, weight: .heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                        .contentTransition(.numericText())
                    if t.bestBid?.id == b.id { Text("дешевле всех").font(.footnote.weight(.bold)).foregroundStyle(Theme.success) }
                }
            }
            HStack(spacing: 6) {
                if let v = t.percentToMarket(b) { chip(v > 15 ? String(format: "рынок +%lld %%".tr, v) : v < -25 ? String(format: "ниже рынка на %lld %%".tr, -v) : "в рынке", v > 15 ? Theme.danger : v < -25 ? Theme.gold : Theme.success) }
                if b.missing > 0 { chip(String(format: "без цены: %lld".tr, b.missing), Theme.gold) }
                if let d = b.days { chip(String(format: "%lld дн.".tr, d), Theme.sky) }
                if let w = b.warrantyMonths { chip(String(format: "гарантия %lld мес.".tr, w), Theme.sky) }
            }
            ratingLine(b.rating)
            if let c = b.comment, !c.isEmpty { Text("«\(c)»").font(.footnote).foregroundStyle(Theme.ink) }
            bidActions(b, in: t, isWinner: isWinner)
        }
        .padding(16)
        .softCard()
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(isWinner ? Theme.success : .clear, lineWidth: 2))
    }

    /// Связь с подрядчиком (звонок, SMS, Telegram, WhatsApp, копия), «В мои мастера» и выбор. В сообщении — только
    /// его собственная цена: рыночную оценку подрядчику не показываем.
    private func bidActions(_ b: TenderBid, in t: Tender, isWinner: Bool) -> some View {
        let message = String(format: "Здравствуйте, %@! Вы прислали цену %@ по смете «%@» в приложении %@. Хочу обсудить состав работ и сроки.".tr,
                             b.name, CalculationEngine.money(b.total), t.title, Brand.name)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ContactActionsMenu(name: b.name, phone: b.phone, telegram: nil, message: message)
                if TenderContactSaver.isSaved(b.phone, in: book.contacts) {
                    Label("В моих мастерах", systemImage: "checkmark.circle.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.success)
                } else {
                    Button {
                        let trades = TenderContactSaver.trades(of: b, in: t)
                        TenderContactSaver.save(name: b.name, company: b.company, phone: b.phone, trades: trades,
                                                note: String(format: "Тендер «%@»: %@".tr, t.title, CalculationEngine.money(b.total)), ref: b.contractorId,
                                                quote: CraftQuote(amount: b.total, trade: trades.first, scope: t.title, days: b.days))
                        Haptics.success()
                        notice = "Сохранено в «Мои мастера»".tr
                    } label: {
                        Label("В мои мастера", systemImage: "person.crop.circle.badge.plus").font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                }
            }
            if t.winner == nil {
                Button { confirm = b } label: { SecondaryActionLabel(title: "Выбрать", icon: "checkmark") }
                    .buttonStyle(PremiumPressStyle())
            } else if isWinner {
                Label("Выбран", systemImage: "checkmark.seal.fill").font(.subheadline.weight(.bold)).foregroundStyle(Theme.success).frame(maxWidth: .infinity)
            }
        }
    }

    private func ratingLine(_ r: TenderRating?) -> some View {
        Group {
            if let r, let share = r.share {
                Label(String(format: "По замерам: %lld %% проверок в норме · объектов: %lld".tr, Int((share * 100).rounded()), r.objects), systemImage: "ruler.fill")
                    .foregroundStyle(share >= 0.9 ? Theme.success : share >= 0.7 ? Theme.gold : Theme.danger)
            } else {
                Label("Новый подрядчик — рейтинга по замерам пока нет", systemImage: "sparkle").foregroundStyle(Theme.muted)
            }
        }
        .font(.footnote.weight(.semibold))
    }

    private func chip(_ text: String, _ color: Color) -> some View {
        Text(text.tr).font(.footnote.weight(.bold)).padding(.horizontal, 8).padding(.vertical, 4)
            .background(color.opacity(0.13), in: MaketPlate()).foregroundStyle(color)
    }

    /// По строкам: самая низкая цена — зелёная, выше медианы на 25 % — красная. Цены читаются по позиции строки.
    private func linesTable(_ t: Tender) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(t.lines.enumerated()), id: \.offset) { position, line in
                lineRow(t, line: line, position: position)
                Divider()
            }
        }
        .padding(.horizontal, 16).softCard(radius: 20)
    }

    private func lineRow(_ t: Tender, line: TenderLine, position: Int) -> some View {
        let median = t.medianPrice(at: position)
        let low = t.bids.compactMap { t.price($0, at: position) }.min()
        // По строкам: одной суммой это выражение компилятор Xcode разбирает секундами.
        let amount = HouseTakeoff.fmt(line.quantity, 1) + " " + line.unit.tr
        let market: String? = line.market.map { String(format: "рынок %@ за ед.".tr, CalculationEngine.money($0)) }
        let detail: String = market.map { amount + " · " + $0 } ?? amount
        return VStack(alignment: .leading, spacing: 6) {
            Text(line.name.tr).font(.footnote.weight(.semibold))
            Text(detail).font(.footnote).foregroundStyle(Theme.muted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(t.bids) { b in
                        let p = t.price(b, at: position)
                        let high = p.flatMap { value in median.map { value > $0 * 1.25 } } ?? false
                        let color: Color = p == nil ? Theme.muted : p == low ? Theme.success : high ? Theme.danger : Theme.ink
                        VStack(spacing: 2) {
                            Text(b.name.tr).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                            Text(p.map { CalculationEngine.money($0) } ?? "—").font(.footnote.weight(.bold)).monospacedDigit().foregroundStyle(color)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6).background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
        .padding(.vertical, 10)
    }

    /// После работ: приёмка лидаром → итог в рейтинг подрядчика.
    private func afterWork(_ t: Tender, winner: TenderBid) -> some View {
        // Что уйдёт наружу — видно до отправки: ровно те пункты, по которым сервер сам посчитает «в норме»,
        // и те же числа на кнопке. Фото «дефектов не видно», исправленное и старые замеры без чисел не уходят.
        let sent = acceptanceSent(t)
        let okCount = sent.filter { $0.ok == true }.count
        let defects = sent.filter { $0.kind == AcceptanceItem.defectKind }.count
        // Дата открытия приёмки видна сразу, ещё до замеров, — а не только из ответа сервера.
        let opens = center.reviewOpens(t)
        let reviewLocked = opens.map { $0 > max(clock, Date()) } ?? false
        return VStack(alignment: .leading, spacing: 10) {
            Text("После работ").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
            Text(String(format: "Примите работу с iPhone Pro: ровность стен и пола по нормам и дефекты по фото. Итог уйдёт в рейтинг «%@». Рейтинг по замерам не накрутить отзывами.".tr, winner.name))
                .font(.footnote).foregroundStyle(Theme.muted)
            if let object = center.object(of: t), object != store.activeProjectID, let name = store.objectName(object) {
                // Проверки считаются в объекте тендера: приёмка другого объекта сюда не попадёт.
                Text(String(format: "Тендер — по объекту «%@», а открыт другой. Проверки приёмки считаются в объекте тендера.".tr, name))
                    .font(.footnote).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Button { Haptics.tap(); store.selectProject(object) } label: {
                    SecondaryActionLabel(title: String(format: "Открыть объект «%@»".tr, name), icon: "building.2")
                }
                .buttonStyle(PremiumPressStyle())
            } else {
                // Его работы, сумма, срок и гарантия в договоре уже вписаны.
                NavigationLink { WorkContractView(.tender(t.id), openPayments: { AppNavigator.shared.open(.payments) }) } label: {
                    SecondaryActionLabel(title: "Составить договор", icon: "signature")
                }
                .buttonStyle(PremiumPressStyle())
                NavigationLink { AcceptanceView() } label: { SecondaryActionLabel(title: "Приёмка работ", icon: "checkmark.seal") }
                    .buttonStyle(PremiumPressStyle())
            }
            if let opens, reviewLocked {
                Label {
                    Text(String(format: "Итог можно отправить с %@: сервер принимает приёмку не сразу после выбора подрядчика, а когда работы сделаны.".tr,
                                opens.formatted(date: .long, time: .shortened)))
                        .font(.footnote).foregroundStyle(Theme.ink)
                } icon: { Image(systemName: "calendar").foregroundStyle(Theme.accent) }
            }
            if sent.count >= 3 {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(sent.filter { $0.kind != AcceptanceItem.defectKind }.enumerated()), id: \.offset) { _, item in reviewRow(item) }
                        if defects > 0 {
                            Label {
                                Text(String(format: "Замечания по фото: %lld".tr, defects)).font(.footnote).foregroundStyle(Theme.ink)
                            } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger) }
                        }
                        Text(Units.imperial
                             ? "Уходят только числа: вид проверки, отклонение и допуск. Здесь — в дюймах, на сервер уходят мм. Без фото, адресов, имён и комнат. Исправленные замечания и старые замеры без чисел не отправляются."
                             : "Уходят только числа: вид проверки, отклонение и допуск в мм. Без фото, адресов, имён и комнат. Исправленные замечания и старые замеры без чисел не отправляются.")
                            .captionStyle().fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 6)
                } label: {
                    Text(String(format: ("Что уйдёт: %lld " + ShoppingText.plural(sent.count, "пункт", "пункта", "пунктов")).tr, sent.count))
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .tint(Theme.accent)
                if !reviewLocked {
                    Toggle(isOn: $reviewConsent) {
                        Text(String(format: "Разрешаю показать итог приёмки на странице «%@»".tr, winner.name)).font(.footnote).foregroundStyle(Theme.ink)
                    }
                    .tint(Theme.accent)
                    Text(reviewConsent ? "Итог увидят другие заказчики на странице подрядчика." : "Без галочки итог пойдёт только в рейтинг, на странице подрядчика его не будет.")
                        .captionStyle()
                    Text(String(format: "В норме: %lld из %lld".tr, okCount, sent.count)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Button {
                        let payload = sent.map(\.json)
                        let publish = reviewConsent
                        Task { reviewed = await center.review(t, checks: sent.count, ok: okCount, defects: defects, items: payload, publish: publish); if reviewed != nil { Haptics.success() } }
                    } label: {
                        SecondaryActionLabel(title: "Отправить итог в рейтинг", icon: "star.fill")
                    }
                    .buttonStyle(PremiumPressStyle())
                }
            } else {
                Text(String(format: "Нужно хотя бы 3 проверки в мм или замечания в «Приёмке» этого объекта — сейчас %lld.".tr, sent.count)).font(.footnote).foregroundStyle(Theme.muted)
            }
            if let r = reviewed, let share = r.share {
                Label {
                    Text(String(format: "Рейтинг обновлён: %lld %% в норме".tr, Int((share * 100).rounded()))).font(.footnote).foregroundStyle(Theme.ink)
                } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success) }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 20)
        .task(id: opens) {
            guard let opens, opens > Date() else { return }
            try? await Task.sleep(for: .seconds(opens.timeIntervalSinceNow + 1))
            clock = Date()
        }
    }

    private func acceptanceChecks(_ t: Tender) -> [AcceptanceCheck] { store.acceptanceChecks(of: center.object(of: t)) }

    /// Пункты для сервера: по ним он сам считает «в норме», и приёмка идёт в открытый каталог.
    private func acceptanceSent(_ t: Tender) -> [AcceptanceItem] { AcceptanceMeasure.sendable(acceptanceChecks(t).compactMap(\.item)) }

    /// Строка предпросмотра: значок статуса, вид проверки, «Отклонение … · допуск …» в единицах из «м / ft».
    private func reviewRow(_ item: AcceptanceItem) -> some View {
        let kind = AcceptanceMeasureKind(rawValue: item.kind)
        let per = kind?.perMeter ?? false
        let ok = item.ok ?? false
        return Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(kind?.title.tr ?? item.kind).font(.footnote).foregroundStyle(Theme.ink)
                Text(String(format: "Отклонение %@ · допуск %@".tr, AcceptanceUnits.text(item.deviationMm ?? 0, perMeter: per), AcceptanceUnits.text(item.toleranceMm ?? 0, perMeter: per)))
                    .font(.footnote).monospacedDigit().foregroundStyle(Theme.muted)
            }
        } icon: {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(ok ? Theme.success : Theme.danger)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(ok ? "В норме".tr : "Больше допуска".tr)
    }

    private func choose(_ b: TenderBid, _ t: Tender) async {
        confirm = nil
        guard await center.choose(t, bid: b) else { return }
        // Сумма и подрядчик — в объект, из которого запущен тендер, даже если сейчас открыт другой.
        if let object = center.object(of: t), object != store.activeProjectID, store.objectName(object) != nil {
            SmetaIntentStore.within(object, store: store) { record(b, t) }
        } else {
            record(b, t)
        }
        Haptics.success()
    }

    private func record(_ b: TenderBid, _ t: Tender) {
        let id = "tender-\(t.id)"
        if let i = store.budgetItems.firstIndex(where: { $0.id == id }) { store.budgetItems[i].planned = b.total }
        else { var item = ProjectBudgetItem(id: id, title: String(format: "Подрядчик: %@".tr, b.name)); item.planned = b.total; store.budgetItems.append(item) }
        addToTeam(b, t)
    }

    /// Выбранный подрядчик — в команду объекта, если тендер запущен из этого объекта и его там ещё нет.
    private func addToTeam(_ b: TenderBid, _ t: Tender) {
        guard store.inObject, center.object(of: t) == nil || center.object(of: t) == store.activeProjectID else { return }
        let key = PhoneRU.normalize(b.phone)
        guard !store.projectTeam.contains(where: { member in key != nil && member.phone.flatMap(PhoneRU.normalize) == key }) else { return }
        let firm = b.company?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        store.projectTeam.append(ObjectTeamMember(name: b.name, role: (firm.isEmpty ? ContactRole.master : ContactRole.brigade).rawValue,
                                                  phone: key ?? b.phone, note: String(format: "Подрядчик по тендеру «%@»".tr, t.title)))
        notice = "Добавлен в команду объекта".tr
    }
}

// MARK: - «Сегодня» на главной: что ждёт человека прямо сейчас

/// Переходы держит главная (`open`): иначе экран закрылся бы сам, когда полоса пропадёт (ответ прочитан).
struct TodayStrip: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var support = SupportCenter.shared
    @ObservedObject private var tenders = TenderCenter.shared
    let open: (Action) -> Void

    private struct Item: Identifiable { let id: String; let icon: String; let text: String; let color: Color; let action: Action }
    enum Action: Hashable { case support, tenders, tasks }

    private var items: [Item] {
        var out: [Item] = []
        let waiting = tenders.tenders.filter { $0.winner == nil && !$0.bids.isEmpty }
        if !waiting.isEmpty {
            out.append(Item(id: "tenders", icon: "person.3.sequence.fill", text: String(format: "Предложений подрядчиков: %lld".tr, waiting.reduce(0) { $0 + $1.bids.count }), color: Theme.orange, action: .tenders))
        }
        if support.unread > 0 { out.append(Item(id: "support", icon: "bubble.left.and.bubble.right.fill", text: "Менеджер ответил", color: Theme.sky, action: .support)) }
        let overdue = store.projectTasks.filter { $0.status != .done && ($0.dueDate.map { $0 < Calendar.current.startOfDay(for: Date()).addingTimeInterval(86_400) } ?? false) }
        if !overdue.isEmpty { out.append(Item(id: "tasks", icon: "checklist", text: String(format: "Задач на сегодня: %lld".tr, overdue.count), color: Theme.danger, action: .tasks)) }
        return out
    }

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader("Сегодня")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(items) { item in
                            Button { Haptics.tap(); open(item.action) } label: {
                                Label(item.text.tr, systemImage: item.icon).font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 14).padding(.vertical, 10)
                                    .background(item.color.opacity(0.12), in: MaketPlate())
                                    .foregroundStyle(item.color)
                            }
                            .buttonStyle(PremiumPressStyle())
                            .transition(.scale.combined(with: .opacity))
                        }
                    }
                }
            }
            .animation(.spring(response: 0.45, dampingFraction: 0.8), value: items.map(\.id))
        }
    }
}
