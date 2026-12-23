import SwiftUI
import UIKit

// MARK: - «Работы» по макету: одна работа графика и команда объекта

/// Одна работа графика: сколько готово и что осталось, состояние (все три — на виду), фото за дни работы,
/// замечания и платёж по ней; написать мастеру или добавить фото — внизу.
struct WorkItemDetailView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let itemID: UUID
    @State private var editing: WorkItem?
    @State private var route: WorksRoute?
    @State private var success = false

    private var item: WorkItem? { store.objectWorks.schedule.first { $0.id == itemID } }

    var body: some View {
        if let item { content(item) } else { MaketEmptyState(symbol: "trash", title: "Работа удалена", page: true) }
    }

    private func content(_ item: WorkItem) -> some View {
        let member = store.projectTeam.first { ["master", "brigade", "foreman"].contains($0.role) } ?? store.projectTeam.first
        let photos = photos(item)
        let remarks = remarks(item)
        let stage = paymentStage(item)
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                MaketTopBar(title: item.title, subtitle: subtitle(item, member: member), trailingSymbol: "pencil", trailingCaption: "Изменить", back: { dismiss() }) {
                    Button { editing = item } label: { Label("Изменить", systemImage: "pencil") }
                    Button(role: .destructive) {
                        store.deleteWorkItem(itemID)
                        dismiss()
                    } label: { Label("Удалить из графика", systemImage: "trash") }
                }
                HStack(spacing: 14) {
                    ZStack {
                        Circle().stroke(Theme.track, lineWidth: 7)
                        Circle().maketFill(progress: progress(item), lineWidth: 7, color: item.status == .done ? Theme.success : Theme.progressFill)
                        Text(verbatim: "\(Int((progress(item) * 100).rounded())) %").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.ink)
                    }
                    .frame(width: 64, height: 64)
                    .animation(MaketMotion.fill, value: item.status)
                    VStack(alignment: .leading, spacing: 6) {
                        MaketStatusPill(title: statusTitle(item.status), status: item.status == .done ? .done : (item.status == .inProgress ? .progress : .idle))
                        Text(item.note.isEmpty ? datesLine(item) : item.note).font(.subheadline).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(16).softCard(radius: 24)
                // Мастер сдал работу по ссылке: «Принять» или «Ещё не готово»; сдавать нечего — места не занимает.
                CrewDoneCard(id: item.id, titled: false)
                MWGroupHeader(title: "Состояние".tr)
                MWChips(selection: Binding(get: { item.status }, set: { status in
                    update { $0.status = status; if status == .done { $0.progress = 1 } }
                    if status == .done { success = true }
                }),
                        items: [(.waiting, "Ждёт".tr), (.inProgress, "В работе".tr), (.done, "Готово".tr)])
                if item.status == .inProgress {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(String(format: "Готово: %lld %%".tr, Int((item.progress * 100).rounded()))).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Slider(value: Binding(get: { item.progress }, set: { value in update { $0.progress = value } }), in: 0...1, step: 0.05)
                            .tint(Theme.fill)
                    }
                    .padding(14).softCard(radius: 22)
                }
                MWGroupHeader(title: "Фото работы".tr, trailing: photos.isEmpty ? nil : String(format: "Все %lld".tr, photos.count))
                if photos.isEmpty {
                    Text("Фото за дни работы появятся здесь — снимайте до и после.").font(.subheadline).foregroundStyle(Theme.muted)
                } else {
                    HStack(spacing: 8) {
                        ForEach(photos.prefix(4)) { photo in
                            LocalThumbnail(url: store.projectPhotoURL(photo), maxPixel: 300)
                                .frame(maxWidth: .infinity).frame(height: 78)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                }
                MWGroupHeader(title: "Связано с работой".tr)
                MWListCard {
                    Button { route = .remarks } label: {
                        MWRow(title: remarks.isEmpty ? "Замечаний нет".tr : String(format: "Замечания · %lld".tr, remarks.count),
                              subtitle: remarks.contains(where: \.awaitsCheck) ? "одно исправлено — проверьте".tr
                                : (remarks.isEmpty ? "добавьте, если что-то не так".tr : String(format: "открыто: %lld".tr, remarks.filter { !$0.isClosed }.count))) {
                            MWCircleIcon(symbol: "exclamationmark", tint: Theme.danger, size: 34)
                        } trailing: { Image(systemName: "chevron.right").foregroundStyle(Theme.muted) }
                    }
                    .buttonStyle(MaketPressStyle(scale: 0.98))
                    MWDivider()
                    if let stage {
                        Button { route = .payment(stage.id) } label: {
                            MWRow(title: String(format: "Этап «%@»".tr, stage.title.tr),
                                  subtitle: store.paymentPaid(stage) != nil ? "оплачено · в «Деньгах»".tr
                                    : (stage.due.map { String(format: "оплата %@ · в «Деньгах»".tr, $0.mwShort) } ?? "в «Деньгах»".tr)) {
                                MWCircleIcon(symbol: "banknote", size: 34)
                            } trailing: { Image(systemName: "chevron.right").foregroundStyle(Theme.muted) }
                        }
                        .buttonStyle(MaketPressStyle(scale: 0.98))
                        MWDivider()
                    }
                    Button { route = .acceptance } label: {
                        MWRow(title: "Приёмка".tr, subtitle: "чек‑лист, «было / стало», акт с подписью".tr) {
                            MWCircleIcon(symbol: "checkmark.shield", size: 34)
                        } trailing: { Image(systemName: "chevron.right").foregroundStyle(Theme.muted) }
                    }
                    .buttonStyle(MaketPressStyle(scale: 0.98))
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 110)
            .readableWidth()
        }
        .background { MeshBackground() }
        .overlay(alignment: .bottom) {
            HStack(alignment: .center, spacing: 10) {
                if let phone = member?.phone, !phone.isEmpty, let member {
                    MaketButton(title: String(format: "Написать: %@".tr, member.name), icon: "message") {
                        ContactActions.sms(phone: phone, body: item.title)
                    }
                } else {
                    MaketButton(title: "Изменить", icon: "pencil") { editing = item }
                }
                PhotoPickMenu(pick: { image in addPhoto(image, item: item) }) {
                    Label("Фото", systemImage: "camera").font(.headline).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 18).frame(minHeight: 52)
                        .glassPanel(in: MaketPlate(), chip: true)
                        .overlay(MaketPlate().strokeBorder(Theme.hairline, lineWidth: 0.75))
                }
                Spacer(minLength: 0)
                NikaOrbButton()
            }
            .padding(.horizontal, 16).padding(.bottom, 12)
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Работа")
        .overlay { MaketSuccess(isPresented: $success) }
        .sheet(item: $editing) { WorkItemEditor(item: $0, isNew: false) }
        .navigationDestination(item: $route) { WorksRouteScreen(route: $0) }
    }

    private func progress(_ item: WorkItem) -> Double {
        item.status == .done ? 1 : (item.status == .waiting ? 0 : item.progress)
    }

    private func statusTitle(_ status: WorkItem.Status) -> String {
        switch status {
        case .waiting: return "Ждёт"
        case .inProgress: return "В работе"
        case .done: return "Готово"
        }
    }

    private func datesLine(_ item: WorkItem) -> String {
        item.start.formatted(.dateTime.day().month(.abbreviated)) + " – " + item.end.formatted(.dateTime.day().month(.abbreviated))
    }

    private func subtitle(_ item: WorkItem, member: ObjectTeamMember?) -> String {
        [member?.name, item.place.isEmpty ? nil : item.place, datesLine(item)].compactMap { $0 }.joined(separator: " · ")
    }

    /// Фото объекта за дни работы.
    private func photos(_ item: WorkItem) -> [ProjectPhoto] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: item.start)
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: item.end)) ?? item.end
        // И снятые прямо отсюда раньше или позже срока: у них подпись — название работы.
        let caption = Self.caption(item)
        return store.projectPhotos.filter { $0.createdAt >= start && $0.createdAt < end || !item.title.isEmpty && $0.caption == caption }.sorted { $0.createdAt > $1.createdAt }
    }

    /// Замечания там же, где работа (по комнате или месту); без места — все открытые.
    private func remarks(_ item: WorkItem) -> [Remark] {
        let place = item.place.lowercased().trimmingCharacters(in: .whitespaces)
        let all = store.objectWorks.remarks
        guard !place.isEmpty else { return all.filter { !$0.isClosed } }
        return all.filter { remark in
            let room = remark.roomID.flatMap { id in store.floorPlans.first { $0.id == id }?.name.lowercased() } ?? ""
            return remark.place.lowercased().contains(place) || room.contains(place) || (!room.isEmpty && place.contains(room))
        }
    }

    /// Этап оплаты с тем же названием, что работа.
    private func paymentStage(_ item: WorkItem) -> PaymentStage? {
        let title = item.title.lowercased()
        return store.paymentStages.first { stage in
            let name = stage.title.tr.lowercased()
            return !name.isEmpty && (name.contains(title) || title.contains(name))
        }
    }

    private func update(_ change: (inout WorkItem) -> Void) {
        store.updateWorks { book in
            guard let index = book.schedule.firstIndex(where: { $0.id == itemID }) else { return }
            change(&book.schedule[index])
        }
    }

    private static func caption(_ item: WorkItem) -> String { item.title + (item.place.isEmpty ? "" : " · " + item.place) }

    private func addPhoto(_ image: UIImage, item: WorkItem) {
        let caption = Self.caption(item)
        if (try? store.addProjectPhoto(image, caption: caption)) != nil { Haptics.success() }
    }
}

// MARK: - Команда

/// Команда объекта по макету: кто сейчас на объекте (позвонить, написать), все участники и кто видит объект.
struct WorksTeamMaketView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open

    var body: some View {
        let onSite = store.projectTeam.first { ["master", "brigade", "foreman"].contains($0.role) }
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Правая кнопка — сразу к Нике (пункт был один, прятать его в меню незачем); добавить участника — в карточке ниже.
                MaketTopBar(title: "Команда".tr, subtitle: store.projectDisplayName + " · " + "\(store.projectTeam.count)",
                            trailingSymbol: "sparkles", trailingCaption: "Найти мастера",
                            trailingAction: { VoiceOrbButton.openVoice() }, back: { dismiss() }) {
                    EmptyView()
                }
                if let onSite {
                    MWGroupHeader(title: "На объекте".tr)
                    MWListCard {
                        HStack(spacing: 12) {
                            MWAvatar(name: onSite.name, size: 44, online: true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(onSite.name).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                                Text(ContactRole(rawValue: onSite.role)?.title.tr.lowercased() ?? onSite.role).font(.subheadline).foregroundStyle(Theme.muted)
                            }
                            Spacer(minLength: 6)
                            if let phone = onSite.phone, !phone.isEmpty {
                                MaketToolButton(symbol: "phone.fill", title: "Позвонить", tone: .page, standalone: true) {
                                    ContactActions.call(name: onSite.name, phone: phone)
                                }
                                MaketToolButton(symbol: "message.fill", title: "Написать", tone: .page, standalone: true) {
                                    ContactActions.sms(phone: phone, body: nil)
                                }
                            }
                        }
                        .padding(.vertical, 11)
                    }
                }
                if !store.projectTeam.isEmpty {
                    MWGroupHeader(title: String(format: "Все · %lld".tr, store.projectTeam.count))
                }
                ObjectTeamCard()
                if let object = store.activeProjectID {
                    MaketActionGroup {
                        ForEach(store.masters) { member in
                            PlaceRow(.crewLink(member.id), "link", "Ссылка мастеру", member.name + " · " + store.crewLine(for: member.id), clip: "send")
                        }
                        WhoSeesRow(object: object) { open(.whoSees) }
                    }
                }
                // Код объекта: сюда ведёт приглашение «Работы → Команда → «Открыть объект по коду»».
                ObjectShareCard()
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 30)
            .readableWidth()
        }
        .background { MeshBackground() }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Команда")
    }
}
