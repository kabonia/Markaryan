import SwiftUI
import UIKit

/// Группа примеров «Что можно сказать».
struct VoiceSkillGroup: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let palette: IconPalette
    let phrases: [String]

    static let all: [VoiceSkillGroup] = [
        VoiceSkillGroup(id: "studio", title: "Внутри студии", symbol: "cube.transparent", palette: .orange,
                        phrases: ["Убери ковёр в спальне", "Добавь стену в гостиной", "Сдвинь диван к окну", "Поверни кровать",
                                  "Потолок 2,7 метра", "Добавь окно на третьей стене", "Пол — светлый дуб", "Отмени"]),
        VoiceSkillGroup(id: "measure", title: "Обмер", symbol: "viewfinder", palette: .blue,
                        phrases: ["Начни скан комнаты", "Отсканируй дом", "Открой AR‑рулетку", "Сделай 3D по фото"]),
        VoiceSkillGroup(id: "estimate", title: "Смета и расчёты", symbol: "rublesign", palette: .green,
                        phrases: ["Посчитай плитку для ванной 4 м²", "Посчитай краску на 30 м²", "Сколько стоит ремонт кухни?", "Открой смету по чертежам"]),
        VoiceSkillGroup(id: "house", title: "Дом и прогулка", symbol: "figure.walk", palette: .violet,
                        phrases: ["Покажи Дом в соснах", "Покажи в 3D", "Прогулка по дому", "Свет на 18:00"]),
        VoiceSkillGroup(id: "object", title: "Объект и бюджет", symbol: "chart.pie.fill", palette: .amber,
                        phrases: ["Бюджет полтора миллиона", "Потратил 20 тысяч на плитку", "Добавь задачу позвонить плиточнику", "Запиши: привезли ламинат"]),
        VoiceSkillGroup(id: "new", title: "Закупка, приёмка, видео", symbol: "sparkles", palette: .green,
                        phrases: ["Список покупок", "Приёмка по лидару", "Сделай видео для клиента"]),
        VoiceSkillGroup(id: "reach", title: "Связь и помощь", symbol: "phone.fill", palette: .teal,
                        phrases: ["Позвони прорабу", "Найди магазин плитки рядом", "Покажи, как пользоваться", "Позови оператора"]),
        VoiceSkillGroup(id: "me", title: "Разговор", symbol: "bubble.left.and.bubble.right.fill", palette: .pink,
                        phrases: ["Меня зовут Анна", "Давай на ты", "Говори мужским голосом", "Забудь, что я говорил про кухню", "Спасибо, всё"]),
    ]
}

/// «Что можно сказать»: примеры фраз по разделам. Это подсказки, а не кнопки: помощник понимает и свои слова человека,
/// а говорить с ним можно с любого экрана — касанием шара. Открывается из настроек помощника.
struct VoiceSkillsView: View {
    /// Старые вызовы передавали «выполнить фразу»; теперь фразы только говорят голосом — значение не используется.
    var run: ((String) -> Void)? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                hero
                    .appearStagger(index: 0)
                ForEach(Array(VoiceSkillGroup.all.enumerated()), id: \.element.id) { index, group in
                    groupCard(group)
                        .appearStagger(index: index + 1)
                }
                InfoNote(text: "Нажмите на шар на любом экране и скажите своими словами — точные фразы не нужны. Помощника можно перебить голосом.")
                    .padding(.top, 4)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .screenBackground()
        .navigationTitle("Что можно сказать")
        .navigationBarTitleDisplayMode(.large)
        .toolbar(.visible, for: .navigationBar)
    }

    private var hero: some View {
        HStack(spacing: 16) {
            VoiceOrb(size: 72)
                .frame(width: 84, height: 84)
                .background(Circle().fill(Color.white.opacity(0.9)).frame(width: 84, height: 84))
            VStack(alignment: .leading, spacing: 4) {
                Text("Скажите — и всё сделаю")
                    .font(.title3.weight(.heavy))
                    .foregroundStyle(Color.white)
                Text("Обмер, мебель, стены, отделка, смета и прогулка — просто голосом, на любом экране.")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.white.opacity(0.88))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(
            LinearGradient(colors: [OrbPalette.indigo, OrbPalette.violet, Color(red: 0.86, green: 0.30, blue: 0.62)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous)
        )
        .shadow(color: OrbPalette.violet.opacity(0.3), radius: 20, y: 12)
        .accessibilityElement(children: .combine)
    }

    private func groupCard(_ group: VoiceSkillGroup) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                GradientIconTile(group.symbol, palette: group.palette, size: 44)
                Text(group.title.tr)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            FlowLayout(spacing: 8) {
                ForEach(group.phrases, id: \.self) { phrase in
                    chip(phrase.tr)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private func chip(_ phrase: String) -> some View {
        // Кавычки языка: «…» по‑русски и по‑испански, “…” по‑английски и по‑китайски.
        let quotes = "«%@»".tr.components(separatedBy: "%@")
        return HStack(spacing: 0) {
            Text(verbatim: quotes.first ?? "«").foregroundStyle(Theme.assistant.opacity(0.7))
            Text(phrase).foregroundStyle(Theme.ink)
            Text(verbatim: quotes.count > 1 ? quotes[quotes.count - 1] : "»").foregroundStyle(Theme.assistant.opacity(0.7))
        }
        .font(.subheadline.weight(.semibold))
        .lineLimit(2)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Theme.panelRaised, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Голос: позвонить своим и найти магазин

/// Кто подходит под «позвони прорабу» или «напиши электрику»: сначала команда объекта, потом «Мои мастера и магазины».
struct VoiceContactCandidate: Identifiable, Hashable {
    let id: String
    let name: String
    /// Роль или специальность — уже на языке приложения.
    let detail: String
    let phone: String?
    let telegram: String?
    let fromTeam: Bool
}

enum VoiceContactMatcher {
    /// role — ContactRole.rawValue, trade — Trade.rawValue (как в AssistantCommand.contact). Только те, с кем есть связь.
    static func candidates(role: String?, trade: String?, team: [ObjectTeamMember], book: [CraftContact]) -> [VoiceContactCandidate] {
        let wantRole = role.flatMap(ContactRole.init(rawValue:))
        let wantTrade = trade.flatMap(Trade.init(rawValue:))
        guard wantRole != nil || wantTrade != nil else { return [] }
        var out: [VoiceContactCandidate] = []
        var seen = Set<String>()
        func key(_ phone: String?, _ fallback: String) -> String { phone.flatMap(PhoneRU.normalize) ?? fallback }
        for m in team {
            let linked = m.contactID.flatMap { id in book.first { $0.id == id } }
            let hit: Bool
            if let wantTrade {
                let linkedTrades: [Trade] = linked?.trades ?? []
                let byRole: Bool = m.role == wantTrade.rawValue || Trade.match(m.role) == wantTrade
                let byNote: Bool = Trade.match(m.note ?? "") == wantTrade
                hit = linkedTrades.contains(wantTrade) || byRole || byNote
            } else {
                hit = roleMatches(ContactRole(rawValue: m.role) ?? labelRole(m.role) ?? linked?.role, want: wantRole)
            }
            let phone = m.phone ?? linked?.phone
            let telegram = m.telegram ?? linked?.telegram
            guard hit, phone != nil || telegram != nil, seen.insert(key(phone, m.id.uuidString)).inserted else { continue }
            let detail = ContactRole(rawValue: m.role).map { $0.title.tr } ?? m.role
            out.append(VoiceContactCandidate(id: "team-" + m.id.uuidString, name: m.name, detail: detail, phone: phone, telegram: telegram, fromTeam: true))
        }
        for c in book {
            let hit = wantTrade.map { c.trades.contains($0) } ?? roleMatches(c.role, want: wantRole)
            guard hit, c.phone != nil || c.telegram != nil, seen.insert(key(c.phone, c.id.uuidString)).inserted else { continue }
            out.append(VoiceContactCandidate(id: "book-" + c.id.uuidString, name: c.name, detail: c.subtitle, phone: c.phone, telegram: c.telegram,
                                             fromTeam: false))
        }
        return out
    }

    static func roleMatches(_ role: ContactRole?, want: ContactRole?) -> Bool {
        guard let role, let want else { return false }
        switch want {
        case .store, .supplier: return role == .store || role == .supplier
        case .master, .brigade: return role == .master || role == .brigade
        default: return role == want
        }
    }

    /// Своя подпись роли в команде: «Прораб», «УК „Комфорт“», «Магазин у дома».
    static func labelRole(_ label: String) -> ContactRole? {
        let l = label.lowercased().replacingOccurrences(of: "ё", with: "е")
        let words = l.split(whereSeparator: { !$0.isLetter }).map(String.init)
        if l.contains("прораб") || l.contains("технадзор") || l.contains("бригадир") { return .foreman }
        if l.contains("дизайн") || l.contains("архитект") { return .designer }
        if l.contains("тсж") || l.contains("управля") || words.contains("ук") { return .management }
        if l.contains("магазин") { return .store }
        if l.contains("поставщ") || l.contains("снабж") { return .supplier }
        if l.contains("бригад") { return .brigade }
        return nil
    }

    /// «электрик», «Прораб / технадзор» — кого искали.
    static func whoText(role: String?, trade: String?) -> String {
        if let t = trade.flatMap(Trade.init(rawValue:)) { return t.who.tr }
        if let r = role.flatMap(ContactRole.init(rawValue:)) { return r.title.tr }
        return "мастер".tr
    }
}

/// «Позвони прорабу»: один подходящий — карточка «Позвонить: Сергей (Электрик)?», несколько — выбор, никого — «Найти мастера».
/// Номер набирается только по нажатию.
struct VoiceContactSheet: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var book = ContactsBook.shared
    let role: String?
    let trade: String?
    let message: Bool
    let close: () -> Void
    @State private var findMaster = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) { content }
                    .padding(20)
            }
            .screenBackground(mesh: false)
            .navigationTitle((message ? "Кому написать?" : "Кому позвонить?").tr)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { close() } } }
            .sheet(isPresented: $findMaster) { CallMasterSheet(scope: scope) }
        }
    }

    @ViewBuilder private var content: some View {
        let list = VoiceContactMatcher.candidates(role: role, trade: trade, team: store.projectTeam, book: book.contacts)
        if list.count == 1, let one = list.first {
            confirm(one)
        } else if !list.isEmpty {
            ForEach(list) { row($0) }
        } else {
            empty
        }
    }

    private func confirm(_ c: VoiceContactCandidate) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                GradientIconTile(message ? "message.fill" : "phone.fill", palette: .green, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(String(format: (message ? "Написать: %@ (%@)?" : "Позвонить: %@ (%@)?").tr, c.name, c.detail))
                        .font(.headline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    if let phone = c.phone, let e164 = PhoneRU.normalize(phone) {
                        Text(verbatim: PhoneRU.display(e164)).font(.subheadline).foregroundStyle(Theme.muted).monospacedDigit()
                    }
                    Text((c.fromTeam ? "Из команды объекта" : "Из «Моих мастеров и магазинов»").tr).font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
            }
            if !message, let phone = c.phone, PhoneRU.telURL(phone) != nil {
                PrimaryButton(title: "Позвонить", icon: "phone.fill") {
                    // Через ContactActions: после звонка — «Итог разговора».
                    ContactActions.call(name: c.name, phone: phone, trade: callTrade)
                    close()
                }
            }
            HStack {
                ContactActionsMenu(name: c.name, phone: c.phone, telegram: c.telegram, message: greeting(c))
                Spacer(minLength: 0)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
    }

    private func row(_ c: VoiceContactCandidate) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: c.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(verbatim: c.detail).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            if !message, let phone = c.phone, PhoneRU.telURL(phone) != nil {
                Button {
                    ContactActions.call(name: c.name, phone: phone, trade: callTrade)
                    close()
                } label: {
                    Image(systemName: "phone.fill").font(.headline).foregroundStyle(.white)
                        .frame(width: 44, height: 44).background(Theme.accent, in: Circle())
                }
                .buttonStyle(PremiumPressStyle())
                .accessibilityLabel(Text(String(format: "Позвонить: %@".tr, c.name)))
            }
            ContactActionsMenu(name: c.name, phone: c.phone, telegram: c.telegram, message: greeting(c))
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 18)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(format: "В команде нет: %@".tr, VoiceContactMatcher.whoText(role: role, trade: trade)))
                .font(.headline).foregroundStyle(Theme.ink)
            Text("Добавьте человека в команду объекта или в «Мои мастера и магазины» — тогда позвоню голосом.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            if canFindMaster {
                PrimaryButton(title: "Найти мастера", icon: "magnifyingglass") { findMaster = true }
            }
            if role == "store" || role == "supplier" {
                NearbyStoresButton(query: "строительный магазин", title: "Магазины рядом")
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
    }

    private var canFindMaster: Bool { trade != nil || ["master", "brigade", "foreman"].contains(role ?? "") }

    /// Специальность из команды («позвони электрику») — для «Итога разговора».
    private var callTrade: Trade? { trade.flatMap(Trade.init(rawValue:)) }

    /// Запрос мастеру той специальности, что назвали (прораб — ремонт под ключ).
    private var scope: WorkScope {
        let t = trade.flatMap(Trade.init(rawValue:)) ?? .general
        return WorkScope(trade: t, title: t.title, lines: [], place: store.projectCityOrNil)
    }

    private func greeting(_ c: VoiceContactCandidate) -> String {
        let first = c.name.split(separator: " ").first.map(String.init) ?? c.name
        return String(format: "Здравствуйте, %@! Пишу по объекту «%@».".tr, first, store.projectDisplayName)
    }
}

/// «Найди магазин плитки рядом»: магазины на карте у объекта и поиск того же на сайтах сетей и маркетплейсов.
struct VoiceStoresSheet: View {
    @EnvironmentObject private var store: AppStore
    let query: String?
    let close: () -> Void

    private var mapQuery: String { query ?? "строительный магазин" }

    /// Что искать на сайтах — без «магазин» и «store».
    private var product: String? {
        guard var q = query?.trimmingCharacters(in: .whitespaces), !q.isEmpty else { return nil }
        for prefix in ["магазины ", "магазин "] where q.lowercased().hasPrefix(prefix) { q = String(q.dropFirst(prefix.count)) }
        if q.lowercased().hasSuffix(" store") { q = String(q.dropLast(6)) }
        q = q.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? nil : q
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        GradientIconTile("mappin.and.ellipse", palette: .blue, size: 48)
                        Text(String(format: "Ищу «%@» рядом с объектом".tr, mapQuery.tr))
                            .font(.headline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    NearbyStoresButton(query: mapQuery, title: "Магазины рядом")
                    if let product {
                        SectionHeader("Найти в магазине")
                        StoreSearchLinksList(query: product)
                        InfoNote(text: "Поиск откроется на сайте магазина — цены и наличие смотрите там")
                    }
                }
                .padding(20)
            }
            .screenBackground(mesh: false)
            .navigationTitle("Магазины рядом")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { close() } } }
            .task { await StoreSearchCatalog.shared.refresh(city: store.projectCityOrNil ?? "") }
        }
    }
}
