import SwiftUI
import UIKit

// MARK: - «Найти мастера»: свои и где искать нового
//
// Сначала — что случилось: словами или снимком. Приложение поймёт, кто нужен, и покажет мастеров карточками: сначала своих, потом
// проверенных в городе. Нет никого — рядом на карте, на площадках и сравнение цен.

struct FindMasterView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var book = ContactsBook.shared
    @Environment(\.openPlace) private var open
    @State private var way: Way?
    @AppStorage("findMaster.trade") private var tradeRaw = Trade.general.rawValue
    @State private var task: MasterTask?
    @State private var showBook = false
    @State private var nearby = false
    @State private var adding: ContactDraft?

    /// Что случилось — уйдёт мастеру вместе с просьбой приехать.
    @State private var said = ""
    @State private var catalog: [VerifiedContractor] = []
    @State private var remote = false

    private enum Way: Hashable { case own, search }

    /// Кому и по какой работе открыть «Задание мастеру».
    private struct MasterTask: Identifiable {
        let id = UUID()
        let trade: Trade
        var contact: CraftContact?
        var title = ""
    }

    init() { CraftUI.prepare() }

    private var trade: Trade { Trade(rawValue: tradeRaw) ?? .general }
    private var hasOwn: Bool { !book.contacts.isEmpty || !store.projectTeam.isEmpty }
    private var chosen: Way { way ?? (hasOwn ? .own : .search) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                TroubleCard { trade, words in
                    tradeRaw = trade.rawValue
                    said = words
                    withAnimation(.snappy) { way = .search }
                }
                HStack(spacing: 10) {
                    choice(.own, "Есть мастер", "отправить задание", "person.crop.circle.badge.checkmark")
                    choice(.search, "Нет мастера", "найти рядом или на площадках", "magnifyingglass")
                }
                .fixedSize(horizontal: false, vertical: true)
                if chosen == .own { own } else { search }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .maketPinned { PrimaryButton(title: "Отправить задание", icon: "paperplane.fill") { task = MasterTask(trade: chosen == .own ? .general : trade, title: said) } }
        .pageTitle("Найти мастера")
        .helperScreen("Найти мастера")
        .sheet(item: $task) { CallMasterSheet(scope: WorkScope(trade: $0.trade, title: $0.title, lines: []), recipient: $0.contact) }
        .sheet(isPresented: $remote) { RemoteShowSheet() }
        .task(id: tradeRaw + (store.projectCityOrNil ?? "")) {
            guard let city = store.projectCityOrNil else { catalog = []; return }
            catalog = await TenderCenter.shared.directory(city: city, trade: trade == .general ? nil : trade.rawValue)
        }
        .sheet(item: $adding) { ContactEditorView(contact: $0.contact, isNew: $0.isNew) }
        .navigationDestination(isPresented: $showBook) { ContactsBookView() }
        .navigationDestination(isPresented: $nearby) { PlaceStep { NearbyStoresView(query: trade.mapQuery) } }
    }

    private func choice(_ value: Way, _ title: String, _ note: String, _ symbol: String) -> some View {
        let on = chosen == value
        return Button { Haptics.selection(); withAnimation(.snappy) { way = value } } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol).font(.title2.weight(.semibold)).accessibilityHidden(true)
                Text(title.tr).font(.headline.weight(.semibold))
                Text(note.tr).font(.footnote).opacity(0.75)
            }
            .multilineTextAlignment(.leading)
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .maketChoice(on, limit: 18)
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Есть мастер

    private var recent: [CraftContact] {
        // Порядок книги: с кем говорили последним — сверху.
        Array(CraftBook.filter(book.contacts.filter { $0.role.isCraft || $0.role == .foreman }, text: "").prefix(5))
    }

    @ViewBuilder private var own: some View {
        if recent.isEmpty {
            MaketEmptyState(clip: "crew", symbol: "person.badge.plus", title: "Запишите своего мастера",
                            text: "Имя и телефон — и ему можно будет позвонить и отправить задание в одно касание.")
        } else {
            SectionHeader("Кому отправить")
            MWListCard {
                ForEach(recent) { contact in
                    contact.row(hint: "Отправить задание") { task = MasterTask(trade: contact.mainTrade ?? .general, contact: contact) }
                    if contact.id != recent.last?.id { MWDivider() }
                }
            }
        }
        MaketActionGroup {
            MaketActionRow(symbol: "person.crop.rectangle.stack", title: "Мои мастера и магазины",
                           detail: book.contacts.isEmpty ? "пока пусто" : String(format: "Контактов: %lld".tr, book.contacts.count),
                           separator: true, clip: "crew") { showBook = true }
            PlaceRow(.team, "person.3", "Команда", "люди этого объекта", clip: "team")
            MaketActionRow(symbol: "person.crop.circle.badge.plus", title: "Добавить из Контактов", detail: "с этого iPhone", separator: true) {
                ContactImporter.pick { adding = ContactDraft(contact: $0, isNew: true) }
            }
            MaketActionRow(symbol: "square.and.pencil", title: "Добавить вручную", detail: "имя, телефон, что умеет") {
                adding = ContactDraft(contact: CraftContact(), isNew: true)
            }
        }
    }

    // MARK: Нет мастера

    /// Свои с этой специальностью — первыми, за ними проверенные в городе.
    private var deck: [MasterCard] {
        let own = trade == .general ? [] : book.masters(for: trade).map { store.masterCard($0) }
        let known = Set(own.compactMap { $0.phone.flatMap(PhoneRU.normalize) })
        return own + catalog.map { AppStore.masterCard($0) }.filter { !($0.phone.flatMap(PhoneRU.normalize).map(known.contains) ?? false) }
    }

    /// Своему — задание с объёмами, новому — сообщение; номер нового сразу в книге, чтобы не потерялся.
    private func call(_ card: MasterCard) {
        if let contact = card.contact { task = MasterTask(trade: trade, contact: contact, title: said); return }
        guard let master = card.catalog else { return }
        let id = book.upsert(CraftContact(name: master.name, role: .master, trades: card.trades, phone: master.phone, company: master.company, source: "tender", sourceRef: master.id))
        task = MasterTask(trade: trade, contact: book.contact(id), title: said)
    }

    @ViewBuilder private var search: some View {
        SectionHeader("Кто нужен")
        MWChips(selection: $tradeRaw, items: Trade.workOrder.map { ($0.rawValue, $0.title.tr) })
        if !deck.isEmpty { MasterDeck(cards: deck, call: call) }
        MaketActionGroup {
            MaketActionRow(symbol: "mappin.and.ellipse", title: "Рядом на карте", detail: "позвонить или построить маршрут", separator: true, clip: "house") { nearby = true }
            MaketActionRow(symbol: "video", title: "Показать комнату по видео", detail: "мастер видит размеры и называет цену без выезда") { remote = true }
        }
        MasterSearchLinks(trade: trade)
        if store.projectCityOrNil != nil {
            PartnerOfferSection(category: NoMasterSection.partnerCategory(trade), summary: summary, showsEmptyState: false)
        }
        MaketActionGroup {
            PlaceRow(.comparePrices, "person.3.sequence", "Сравнить цены мастеров", "одна ссылка — каждый впишет свою цену", clip: "count", last: true)
        }
    }

    /// Что уйдёт компании, если нажать «Отправить» у неё: кто нужен и где — без имени и адреса.
    private var summary: String {
        var brief = CraftsmanBrief(scope: WorkScope(trade: trade, title: "", lines: []))
        brief.scope.place = store.projectCityOrNil
        return brief.text()
    }
}

/// «Поискать на площадках»: готовый запрос с этой работой и городом. Откроется в браузере.
struct MasterSearchLinks: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openURL) private var openURL
    let trade: Trade

    var body: some View {
        let city = store.projectCityOrNil
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Поискать на площадках", note: city?.tr)
            if city == nil {
                MaketActionGroup {
                    MaketActionRow(symbol: "mappin.circle", title: "Выбрать город", detail: "чтобы искать рядом с вами") { store.showRegionPicker = true }
                }
            }
            MaketActionGroup {
                row("Авито", CraftSearchLinks.avito(query: trade.searchQuery, city: city))
                row("Яндекс Услуги", CraftSearchLinks.yandexUslugi(query: trade.searchQuery, city: city))
                row("2ГИС", CraftSearchLinks.twoGIS(query: trade.mapQuery, city: city))
                row("Профи", CraftSearchLinks.profi(query: trade.searchQuery, city: city), last: true)
            }
            Text("Откроется в браузере. Перед работой проверьте мастера по ИНН, договоритесь о договоре и оплате по этапам.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func row(_ title: String, _ url: URL?, last: Bool = false) -> some View {
        if let url {
            MaketActionRow(symbol: "arrow.up.right.square", title: title, detail: trade.title, separator: !last) { openURL(url) }
        }
    }
}
