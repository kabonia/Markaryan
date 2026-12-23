import SwiftUI
import UIKit
import PhotosUI

// MARK: - Замечания, отчёты мастера, приёмка и акт с подписью пальцем («Макет»)

// MARK: Фото по id и выбор фото

/// Фото объекта по id (фото появляется, когда файл записан).
struct ProjectPhotoByID: View {
    @EnvironmentObject private var store: AppStore
    let id: UUID?
    var maxPixel: CGFloat = 900

    var body: some View {
        if let id, let photo = store.projectPhotos.first(where: { $0.id == id }) {
            LocalThumbnail(url: store.projectPhotoURL(photo), maxPixel: maxPixel)
        } else {
            ZStack {
                Theme.panelRaised
                Image(systemName: "photo").font(.title2).foregroundStyle(Theme.faint)
            }
        }
    }
}

/// «Снять» или «Из галереи» — отдаёт картинку.
struct PhotoPickMenu<Label: View>: View {
    var pick: (UIImage) -> Void
    @ViewBuilder var label: () -> Label
    @State private var camera = false
    @State private var cameraImage: UIImage?
    @State private var library = false
    @State private var item: PhotosPickerItem?

    var body: some View {
        Menu {
            Button { camera = true } label: { SwiftUI.Label("Снять", systemImage: "camera") }
                .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
            Button { library = true } label: { SwiftUI.Label("Из галереи", systemImage: "photo") }
        } label: { label() }
        .photosPicker(isPresented: $library, selection: $item, matching: .images)
        .sheet(isPresented: $camera) { CameraCaptureView(image: $cameraImage).ignoresSafeArea() }
        .onChange(of: cameraImage) { _, image in
            guard let image else { return }
            pick(image)
            cameraImage = nil
        }
        .onChange(of: item) { _, selected in
            guard let selected else { return }
            Task {
                if let data = try? await selected.loadTransferable(type: Data.self), let image = UIImage(data: data) { pick(image) }
                item = nil
            }
        }
    }
}

// MARK: - Замечания

extension Remark.Severity {
    var title: String {
        switch self {
        case .minor: return "Мелочь"
        case .fix: return "Исправить"
        case .reject: return "Не принимать"
        }
    }
}

extension Remark.Status {
    var title: String {
        switch self {
        case .open: return "новое"
        case .sent: return "у мастера"
        case .fixed: return "ждёт проверки"
        case .accepted: return "принято"
        case .returned: return "вернули мастеру"
        }
    }

    var maket: MaketStatus {
        switch self {
        case .open, .returned: return .problem
        case .sent: return .progress
        case .fixed: return .progress
        case .accepted: return .done
        }
    }
}

struct RemarksListView: View {
    enum Filter: Hashable { case all, open, check, accepted }

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var creating = false
    @State private var opened: UUID?
    @State private var filter: Filter = .all
    @State private var openActs = false

    var body: some View {
        let all = store.objectWorks.remarks.sorted { $0.number < $1.number }
        let check = all.filter(\.awaitsCheck)
        let open = all.filter { !$0.isClosed && !$0.awaitsCheck }
        let accepted = all.filter(\.isClosed)
        let assignee = open.first(where: { !$0.assignee.isEmpty })?.assignee
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                MaketTopBar(title: "Замечания".tr, subtitle: String(format: "Открыто: %lld из %lld".tr, all.filter { !$0.isClosed }.count, all.count),
                            trailingSymbol: "square.and.arrow.up", trailingCaption: "Отправить",
                            trailingAction: { ContactActions.share([shareText(open + check)]) }, back: { dismiss() }) {
                    EmptyView()
                }
                MWChips(selection: $filter, items: [(.all, String(format: "Все · %lld".tr, all.count)),
                                                    (.open, String(format: "Открыты · %lld".tr, open.count)),
                                                    (.check, String(format: "Проверить · %lld".tr, check.count)),
                                                    (.accepted, String(format: "Приняты · %lld".tr, accepted.count))])
                if all.isEmpty {
                    VStack(spacing: 12) {
                        MaketIcon(asset: "i3d_quote_check", symbol: "exclamationmark.bubble", size: 84)
                        Text("Замечаний нет").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                        Text("Сфотографируйте, что не так, — замечание получит номер, исполнителя и срок.")
                            .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                    }
                    .padding(22).frame(maxWidth: .infinity).softCard(radius: 28)
                }
                if (filter == .all || filter == .check) && !check.isEmpty {
                    MWGroupHeader(title: String(format: "Проверьте · %lld".tr, check.count), trailing: "мастер исправил".tr, tint: Theme.warning)
                    group(check)
                }
                if (filter == .all || filter == .open) && !open.isEmpty {
                    MWGroupHeader(title: String(format: "Открыты · %lld".tr, open.count), trailing: assignee.map { String(format: "отправлены: %@".tr, $0) })
                    group(open)
                }
                if (filter == .all || filter == .accepted) && !accepted.isEmpty {
                    MWGroupHeader(title: String(format: "Приняты · %lld".tr, accepted.count))
                    group(accepted)
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 110)
            .readableWidth()
        }
        .background { MeshBackground() }
        .overlay(alignment: .bottom) {
            MWFooterBar(primary: "Новое замечание".tr, primaryIcon: "plus", primaryAction: { creating = true },
                        secondary: "Акт".tr, secondaryIcon: "doc.text", secondaryAction: { openActs = true })
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Замечания")
        .sheet(isPresented: $creating) { RemarkEditor() }
        .navigationDestination(item: $opened) { RemarkDetailView(remarkID: $0) }
        .navigationDestination(isPresented: $openActs) { AcceptanceHubView() }
    }

    private func group(_ remarks: [Remark]) -> some View {
        VStack(spacing: 10) {
            ForEach(remarks) { remark in
                Button { opened = remark.id } label: { row(remark) }
                    .buttonStyle(MaketPressStyle())
            }
        }
    }

    private func shareText(_ remarks: [Remark]) -> String {
        ([String(format: "Замечания: %@".tr, store.projectDisplayName)] + remarks.map { "\($0.number). " + $0.title + " — " + line($0) })
            .joined(separator: "\n")
    }

    private func row(_ remark: Remark) -> some View {
        HStack(spacing: 12) {
            ProjectPhotoByID(id: remark.beforePhoto, maxPixel: 300)
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(alignment: .topLeading) {
                    Text(verbatim: "\(remark.number)").font(.footnote.weight(.heavy)).foregroundStyle(Theme.onStatus)
                        .frame(width: 24, height: 24).background(Theme.danger, in: MaketPlate()).padding(4)
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(remark.title).font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
                Text(line(remark)).font(.subheadline).foregroundStyle(remark.overdue ? Theme.danger : Theme.muted).lineLimit(1)
                MaketStatusPill(title: remark.status.title, status: remark.status.maket)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
        }
        .padding(12)
        .softCard(radius: 22)
    }

    private func line(_ remark: Remark) -> String {
        let room = remark.roomID.flatMap { id in store.floorPlans.first { $0.id == id }?.name.tr }
        let due = remark.due.map { String(format: "до %@".tr, $0.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) }
        return [room, remark.assignee.isEmpty ? nil : remark.assignee, due].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Новое замечание: фото «было», что не так, где, насколько важно, кто и до какого срока.
struct RemarkEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var roomID: UUID? = nil
    /// Окном каркаса (AppWindow): стек и «Закрыть» уже есть; листом — свой стек и «Отмена».
    var embedded = false

    @State private var title = ""
    @State private var room: UUID?
    @State private var place = ""
    @State private var severity: Remark.Severity = .fix
    @State private var assignee: UUID?
    @State private var hasDue = true
    @State private var due = Calendar.current.date(byAdding: .day, value: 3, to: Date()) ?? Date()
    @State private var photo: UIImage?

    var body: some View {
        SheetStack(on: !embedded) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PhotoPickMenu(pick: { photo = $0 }) {
                        ZStack {
                            if let photo {
                                Image(uiImage: photo).resizable().scaledToFill()
                            } else {
                                Theme.panelRaised
                                VStack(spacing: 8) {
                                    Image(systemName: "camera").font(.largeTitle).foregroundStyle(Theme.accent)
                                    Text("Фото «было»").font(.headline).foregroundStyle(Theme.ink)
                                }
                            }
                        }
                        .frame(height: 220).frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    }
                    label("Что не так")
                    TextField("Например: нет затирки в углу", text: $title, axis: .vertical)
                        .font(.body).padding(14).fieldSurface(18)
                    label("Где")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(store.floorPlans) { plan in
                                chip(plan.name.tr, on: room == plan.id) { room = room == plan.id ? nil : plan.id }
                            }
                        }
                    }
                    TextField("Место, например: пол у ванны", text: $place).padding(14).fieldSurface(18)
                    label("Насколько важно")
                    Picker("Насколько важно", selection: $severity) {
                        ForEach(Remark.Severity.allCases, id: \.self) { Text($0.title.tr).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    label("Кто и когда")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(store.projectTeam) { member in
                                chip(member.name, on: assignee == member.id) { assignee = assignee == member.id ? nil : member.id }
                            }
                            if store.projectTeam.isEmpty {
                                Text("Добавьте мастера в «Команду» — замечание уйдёт ему").font(.subheadline).foregroundStyle(Theme.muted)
                            }
                        }
                    }
                    Toggle("Срок", isOn: $hasDue)
                    if hasDue {
                        DatePicker("До", selection: $due, in: Date()..., displayedComponents: .date)
                    }
                }
                .padding(20)
            }
            .background { MeshBackground() }
            .safeAreaInset(edge: .bottom) {
                MaketButton(title: saveTitle, icon: "paperplane", fill: true) { save() }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                    .padding(.horizontal, 20).padding(.bottom, 8)
            }
            .navigationTitle(Text("Новое замечание"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { if !embedded { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } } }
            .onAppear { if room == nil { room = roomID } }
            // Уже что‑то ввели или сняли — ссылка или голос замечание не закроют.
            .holdsScreen(photo != nil || !title.isEmpty)
        }
    }

    private var member: ObjectTeamMember? { assignee.flatMap { id in store.projectTeam.first { $0.id == id } } }

    private var saveTitle: String {
        guard let member else { return "Сохранить".tr }
        return String(format: "Сохранить и отправить: %@".tr, member.name)
    }

    private func label(_ text: String) -> some View {
        Text(text.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); action() } label: {
            HStack(spacing: 6) {
                if on { Image(systemName: "checkmark").font(.footnote.weight(.heavy)) }
                Text(title).font(.subheadline.weight(.bold)).lineLimit(1)
            }
            .foregroundStyle(on ? Theme.onSelectedChip : Theme.ink)
            .padding(.horizontal, 16).frame(minHeight: 44)
            .background(on ? Theme.selectedChip : Theme.panel, in: MaketPlate())
            .overlay(MaketPlate().strokeBorder(Theme.hairline, lineWidth: 0.75))
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
    }

    private func save() {
        let photoID = photo.flatMap { try? store.addProjectPhoto($0, caption: title, roomID: room, wall: nil, hidden: nil) }
        let number = store.objectWorks.nextRemarkNumber
        var remark = Remark(number: number, title: title.trimmingCharacters(in: .whitespacesAndNewlines), roomID: room,
                            place: place, severity: severity, assigneeID: member?.id, assignee: member?.name ?? "",
                            due: hasDue ? due : nil, beforePhoto: photoID)
        if let member {
            remark.status = .sent
            remark.sentAt = Date()
            let text = String(format: "Замечание %lld: %@".tr, number, remark.title)
                + (remark.due.map { "\n" + String(format: "Срок: %@".tr, $0.formatted(date: .abbreviated, time: .omitted)) } ?? "")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { ContactActions.sms(phone: member.phone, body: text) }
        }
        store.updateWorks { $0.remarks.append(remark) }
        Haptics.success()
        dismiss()
    }
}

/// Замечание: «было / стало» со шторкой, ответ мастера, путь замечания, «Принять» и «Не принято».
struct RemarkDetailView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let remarkID: UUID
    @State private var split: CGFloat = 0.5
    @State private var note = ""
    @State private var success = false

    private var remark: Remark? { store.objectWorks.remarks.first { $0.id == remarkID } }

    var body: some View {
        if let remark {
            content(remark)
        } else {
            MaketEmptyState(symbol: "trash", title: "Замечание удалено", page: true)
        }
    }

    private func content(_ remark: Remark) -> some View {
        let room = remark.roomID.flatMap { id in store.floorPlans.first { $0.id == id }?.name.tr }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MaketTopBar(title: String(format: "Замечание %lld".tr, remark.number),
                            subtitle: [remark.title, room].compactMap { $0 }.joined(separator: " · "), trailingCaption: "Ещё", back: { dismiss() }) {
                    Button(role: .destructive) {
                        store.updateWorks { $0.remarks.removeAll { $0.id == remarkID } }
                        dismiss()
                    } label: { Label("Удалить замечание", systemImage: "trash") }
                }
                compare(remark)
                if remark.afterPhoto == nil && !remark.isClosed {
                    PhotoPickMenu(pick: { image in
                        let id = try? store.addProjectPhoto(image, caption: String(format: "Замечание %lld — стало".tr, remark.number),
                                                            roomID: remark.roomID, wall: nil, hidden: nil)
                        update { $0.afterPhoto = id; $0.status = .fixed; $0.fixedAt = Date() }
                    }) {
                        Label("Добавить фото «стало»", systemImage: "camera").font(.headline).foregroundStyle(Theme.ink)
                            .frame(maxWidth: .infinity, minHeight: 52).background(Theme.panelRaised, in: MaketPlate())
                    }
                }
                masterNote(remark)
                timeline(remark)
                Label("Не принято — замечание вернётся мастеру с вашим фото", systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 110)
            .readableWidth()
        }
        .background { MeshBackground() }
        .overlay(alignment: .bottom) {
            if !remark.isClosed {
                HStack(alignment: .bottom) {
                    HStack(spacing: 6) {
                        Button { update { $0.status = .accepted; $0.closedAt = Date() }; success = true } label: {
                            Label("Принять", systemImage: "checkmark").font(.headline).foregroundStyle(Theme.onAccent)
                                .padding(.horizontal, 20).frame(minHeight: 52).background(Theme.accentGradient, in: MaketPlate())
                                .maketShine()
                        }
                        .buttonStyle(MaketPressStyle())
                        Button { returnToMaster(remark) } label: {
                            Label("Не принято", systemImage: "arrow.clockwise").font(.headline).foregroundStyle(Theme.ink)
                                .padding(.horizontal, 16).frame(minHeight: 52)
                        }
                    }
                    .padding(6).glassPanel(in: MaketPlate(), chip: true)
                    .shadow(color: Theme.raisedShadow, radius: 14, x: 0, y: 8)
                    Spacer(minLength: 8)
                    NikaOrbButton()
                }
                .padding(.horizontal, 16).padding(.bottom, 12)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Замечание")
        .overlay { MaketSuccess(isPresented: $success) }
        .onAppear { note = remark.fixNote }
    }

    private func update(_ change: (inout Remark) -> Void) {
        store.updateWorks { book in
            guard let index = book.remarks.firstIndex(where: { $0.id == remarkID }) else { return }
            change(&book.remarks[index])
        }
    }

    private func returnToMaster(_ remark: Remark) {
        update { $0.status = .returned; $0.afterPhoto = nil; $0.fixedAt = nil }
        if let member = remark.assigneeID.flatMap({ id in store.projectTeam.first { $0.id == id } }) {
            ContactActions.sms(phone: member.phone, body: String(format: "Замечание %lld не принято: %@".tr, remark.number, remark.title))
        }
        Haptics.warning()
    }

    /// «Было» слева, «стало» справа; шторку двигают пальцем.
    private func compare(_ remark: Remark) -> some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                ProjectPhotoByID(id: remark.afterPhoto ?? remark.beforePhoto, maxPixel: 1400)
                    .frame(width: width, height: proxy.size.height).clipped()
                ProjectPhotoByID(id: remark.beforePhoto, maxPixel: 1400)
                    .frame(width: width, height: proxy.size.height).clipped()
                    .mask(alignment: .leading) { Rectangle().frame(width: remark.afterPhoto == nil ? width : width * split) }
                if remark.afterPhoto != nil {
                    Rectangle().fill(Color.white).frame(width: 3).offset(x: width * split - 1.5)
                    Image(systemName: "chevron.left.chevron.right").font(.headline.weight(.bold)).foregroundStyle(Theme.Day.ink)
                        .frame(width: 52, height: 52).background(Color.white, in: MaketPlate())
                        .offset(x: width * split - 26)
                }
            }
            .overlay(alignment: .topLeading) { tag(String(format: "Было · %@".tr, remark.createdAt.formatted(.dateTime.day().month(.abbreviated)))) }
            .overlay(alignment: .topTrailing) {
                if let fixed = remark.fixedAt, remark.afterPhoto != nil {
                    tag(String(format: "Стало · %@".tr, fixed.formatted(.dateTime.day().month(.abbreviated))))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                split = min(max(value.location.x / max(width, 1), 0.05), 0.95)
            })
        }
        .frame(height: 340)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Было и стало"))
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(.subheadline.weight(.bold)).foregroundStyle(Color.white)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Theme.heroShade, in: MaketPlate())
            .padding(12)
    }

    private func masterNote(_ remark: Remark) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(String((remark.assignee.isEmpty ? "?" : remark.assignee).prefix(2)).uppercased())
                .font(.headline.weight(.bold)).foregroundStyle(Theme.onTag)
                .frame(width: 50, height: 50).background(Theme.tag, in: MaketPlate())
            VStack(alignment: .leading, spacing: 6) {
                Text(remark.assignee.isEmpty ? "Ответ мастера".tr : remark.assignee).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                TextField("Что сделал мастер — со слов или из сообщения", text: $note, axis: .vertical)
                    .font(.body).foregroundStyle(Theme.ink)
                    .onSubmit { update { $0.fixNote = note } }
                    .onChange(of: note) { _, value in update { $0.fixNote = value } }
            }
        }
        .padding(16)
        .softCard(radius: 24)
    }

    private func timeline(_ remark: Remark) -> some View {
        let steps: [(Date?, String)] = [(remark.createdAt, "нашли вы"), (remark.sentAt, "ушло мастеру"),
                                        (remark.fixedAt, "исправлено"), (remark.closedAt, remark.isClosed ? "принято" : "ваша проверка")]
        return HStack(alignment: .top, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                VStack(spacing: 6) {
                    Circle().fill(step.0 == nil ? Color.clear : Theme.fill).frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(step.0 == nil ? Theme.progressFill : Theme.accent, lineWidth: 2.5))
                    Text(step.0.map { $0.formatted(.dateTime.day().month(.abbreviated)) } ?? "сейчас".tr)
                        .font(.footnote.weight(.bold)).foregroundStyle(Theme.ink)
                    Text(step.1.tr).font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .background(alignment: .top) {
                    if index < steps.count - 1 {
                        Rectangle().fill(Theme.track).frame(height: 2).offset(x: 40, y: 7)
                    }
                }
            }
        }
        .padding(16)
        .softCard(radius: 24)
    }
}

// MARK: - Отчёты мастера

struct DailyReportsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var creating = false
    @State private var opened: UUID?

    var body: some View {
        let reports = store.objectWorks.reports.sorted { $0.date > $1.date }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketTopBar(title: "Отчёты мастера".tr, subtitle: store.projectDisplayName, trailingSymbol: "plus", trailingCaption: "Отчёт",
                            trailingAction: { creating = true }, back: { dismiss() }) {
                    EmptyView()
                }
                if reports.isEmpty {
                    VStack(spacing: 12) {
                        MaketIcon(asset: "i3d_photo_diary", symbol: "doc.text", size: 84)
                        Text("Отчётов пока нет").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                        Text("Что сделано за день, сколько людей, фото и план на завтра — со слов мастера или вашими глазами.")
                            .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                        MaketButton(title: "Отчёт за сегодня", icon: "plus", fill: true) { creating = true }
                    }
                    .padding(22).frame(maxWidth: .infinity).softCard(radius: 28)
                }
                ForEach(reports) { report in
                    Button { opened = report.id } label: {
                        HStack(spacing: 12) {
                            MaketStatusDot(status: report.accepted ? .done : .progress, size: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(String(format: "Отчёт за %@".tr, report.date.formatted(.dateTime.day().month(.abbreviated))))
                                    .font(.headline).foregroundStyle(Theme.ink)
                                Text(report.author + " · " + report.lines.map(\.title).joined(separator: ", "))
                                    .font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
                        }
                        .padding(14).softCard(radius: 22)
                    }
                    .buttonStyle(MaketPressStyle())
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 30)
            .readableWidth()
        }
        .background { MeshBackground() }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Отчёты мастера")
        .sheet(isPresented: $creating) { NavigationStack { DailyReportEditor() } }
        .navigationDestination(item: $opened) { DailyReportView(reportID: $0) }
    }
}

struct DailyReportView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let reportID: UUID
    @State private var success = false

    private var report: DailyReport? { store.objectWorks.reports.first { $0.id == reportID } }

    var body: some View {
        if let report { content(report) } else { MaketEmptyState(symbol: "trash", title: "Отчёт удалён", page: true) }
    }

    private func content(_ report: DailyReport) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MaketTopBar(title: String(format: "Отчёт за %@".tr, report.date.formatted(.dateTime.day().month(.abbreviated))),
                            subtitle: report.author, trailingSymbol: "ellipsis", trailingCaption: "Ещё", back: { dismiss() }) {
                    Button { ContactActions.share([text(report)]) } label: { Label("Поделиться", systemImage: "square.and.arrow.up") }
                    Button(role: .destructive) {
                        store.updateWorks { $0.reports.removeAll { $0.id == reportID } }
                        dismiss()
                    } label: { Label("Удалить отчёт", systemImage: "trash") }
                }
                HStack {
                    Text("Сделано").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                    Spacer()
                    Text(String(format: "%@–%@ · людей: %lld".tr, report.from, report.to, report.people)).font(.subheadline).foregroundStyle(Theme.muted)
                }
                VStack(spacing: 0) {
                    ForEach(report.lines) { line in
                        HStack(spacing: 12) {
                            MaketStatusDot(status: (line.share ?? 1) >= 1 ? .done : .progress, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line.title).font(.headline).foregroundStyle(Theme.ink)
                                if !line.note.isEmpty { Text(line.note).font(.subheadline).foregroundStyle(Theme.muted) }
                            }
                            Spacer()
                            if let share = line.share { Text(verbatim: "\(Int((share * 100).rounded())) %").font(.headline).foregroundStyle(Theme.muted) }
                        }
                        .padding(.vertical, 10)
                        if line.id != report.lines.last?.id { Divider().overlay(Theme.hairline) }
                    }
                }
                .padding(.horizontal, 16).softCard(radius: 24)
                if !report.needs.isEmpty {
                    HStack(spacing: 12) {
                        Image(systemName: "bag").font(.headline).foregroundStyle(Theme.onAccent)
                            .frame(width: 48, height: 48).background(Theme.progressFill, in: MaketPlate())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(report.needs).font(.headline).foregroundStyle(Theme.warning)
                            Text("нужно от вас").font(.subheadline).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 6)
                        MaketButton(title: "В задачи") {
                            store.projectTasks.append(ProjectTask(title: String(format: "Купить: %@".tr, report.needs)))
                            Haptics.success()
                        }
                    }
                    .padding(14)
                    .background(Theme.progressFill.opacity(0.14), in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                }
                if !report.photos.isEmpty {
                    Text(String(format: "Фото · %lld".tr, report.photos.count)).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(report.photos, id: \.self) { id in
                            Color.clear.aspectRatio(1, contentMode: .fit)
                                .overlay { ProjectPhotoByID(id: id, maxPixel: 500) }
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                    }
                }
                if !report.tomorrow.isEmpty {
                    Text(String(format: "Завтра, %@".tr, (Calendar.current.date(byAdding: .day, value: 1, to: report.date) ?? report.date)
                                    .formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))))
                        .font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                    Text(report.tomorrow).font(.body).foregroundStyle(Theme.ink)
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 110)
            .readableWidth()
        }
        .background { MeshBackground() }
        .overlay(alignment: .bottom) {
            HStack(alignment: .bottom) {
                HStack(spacing: 6) {
                    Button {
                        store.updateWorks { book in
                            if let index = book.reports.firstIndex(where: { $0.id == reportID }) { book.reports[index].accepted = true }
                        }
                        success = true
                    } label: {
                        Label(report.accepted ? "Принято" : "Принять", systemImage: "checkmark").font(.headline).foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 20).frame(minHeight: 52).background(Theme.accentGradient, in: MaketPlate())
                            .maketShine()
                    }
                    .buttonStyle(MaketPressStyle())
                    .disabled(report.accepted)
                    Button { reply(report) } label: {
                        Label("Ответить", systemImage: "bubble.left").font(.headline).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 16).frame(minHeight: 52)
                    }
                }
                .padding(6).glassPanel(in: MaketPlate(), chip: true)
                .shadow(color: Theme.raisedShadow, radius: 14, x: 0, y: 8)
                Spacer(minLength: 8)
                NikaOrbButton()
            }
            .padding(.horizontal, 16).padding(.bottom, 12)
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Отчёт за день")
        .overlay { MaketSuccess(isPresented: $success) }
    }

    private func reply(_ report: DailyReport) {
        let phone = report.authorID.flatMap { id in store.projectTeam.first { $0.id == id }?.phone }
        ContactActions.sms(phone: phone, body: String(format: "По отчёту за %@: ".tr, report.date.formatted(.dateTime.day().month(.abbreviated))))
    }

    private func text(_ report: DailyReport) -> String {
        var lines = [String(format: "Отчёт за %@".tr, report.date.formatted(date: .long, time: .omitted)) + " · " + report.author]
        lines += report.lines.map { "• " + $0.title + ($0.share.map { " — \(Int(($0 * 100).rounded())) %" } ?? "") }
        if !report.needs.isEmpty { lines.append(String(format: "Нужно: %@".tr, report.needs)) }
        if !report.tomorrow.isEmpty { lines.append(String(format: "Завтра: %@".tr, report.tomorrow)) }
        return lines.joined(separator: "\n")
    }
}

/// Новый отчёт за день: кто, часы, люди, что сделано с долей, что нужно, фото и план на завтра.
struct DailyReportEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var report = DailyReport(date: Calendar.current.startOfDay(for: Date()), author: "")
    @State private var newLine = ""
    @State private var photos: [UUID] = []

    var body: some View {
        MaketForm {
            Section {
                DatePicker("День", selection: $report.date, displayedComponents: .date)
                Picker("Кто", selection: $report.authorID) {
                    Text("Вы").tag(UUID?.none)
                    ForEach(store.projectTeam) { member in Text(member.name).tag(Optional(member.id)) }
                }
                HStack {
                    TextField("с 9:00", text: $report.from)
                    Text(verbatim: "–")
                    TextField("до 18:00", text: $report.to)
                }
                Stepper(value: $report.people, in: 1...30) { Text(String(format: "Людей: %lld".tr, report.people)) }
            }
            Section {
                ForEach(rows: $report.lines) { $line in
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Что сделали", text: $line.title)
                        TextField("Подробно, например: осталось у ванны", text: $line.note).font(.subheadline)
                        Slider(value: Binding(get: { line.share ?? 1 }, set: { line.share = $0 }), in: 0...1, step: 0.1) { Text("Готово") }
                            .tint(Theme.fill)
                        Text(verbatim: "\(Int(((line.share ?? 1) * 100).rounded())) %").font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                .onDelete { report.lines.remove(atOffsets: $0) }
                HStack {
                    TextField("Добавить работу", text: $newLine)
                    Button {
                        let title = newLine.trimmingCharacters(in: .whitespaces)
                        guard !title.isEmpty else { return }
                        report.lines.append(DailyReport.Line(title: title))
                        newLine = ""
                    } label: { Image(systemName: "plus.circle.fill").foregroundStyle(Theme.accent) }
                    .accessibilityLabel("Добавить")
                }
            } header: { Text("Сделано") }
            Section {
                TextField("Что купить или решить, например: затирка 1 кг", text: $report.needs)
                TextField("План на завтра", text: $report.tomorrow, axis: .vertical)
            }
            Section {
                PhotoPickMenu(pick: { image in
                    if let id = try? store.addProjectPhoto(image, caption: String(format: "Отчёт за %@".tr, report.date.formatted(.dateTime.day().month(.abbreviated))),
                                                           roomID: nil, wall: nil, hidden: nil) { photos.append(id) }
                }) {
                    Label(photos.isEmpty ? "Добавить фото" : String(format: "Фото: %lld — добавить ещё".tr, photos.count), systemImage: "camera")
                }
            }
        }
        .navigationTitle(Text("Отчёт за день"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Сохранить") {
                    var saved = report
                    if !newLine.trimmingCharacters(in: .whitespaces).isEmpty { saved.lines.append(DailyReport.Line(title: newLine)) }
                    saved.author = saved.authorID.flatMap { id in store.projectTeam.first { $0.id == id }?.name } ?? "Вы".tr
                    saved.photos = photos
                    store.updateWorks { $0.reports.append(saved) }
                    Haptics.success()
                    dismiss()
                }
            }
        }
    }
}

// MARK: - Приёмка и акты

struct AcceptanceHubView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var opened: UUID?
    @State private var launch: ShowcaseItem?
    @State private var watch: ShowcaseStart?
    @State private var newRemark = false

    var body: some View {
        let acts = store.objectWorks.acts.sorted { $0.date > $1.date }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MaketTopBar(title: "Приёмка".tr, subtitle: store.projectDisplayName, trailingSymbol: "exclamationmark.bubble",
                            trailingCaption: "Замечание", trailingAction: { newRemark = true }, back: { dismiss() }) {
                    EmptyView()
                }
                stepTitle("1", "Проверьте работу", detail: "по чек‑листу или сканом; что не так — запишите новым замечанием")
                VStack(spacing: 0) {
                    tool("Чек‑лист приёмки", subtitle: "По нормам СП, по шагам", asset: "i3d_acceptance") { open("acceptance") }
                    Divider().padding(.leading, 82)
                    tool("Ровность пола и стен", subtitle: "Скан LiDAR — перепады в миллиметрах", asset: "i3d_scan") { open("lidarAcceptance") }
                    Divider().padding(.leading, 82)
                    tool("Новое замечание", subtitle: "Фото, номер, исполнитель и срок", asset: "i3d_quote_check") { newRemark = true }
                }
                .padding(.horizontal, 14).softCard(radius: 26)
                stepTitle("2", "Подпишите акт комнаты", detail: "вы и мастер пальцем на этом телефоне, затем отправьте PDF")
                if store.floorPlans.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Акты собираются по комнатам — добавьте первую комнату объекта.")
                            .font(.subheadline).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        MaketButton(title: "Добавить комнату", icon: "plus", fill: true) { AppNavigator.shared.open(.addRoom) }
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
                }
                ForEach(store.floorPlans) { plan in
                    let act = acts.first { $0.roomID == plan.id }
                    Button { openAct(plan, existing: act) } label: {
                        HStack(spacing: 12) {
                            MaketRoomThumb(planID: plan.id, size: 56)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(plan.name.tr).font(.headline).foregroundStyle(Theme.ink)
                                if let act {
                                    MaketStatusPill(title: act.signedByBoth ? "подписан" : (act.ownerSignature != nil ? "ждём подпись мастера" : "не подписан"),
                                                    status: act.signedByBoth ? .done : .progress)
                                } else {
                                    Text("Акта пока нет").font(.subheadline).foregroundStyle(Theme.muted)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
                        }
                        .padding(12).softCard(radius: 22)
                    }
                    .buttonStyle(MaketPressStyle())
                }
                Label("Подписи хранятся в объекте: на этом iPhone и, если включён совместный доступ, у его участников.", systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 30)
            .readableWidth()
        }
        .background { MeshBackground() }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Приёмка")
        .modifier(FeatureLauncher(open: $launch, watch: $watch))
        .sheet(isPresented: $newRemark) { RemarkEditor() }
        .navigationDestination(item: $opened) { AcceptanceActView(actID: $0) }
    }

    private func open(_ id: String) { launch = ShowcaseItem.all.first { $0.id == id } }

    /// Заголовок шага: номер в кружке, что сделать и пояснение мелко.
    private func stepTitle(_ number: String, _ title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(verbatim: number).font(.subheadline.weight(.heavy)).foregroundStyle(Theme.accent)
                .frame(width: 28, height: 28).background(Theme.accentTint, in: MaketPlate())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(detail).font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 4)
    }

    private func tool(_ title: String, subtitle: String, asset: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            MaketRow(asset: asset, title: title.tr, subtitle: subtitle.tr) {
                Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            }
        }
        .buttonStyle(MaketPressStyle(scale: 0.98))
    }

    /// Акт комнаты: есть — открыть; нет — собрать из замечаний и задач комнаты.
    private func openAct(_ plan: FloorPlan, existing: RoomAcceptanceAct?) {
        if let existing {
            refresh(existing, plan: plan)
            opened = existing.id
            return
        }
        var act = RoomAcceptanceAct(roomID: plan.id, room: plan.name.tr)
        let remarks = store.objectWorks.remarks.filter { $0.roomID == plan.id }
        let tasks = MaketRoomInfo.tasks(of: plan.id, plans: store.floorPlans, tasks: store.projectTasks)
        act.works = tasks.map(\.title).prefix(4).joined(separator: ", ")
        if let member = store.projectTeam.first(where: { ["master", "brigade", "foreman"].contains($0.role) }) {
            act.executor = member.name
            act.executorID = member.id
        }
        fill(&act, remarks: remarks, tasks: tasks.count)
        store.updateWorks { $0.acts.append(act) }
        opened = act.id
    }

    /// Акт ещё не подписан: замечания, добавленные или закрытые после первого открытия, попадают в него.
    private func refresh(_ existing: RoomAcceptanceAct, plan: FloorPlan) {
        guard existing.ownerSignature == nil, existing.executorSignature == nil else { return }
        let remarks = store.objectWorks.remarks.filter { $0.roomID == plan.id }
        let tasks = MaketRoomInfo.tasks(of: plan.id, plans: store.floorPlans, tasks: store.projectTasks)
        var act = existing
        fill(&act, remarks: remarks, tasks: tasks.count)
        guard act != existing else { return }
        store.updateWorks { book in
            if let index = book.acts.firstIndex(where: { $0.id == act.id }) { book.acts[index] = act }
        }
    }

    /// Состав и итог по замечаниям комнаты; итог, который человек написал сам, не трогаем.
    private func fill(_ act: inout RoomAcceptanceAct, remarks: [Remark], tasks: Int) {
        let open = remarks.filter { !$0.isClosed }
        act.remarkIDs = remarks.map(\.id)
        act.checked = max(remarks.count, tasks)
        act.passed = act.checked - open.count
        let verdict = open.isEmpty ? "Принято без замечаний".tr
            : String(format: "Принято с замечаниями: %@".tr, open.map(\.title).joined(separator: "; "))
        if act.verdict.isEmpty || act.verdict == (act.autoVerdict ?? "Принято без замечаний".tr) { act.verdict = verdict }
        act.autoVerdict = verdict
    }
}

/// Акт приёмки комнаты: состав, итог, фото и подписи пальцем владельца и мастера; PDF и отправка.
struct AcceptanceActView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let actID: UUID
    @State private var signing: Signer?
    @State private var success = false

    enum Signer: String, Identifiable { case owner, executor; var id: String { rawValue } }

    private var act: RoomAcceptanceAct? { store.objectWorks.acts.first { $0.id == actID } }

    /// Шаг акта: 0 — проверить состав, 1 — подписи, 2 — отправка.
    private static func step(_ act: RoomAcceptanceAct) -> Int {
        if act.signedByBoth { return 2 }
        return (act.ownerSignature != nil || act.executorSignature != nil) ? 1 : 0
    }

    /// Что сделать сейчас — под полосой шагов.
    private static func stepHint(_ act: RoomAcceptanceAct) -> String {
        switch step(act) {
        case 2: return "отправьте акт мастеру и отметьте оплату этапа в «Деньгах»"
        case 1: return "осталась вторая подпись — ниже"
        default: return "проверьте работы, исполнителя и итог — затем подпишите ниже"
        }
    }

    var body: some View {
        if let act { content(act) } else { MaketEmptyState(symbol: "trash", title: "Акт удалён", page: true) }
    }

    private func content(_ act: RoomAcceptanceAct) -> some View {
        let remarks = store.objectWorks.remarks.filter { act.remarkIDs.contains($0.id) }
        let photos = remarks.compactMap { $0.afterPhoto ?? $0.beforePhoto }
        // Подписанное не меняется: иначе подпись стояла бы под другим текстом.
        let signed = act.ownerSignature != nil || act.executorSignature != nil
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MaketTopBar(title: "Акт приёмки".tr, subtitle: act.room + " · " + act.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)),
                            trailingSymbol: "ellipsis", trailingCaption: "Ещё", back: { dismiss() }) {
                    Button { sharePDF(act, remarks: remarks) } label: { Label("Отправить PDF", systemImage: "doc") }
                    Button(role: .destructive) {
                        store.updateWorks { $0.acts.removeAll { $0.id == actID } }
                        dismiss()
                    } label: { Label("Удалить акт", systemImage: "trash") }
                }
                StepsBar(steps: ["Проверьте состав", "Подписи", "Отправка"], current: Self.step(act), hint: Self.stepHint(act))
                VStack(alignment: .leading, spacing: 10) {
                    Text("Акт приёмки работ").font(.title2.weight(.heavy)).foregroundStyle(Theme.ink)
                    Text([act.room, store.projectDisplayName, act.date.formatted(.dateTime.day().month(.abbreviated))].joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(Theme.muted)
                    field("Работы", value: binding(\.works), placeholder: "плитка, затирка, герметик").disabled(signed)
                    field("Исполнитель", value: binding(\.executor), placeholder: "имя, бригада").disabled(signed)
                    HStack {
                        Text("Проверено").foregroundStyle(Theme.muted)
                        Spacer()
                        Text(String(format: "Пунктов: %lld · в порядке: %lld".tr, act.checked, act.passed)).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    }
                    Divider().overlay(Theme.hairline)
                    if !photos.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(photos.prefix(4), id: \.self) { id in
                                ProjectPhotoByID(id: id, maxPixel: 300)
                                    .frame(maxWidth: .infinity).frame(height: 70)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                    }
                    TextField("Итог", text: binding(\.verdict), axis: .vertical)
                        .font(.body.weight(.semibold)).foregroundStyle(Theme.warning)
                        .padding(14)
                        .background(Theme.progressFill.opacity(0.14), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .disabled(signed)
                    if signed {
                        Label("Подписанный акт не меняется. Нужно исправить — удалите его («Ещё») и соберите заново.", systemImage: "lock")
                            .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(18).softCard(radius: 26)
                HStack {
                    Text("Подписи").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                    Spacer()
                    Text("пальцем, в приложении").font(.subheadline).foregroundStyle(Theme.muted)
                }
                VStack(spacing: 0) {
                    signRow(name: "Вы · владелец".tr, initials: "Вы".tr, data: act.ownerSignature, at: act.ownerSignedAt, signer: .owner)
                    Divider().overlay(Theme.hairline)
                    signRow(name: act.executor.isEmpty ? "Исполнитель".tr : act.executor, initials: String(act.executor.prefix(2)).uppercased(),
                            data: act.executorSignature, at: act.executorSignedAt, signer: .executor)
                }
                .padding(.horizontal, 16).softCard(radius: 24)
                Label("Мастер подписывает на этом телефоне.", systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(Theme.muted)
                if act.signedByBoth {
                    Label("Подписано обоими — не забудьте отметить оплату этапа в «Деньгах»", systemImage: "banknote")
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 110)
            .readableWidth()
        }
        .background { MeshBackground() }
        .overlay(alignment: .bottom) {
            HStack(alignment: .bottom) {
                HStack(spacing: 6) {
                    Button { sharePDF(act, remarks: remarks) } label: {
                        Label(act.executor.isEmpty ? "Отправить".tr : String(format: "Отправить: %@".tr, act.executor), systemImage: "paperplane")
                            .font(.headline).foregroundStyle(Theme.onAccent).lineLimit(1)
                            .padding(.horizontal, 20).frame(minHeight: 52).background(Theme.accentGradient, in: MaketPlate())
                    }
                }
                .padding(6).glassPanel(in: MaketPlate(), chip: true)
                .shadow(color: Theme.raisedShadow, radius: 14, x: 0, y: 8)
                Spacer(minLength: 8)
                NikaOrbButton()
            }
            .padding(.horizontal, 16).padding(.bottom, 12)
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Акт приёмки")
        .overlay { MaketSuccess(isPresented: $success) }
        .sheet(item: $signing) { signer in
            SignatureSheet(title: signer == .owner ? "Ваша подпись".tr : String(format: "Подпись: %@".tr, act.executor)) { data in
                update { act in
                    if signer == .owner { act.ownerSignature = data; act.ownerSignedAt = Date() }
                    else { act.executorSignature = data; act.executorSignedAt = Date() }
                }
                success = true
            }
            .presentationDetents([.medium])
        }
    }

    private func update(_ change: (inout RoomAcceptanceAct) -> Void) {
        store.updateWorks { book in
            guard let index = book.acts.firstIndex(where: { $0.id == actID }) else { return }
            change(&book.acts[index])
        }
    }

    private func binding(_ key: WritableKeyPath<RoomAcceptanceAct, String>) -> Binding<String> {
        Binding(get: { act?[keyPath: key] ?? "" }, set: { value in update { $0[keyPath: key] = value } })
    }

    private func field(_ title: String, value: Binding<String>, placeholder: String) -> some View {
        HStack {
            Text(title.tr).foregroundStyle(Theme.muted)
            Spacer()
            TextField(placeholder.tr, text: value).multilineTextAlignment(.trailing).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
        }
        .padding(.vertical, 6)
    }

    private func signRow(name: String, initials: String, data: Data?, at: Date?, signer: Signer) -> some View {
        HStack(spacing: 12) {
            Text(initials.isEmpty ? "?" : initials).font(.subheadline.weight(.bold)).foregroundStyle(signer == .owner ? Theme.onAccent : Theme.onStatus)
                .frame(width: 50, height: 50).background(signer == .owner ? Theme.fill : Theme.sky, in: MaketPlate())
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                Text(at.map { String(format: "подписано %@".tr, $0.formatted(date: .abbreviated, time: .shortened)) } ?? "ждём подпись".tr)
                    .font(.subheadline).foregroundStyle(at == nil ? Theme.muted : Theme.accent)
            }
            Spacer(minLength: 6)
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFit().frame(width: 120, height: 52)
                    .padding(4).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.stroke, lineWidth: 1))
                    .onTapGesture { signing = signer }
            } else {
                MaketButton(title: "Подписать", primary: signer == .owner) { signing = signer }
            }
        }
        .padding(.vertical, 12)
    }

    private func sharePDF(_ act: RoomAcceptanceAct, remarks: [Remark]) {
        guard let url = AcceptanceActPDF.make(act: act, remarks: remarks, store: store) else { return }
        ContactActions.share([url])
    }
}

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
                Button("Стереть") { strokes = []; current = [] }.foregroundStyle(Theme.danger)
            }
            .padding(20)
            .background { MeshBackground() }
            .navigationTitle(Text(title))
            .navigationBarTitleDisplayMode(.inline)
            .holdsScreen(!strokes.isEmpty)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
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

/// PDF акта приёмки: состав, итог, замечания с фото и подписи. Всегда светлый — как на печати.
@MainActor enum AcceptanceActPDF {
    static func make(act: RoomAcceptanceAct, remarks: [Remark], store: AppStore) -> URL? {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 40
        let safe = act.room.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\("Акт приёмки".tr)-\(safe.isEmpty ? "комната" : safe).pdf")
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
                draw("Акт приёмки работ".tr, &y, size: 20, weight: .heavy, height: 28)
                draw([act.room, store.projectDisplayName, store.passport.address, act.date.formatted(date: .long, time: .omitted)]
                        .filter { !$0.isEmpty }.joined(separator: " · "), &y, size: 11, color: muted)
                y += 8
                draw(String(format: "Работы: %@".tr, act.works.isEmpty ? "—" : act.works), &y)
                draw(String(format: "Исполнитель: %@".tr, act.executor.isEmpty ? "—" : act.executor), &y)
                draw(String(format: "Проверено пунктов: %lld, в порядке: %lld".tr, act.checked, act.passed), &y)
                draw(act.verdict, &y, weight: .bold, height: 36)
                y += 6
                for remark in remarks {
                    if y > page.height - 260 { context.beginPage(); y = margin }
                    draw(String(format: "Замечание %lld: %@ — %@".tr, remark.number, remark.title, remark.status.title.tr), &y, weight: .semibold)
                    var x = margin
                    for id in [remark.beforePhoto, remark.afterPhoto].compactMap({ $0 }) {
                        if let photo = store.projectPhotos.first(where: { $0.id == id }), let file = store.projectPhotoURL(photo),
                           let image = UIImage(contentsOfFile: file.path) {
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
                for (index, item) in [("Владелец".tr, act.ownerSignature, act.ownerSignedAt), (act.executor.isEmpty ? "Исполнитель".tr : act.executor, act.executorSignature, act.executorSignedAt)].enumerated() {
                    let x = margin + CGFloat(index) * (half + 20)
                    if let data = item.1, let image = UIImage(data: data) {
                        image.draw(in: CGRect(x: x, y: y, width: half, height: 70))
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
