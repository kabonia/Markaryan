import SwiftUI

// MARK: - Запуск тендера из любой сметы

struct TenderStartButton: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = TenderCenter.shared
    let title: String
    var about = ""
    let lines: () -> [TenderLineDraft]
    @State private var busy = false
    @State private var created: Tender?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { Task { await start() } } label: {
                HStack(spacing: 12) {
                    GradientIconTile("person.3.sequence.fill", palette: .violet, size: 46)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(busy ? "Готовим тендер…" : "Собрать цены подрядчиков").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        Text("Ссылка 3–5 бригадам: они впишут цену по каждой строке, вы сравните").font(.caption).foregroundStyle(.white.opacity(0.85))
                    }
                    Spacer(minLength: 0)
                    if busy { ProgressView().tint(.white) } else { Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.white.opacity(0.85)) }
                }
                .padding(14)
                .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 0.8))
            }
            .buttonStyle(PremiumCardPressStyle())
            .disabled(busy)
            if let error = center.error { Text(error).font(.caption).foregroundStyle(Theme.danger) }
        }
        .navigationDestination(item: $created) { t in TenderDetailView(tenderID: t.id) }
    }

    private func start() async {
        busy = true
        defer { busy = false }
        let list = lines().filter { $0.quantity > 0 && !$0.name.isEmpty }
        guard !list.isEmpty else { center.error = "В смете нет строк с объёмами."; return }
        if let t = await center.create(title: title, about: about, city: store.projectCity, lines: list, object: store.inObject ? store.activeProjectID : nil) {
            Haptics.success()
            created = t
        }
    }
}

// MARK: - Мои тендеры

struct TendersListView: View {
    @ObservedObject private var center = TenderCenter.shared
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Тендер собирает цены подрядчиков по вашей точной смете: каждый вписывает цену за единицу по строкам, приложение сравнивает и подсказывает, кто честнее.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                if center.tenders.isEmpty {
                    InfoNote(text: "Тендеров пока нет. Запустите его из сметы: «Ведомость» двойника дома, «Смета по документам» или «Смета дома» → «Собрать цены подрядчиков».")
                }
                ForEach(center.tenders) { t in
                    NavigationLink { TenderDetailView(tenderID: t.id) } label: {
                        HStack(spacing: 12) {
                            GradientIconTile(t.winner != nil ? "checkmark.seal.fill" : "person.3.sequence.fill", palette: t.winner != nil ? .green : .violet, size: 44)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(t.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                                Text(t.winner != nil ? "Подрядчик выбран: \(t.winnerBid?.name ?? "")" : "Предложений: \(t.bids.count)" + (t.bids.map(\.total).min().map { " · от \(CalculationEngine.money($0))" } ?? ""))
                                    .font(.caption).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                        }
                        .padding(14).softCard(radius: 20)
                    }
                    .buttonStyle(PremiumCardPressStyle())
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground(mesh: false)
        .navigationTitle("Тендеры подрядчиков").navigationBarTitleDisplayMode(.inline)
        .refreshable { await center.refresh() }
        .task { await center.refresh() }
    }
}

// MARK: - Сравнение предложений

struct TenderDetailView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = TenderCenter.shared
    let tenderID: String
    @State private var byLines = false
    @State private var confirm: TenderBid?
    @State private var reviewed: TenderRating?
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
                    if let w = t.winnerBid { afterWork(t, winner: w) }
                    if let e = center.error { Text(e).font(.caption).foregroundStyle(Theme.danger) }
                }
                .padding(20)
                .animation(.spring(response: 0.4, dampingFraction: 0.85), value: byLines)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
            }
        }
        .screenBackground(mesh: false)
        .navigationTitle("Тендер").navigationBarTitleDisplayMode(.inline)
        .refreshable { await center.refresh() }
        .task {
            await center.refresh()
            // Пока ждём предложения — подтягиваем раз в 20 с.
            while !Task.isCancelled, tender?.winner == nil {
                try? await Task.sleep(for: .seconds(20))
                await center.refresh()
            }
        }
        .confirmationDialog("Выбрать «\(confirm?.name ?? "")»? Тендер закроется, сумма попадёт в бюджет объекта.", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            Button("Выбрать подрядчика") { if let b = confirm, let t = tender { Task { await choose(b, t) } } }
            Button("Отмена", role: .cancel) { confirm = nil }
        }
    }

    private func header(_ t: Tender) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ТЕНДЕР ПО ТОЧНОЙ СМЕТЕ").font(.caption.weight(.heavy)).tracking(1.4).foregroundStyle(Theme.goldLight)
            Text(t.title.tr).font(.system(.title3, design: .default, weight: .bold)).foregroundStyle(.white)
            Text("\(t.lines.count) строк · \(t.bids.count) предложений" + (t.marketTotal.map { " · рынок ≈ \(CalculationEngine.money($0))" } ?? ""))
                .font(.footnote).foregroundStyle(.white.opacity(0.85))
            if t.winner == nil, let url = URL(string: t.url) {
                ShareLink(item: url, message: Text("Здравствуйте! Прошу посчитать работы по точной смете (объёмы по 3D‑обмеру): впишите цену за единицу по строкам — это 5 минут.")) {
                    Label("Отправить ссылку подрядчикам", systemImage: "paperplane.fill").font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity).padding(14).background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).foregroundStyle(Theme.accent)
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
            Text("Отправьте ссылку 3–5 бригадам в WhatsApp или Telegram. Им не нужно приложение: откроется страница со сметой, они впишут цены — предложения появятся здесь сами.")
                .font(.footnote).foregroundStyle(Theme.muted)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 20)
    }

    private func bidCard(_ b: TenderBid, in t: Tender) -> some View {
        let best = t.bids.map(\.total).min() ?? b.total
        let isWinner = t.winner == b.id
        let vsMarket = t.marketTotal.map { (b.total / max(1, $0) - 1) * 100 }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(b.name.tr).font(.cardTitle).foregroundStyle(Theme.ink)
                    if let c = b.company, !c.isEmpty { Text(c).font(.caption).foregroundStyle(Theme.muted) }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(CalculationEngine.money(b.total)).font(.system(.title3, weight: .heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                        .contentTransition(.numericText())
                    if b.total == best && t.bids.count > 1 { Text("дешевле всех").font(.caption2.weight(.bold)).foregroundStyle(Theme.success) }
                }
            }
            HStack(spacing: 6) {
                if let v = vsMarket { chip(v > 15 ? "рынок +\(Int(v)) %" : v < -25 ? "ниже рынка на \(Int(-v)) %" : "в рынке", v > 15 ? Theme.danger : v < -25 ? Theme.gold : Theme.success) }
                if b.missing > 0 { chip("без цены: \(b.missing)", Theme.gold) }
                if let d = b.days { chip("\(d) дн.", Theme.sky) }
                if let w = b.warrantyMonths { chip("гарантия \(w) мес.", Theme.sky) }
            }
            ratingLine(b.rating)
            if let c = b.comment, !c.isEmpty { Text("«\(c)»").font(.footnote).foregroundStyle(Theme.ink) }
            HStack(spacing: 10) {
                if let tel = URL(string: "tel:\(b.phone.filter { $0.isNumber || $0 == "+" })") {
                    Link(destination: tel) { SecondaryActionLabel(title: "Позвонить", icon: "phone.fill") }
                }
                if t.winner == nil {
                    Button { confirm = b } label: { SecondaryActionLabel(title: "Выбрать", icon: "checkmark") }
                } else if isWinner {
                    Label("Выбран", systemImage: "checkmark.seal.fill").font(.subheadline.weight(.bold)).foregroundStyle(Theme.success).frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(PremiumPressStyle())
        }
        .padding(16)
        .softCard()
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(isWinner ? Theme.success : .clear, lineWidth: 2))
    }

    private func ratingLine(_ r: TenderRating?) -> some View {
        Group {
            if let r, let share = r.share {
                Label("По замерам: \(Int((share * 100).rounded())) % проверок в норме · \(r.objects) объект(ов)", systemImage: "ruler.fill")
                    .foregroundStyle(share >= 0.9 ? Theme.success : share >= 0.7 ? Theme.gold : Theme.danger)
            } else {
                Label("Новый подрядчик — рейтинга по замерам пока нет", systemImage: "sparkle").foregroundStyle(Theme.muted)
            }
        }
        .font(.caption.weight(.semibold))
    }

    private func chip(_ text: String, _ color: Color) -> some View {
        Text(text.tr).font(.caption2.weight(.bold)).padding(.horizontal, 8).padding(.vertical, 4)
            .background(color.opacity(0.13), in: Capsule()).foregroundStyle(color)
    }

    /// По строкам: самая низкая цена — зелёная, выше медианы на 25 % — красная.
    private func linesTable(_ t: Tender) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(t.lines, id: \.i) { line in
                VStack(alignment: .leading, spacing: 6) {
                    Text(line.name.tr).font(.footnote.weight(.semibold))
                    Text("\(HouseTakeoff.fmt(line.quantity, 1)) \(line.unit)" + (line.market.map { " · рынок \(CalculationEngine.money($0)) за ед." } ?? ""))
                        .font(.caption2).foregroundStyle(Theme.muted)
                    let median = t.medianPrice(line.i)
                    let low = t.bids.compactMap { $0.prices.indices.contains(line.i) ? $0.prices[line.i] : nil }.min()
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(t.bids) { b in
                                let p = b.prices.indices.contains(line.i) ? b.prices[line.i] : nil
                                let color: Color = p == nil ? Theme.muted : p == low ? Theme.success : (median.map { p! > $0 * 1.25 } ?? false) ? Theme.danger : Theme.ink
                                VStack(spacing: 2) {
                                    Text(b.name.tr).font(.caption2).foregroundStyle(Theme.muted).lineLimit(1)
                                    Text(p.map { CalculationEngine.money($0) } ?? "—").font(.caption.weight(.bold)).monospacedDigit().foregroundStyle(color)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6).background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
                }
                .padding(.vertical, 10)
                Divider()
            }
        }
        .padding(.horizontal, 16).softCard(radius: 20)
    }

    /// После работ: приёмка лидаром → итог в рейтинг подрядчика.
    private func afterWork(_ t: Tender, winner: TenderBid) -> some View {
        let checks = acceptanceCounts(t)
        return VStack(alignment: .leading, spacing: 10) {
            Text("ПОСЛЕ РАБОТ").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
            Text("Примите работу с iPhone Pro: ровность стен и пола по нормам и дефекты по фото. Итог уйдёт в рейтинг «\(winner.name)» — его увидят другие заказчики. Рейтинг по замерам не накрутить отзывами.")
                .font(.footnote).foregroundStyle(Theme.muted)
            NavigationLink { AcceptanceView() } label: { SecondaryActionLabel(title: "Приёмка работ", icon: "checkmark.seal") }
                .buttonStyle(PremiumPressStyle())
            if checks.total >= 3 {
                Button {
                    Task { reviewed = await center.review(t, checks: checks.total, ok: checks.ok, defects: checks.defects); if reviewed != nil { Haptics.success() } }
                } label: {
                    SecondaryActionLabel(title: "Отправить итог в рейтинг: \(checks.ok) из \(checks.total) в норме", icon: "star.fill")
                }
                .buttonStyle(PremiumPressStyle())
            } else {
                Text("Нужно хотя бы 3 проверки в «Приёмке» этого объекта.").font(.caption2).foregroundStyle(Theme.muted)
            }
            if let r = reviewed, let share = r.share {
                Label("Рейтинг обновлён: \(Int((share * 100).rounded())) % в норме", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(Theme.success)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 20)
    }

    private func acceptanceCounts(_ t: Tender) -> (total: Int, ok: Int, defects: Int) {
        let key = "acceptance.\(center.object(of: t)?.uuidString ?? (store.inObject ? store.activeProjectID?.uuidString ?? "loose" : "loose"))"
        let list = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([AcceptanceCheck].self, from: $0) } ?? []
        return (list.count, list.filter { $0.ok || $0.fixed }.count, list.filter { !$0.ok }.count)
    }

    private func choose(_ b: TenderBid, _ t: Tender) async {
        confirm = nil
        guard await center.choose(t, bid: b) else { return }
        let id = "tender-\(t.id)"
        if let i = store.budgetItems.firstIndex(where: { $0.id == id }) { store.budgetItems[i].planned = b.total }
        else { var item = ProjectBudgetItem(id: id, title: "Подрядчик: \(b.name)"); item.planned = b.total; store.budgetItems.append(item) }
        Haptics.success()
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
                                    .background(item.color.opacity(0.12), in: Capsule())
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
