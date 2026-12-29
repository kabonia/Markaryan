import PhotosUI
import SwiftUI
import UIKit

// MARK: - «Показать место»: ткнули в фото, сказали два слова
// Метка рисуется на самом снимке: её видно и в «Фото», и на странице мастера, и в сообщении. Срок и человек — из слов, как в строке
// задачи (TaskPhrase); что не назвали — выбирают плашкой.

struct TaskSpotFlow: View {
    /// Записанная задача и снимок с меткой — чтобы сразу отправить.
    let done: (ProjectTask) -> Void
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var photo: PickedPhoto?
    @State private var shot: UIImage?
    @State private var library = false
    @State private var item: PhotosPickerItem?

    var body: some View {
        Group {
            if let photo { TaskSpotEditor(photo: photo, again: { self.photo = nil; shot = nil }, done: done) }
            else if CameraAccess.ready { camera }
            else { Color.clear.photosPicker(isPresented: $library, selection: $item, matching: .images).onAppear { library = true }.onChange(of: library) { _, on in if !on, item == nil { dismiss() } } }
        }
        .onChange(of: shot) { _, image in if let image { photo = PickedPhoto(image: image, takenAt: Date()) } }
        .onChange(of: item) { _, picked in
            guard let picked else { return }
            Task { photo = await PickedPhoto.load(picked); item = nil }
        }
    }

    private var camera: some View {
        CameraCaptureView(image: $shot).ignoresSafeArea()
            .overlay(alignment: .topTrailing) { CircleGlassButton("photo.on.rectangle", label: "Из галереи", tone: .dark) { library = true }.padding(16) }
            .photosPicker(isPresented: $library, selection: $item, matching: .images)
    }
}

private struct TaskSpotEditor: View {
    let photo: PickedPhoto
    let again: () -> Void
    let done: (ProjectTask) -> Void
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var ear = VoiceCommandRecognizer()
    /// Точка на снимке, 0…1; nil — ещё не ткнули.
    @State private var spot: CGPoint?
    @State private var words = ""
    @State private var typed = ""
    @State private var person: UUID?
    /// Плашку сняли сами: имя из слов её больше не ставит.
    @State private var nobody = false
    @State private var room: UUID?
    @State private var problem = ""
    @FocusState private var writing: Bool

    private var clean: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var phrase: TaskPhrase { TaskPhrase(clean, people: store.projectTeam.map(\.name)) }
    /// Выбрали плашкой — он; назвали в словах — тот, кого назвали.
    private var member: ObjectTeamMember? {
        if let person { return store.projectTeam.first { $0.id == person } }
        return nobody ? nil : phrase.person.flatMap { store.projectTeam.indices.contains($0) ? store.projectTeam[$0] : nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            picture
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if spot == nil { Text("Нажмите место на фото").font(.title2.weight(.semibold)).foregroundStyle(Theme.ink) } else { form }
                    if !problem.isEmpty { Text(problem.tr).font(.subheadline).foregroundStyle(Theme.danger) }
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 330)
        }
        .screenBackground()
        .maketPinned {
            PrimaryButton(title: "Добавить задачу", icon: "checkmark") { save() }.disabled(spot == nil || clean.isEmpty)
        }
        .overlay(alignment: .topLeading) { CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { dismiss() }.padding(16) }
        .overlay(alignment: .topTrailing) { CircleGlassButton("arrow.counterclockwise", label: "Снять заново", tone: .dark, action: again).padding(16) }
        .onChange(of: ear.text) { _, text in if ear.listening { words = [typed, text].filter { !$0.isEmpty }.joined(separator: " ") } }
        .onDisappear { ear.stop() }
        .helperScreen("Показать место")
        .interactiveDismissDisabled(spot != nil)
        .holdsScreen(spot != nil)
    }

    private var picture: some View {
        GeometryReader { box in
            let size = photo.image.size, scale = min(box.size.width / max(size.width, 1), box.size.height / max(size.height, 1))
            let shown = CGSize(width: size.width * scale, height: size.height * scale)
            Image(uiImage: photo.image).resizable().frame(width: shown.width, height: shown.height)
                .overlay { if let spot { SpotRing().position(x: spot.x * shown.width, y: spot.y * shown.height) } }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    spot = CGPoint(x: min(max(value.location.x / max(shown.width, 1), 0), 1), y: min(max(value.location.y / max(shown.height, 1), 0), 1))
                }.onEnded { _ in
                    Haptics.success()
                    // Место показали — сразу слушаем: руки заняты телефоном.
                    if clean.isEmpty, !ear.listening { typed = ""; Task { await ear.start() } }
                })
                .frame(width: box.size.width, height: box.size.height)
                .accessibilityLabel(Text("Фото места"))
                .accessibilityAction(named: Text("Отметить середину")) { spot = CGPoint(x: 0.5, y: 0.5) }
        }
        .background(Theme.scene)
    }

    @ViewBuilder private var form: some View {
        HStack(spacing: 8) {
            TextField(ear.listening ? "Говорите…" : "Опустить розетку на 20 см", text: $words, axis: .vertical).lineLimit(1...3).font(.title3).focused($writing)
                .padding(.horizontal, 14).frame(minHeight: 56).fieldSurface(focused: writing)
            Button {
                Haptics.tap()
                if ear.listening { ear.stop() } else { writing = false; typed = clean; Task { await ear.start() } }
            } label: { Image(systemName: ear.listening ? "stop.fill" : "mic.fill").font(.title3.weight(.semibold)).frame(width: 56, height: 56).maketActionPlate(true) }
                .buttonStyle(PressScaleStyle(scale: 0.95)).accessibilityLabel(ear.listening ? "Остановить запись" : "Сказать")
        }
        DictationProblem(voice: ear)
        if !store.projectTeam.isEmpty {
            chips("Кому") { ForEach(store.projectTeam) { one in chip(one.name, on: member?.id == one.id) { nobody = member?.id == one.id; person = nobody ? nil : one.id } } }
        }
        if store.floorPlans.count > 1 {
            chips("Где") { ForEach(store.floorPlans) { plan in chip(plan.name.tr, on: room == plan.id) { room = room == plan.id ? nil : plan.id } } }
        }
        if let due = phrase.due { Label(TaskWords.due(ProjectTask(title: "", dueDate: due)), systemImage: "calendar").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted) }
    }

    private func chips<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.tr).font(.footnote).foregroundStyle(Theme.muted)
            ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { content() } }.scrollClipDisabled()
        }
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); action() } label: { Text(verbatim: title).font(.subheadline.weight(.semibold)).lineLimit(1).padding(.horizontal, 15).frame(minHeight: 44).maketChoice(on) }
            .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func save() {
        guard let spot, !clean.isEmpty else { return }
        ear.stop()
        let said = phrase, title = said.title.isEmpty ? clean : said.title, place = room ?? (store.floorPlans.count == 1 ? store.floorPlans.first?.id : nil)
        var task = ProjectTask(title: title, assignee: member?.name ?? "", dueDate: said.due, assigneePhone: member?.phone, assigneeTelegram: member?.telegram, roomID: place)
        if said.timed { task = task.reminding(at: nil) }
        do {
            task.photo = try store.addProjectPhoto(SpotMark.drawn(on: photo.image, at: spot), caption: title, roomID: place, wall: nil, hidden: nil, takenAt: photo.takenAt)
        } catch {
            problem = "Фото не сохранилось: на iPhone мало места."
            Haptics.warning()
            return
        }
        store.saveTask(task)
        Haptics.success()
        dismiss()
        done(task)
    }
}

/// Кольцо «здесь» на экране.
private struct SpotRing: View {
    var body: some View {
        ZStack {
            Circle().strokeBorder(Color.black.opacity(0.45), lineWidth: 7).frame(width: 62, height: 62)
            Circle().strokeBorder(Theme.fill, lineWidth: 4).frame(width: 60, height: 60)
            Circle().fill(Theme.fill).frame(width: 12, height: 12)
        }
        .allowsHitTesting(false)
    }
}

enum SpotMark {
    /// То же кольцо на самом снимке; до 2400 точек — мастеру больше ни к чему.
    static func drawn(on image: UIImage, at spot: CGPoint) -> UIImage {
        let k = min(1, 2400 / max(image.size.width, image.size.height, 1)), size = CGSize(width: image.size.width * k, height: image.size.height * k)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
            let center = CGPoint(x: spot.x * size.width, y: spot.y * size.height), r = max(size.width, size.height) / 18
            func ring(_ radius: CGFloat, _ width: CGFloat, _ color: UIColor) {
                let path = UIBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                path.lineWidth = width
                color.setStroke()
                path.stroke()
            }
            ring(r, r / 4, UIColor.black.withAlphaComponent(0.5))
            ring(r, r / 7, Brand.markFill)
            Brand.markFill.setFill()
            UIBezierPath(ovalIn: CGRect(x: center.x - r / 6, y: center.y - r / 6, width: r / 3, height: r / 3)).fill()
        }
    }
}

// MARK: - Каждому своё: готовые сообщения по людям

/// Что сказать одному человеку.
struct PersonLetter: Identifiable, Equatable {
    var member: ObjectTeamMember?
    let name: String
    /// Строки на экране: дела или новые дни.
    let lines: [String]
    let text: String
    /// Фото к сообщению — файлы.
    var photos: [URL] = []
    /// У него открыта ссылка: на странице это уже есть.
    var linked = false
    var id: String { (member?.id.uuidString ?? "") + name }
}

struct LettersSheet: View {
    /// Русские ключи.
    let title: String
    let note: String
    let letters: [PersonLetter]
    var close: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        MaketFitSheet {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: title, note: note)
                ForEach(letters) { row($0) }
                MaketButton(title: "Готово", primary: false, fill: true) { close(); dismiss() }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
    }

    private func row(_ letter: PersonLetter) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                MWAvatar(name: letter.name, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: letter.name).font(.headline).foregroundStyle(Theme.ink)
                    ForEach(letter.lines, id: \.self) { Text(verbatim: $0).font(.subheadline).foregroundStyle(Theme.inkSecondary) }
                    if letter.linked { Label("Уже на его странице по ссылке", systemImage: "checkmark").font(.footnote.weight(.semibold)).foregroundStyle(Theme.success) }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            if !letter.photos.isEmpty {
                // С фото — сообщением iPhone или любым приложением: в ссылку чата картинку не вложить.
                MaketButton(title: "Отправить с фото", icon: "paperplane", primary: false, fill: true) {
                    if ContactActions.canMessage(letter.member?.phone, photos: letter.photos) { ContactActions.send(text: letter.text, photos: letter.photos, to: letter.member?.phone) }
                    else { ContactActions.share([letter.text] + letter.photos) }
                }
            } else if letter.member?.phone?.isEmpty == false || letter.member?.telegram?.isEmpty == false {
                WriteMenu(name: letter.name, phone: letter.member?.phone, telegram: letter.member?.telegram, text: letter.text) { MaketButtonFace(title: "Отправить", icon: "paperplane", kind: .second) }
            } else {
                MaketButton(title: "Отправить", icon: "paperplane", primary: false, fill: true) { ContactActions.share([letter.text]) }
            }
        }
        .padding(16).softCard()
    }
}

extension AppStore {
    /// Новые задачи — письмами по людям: каждому только своё. Задачи без человека никому не уходят.
    func taskLetters(_ tasks: [ProjectTask]) -> [PersonLetter] {
        var names: [String] = []
        for task in tasks where !task.assignee.isEmpty && !names.contains(where: { ContractorKit.same($0, task.assignee) }) { names.append(task.assignee) }
        return names.map { name in
            let own = tasks.filter { ContractorKit.same($0.assignee, name) }, member = projectTeam.first { ContractorKit.same($0.name, name) }
            let lines = own.map { $0.dueDate == nil ? $0.title : $0.title + " — " + TaskWords.due($0) }
            let first = name.split(separator: " ").first.map(String.init) ?? name
            let head = String(format: "Здравствуйте, %1$@! По объекту «%2$@»:".tr, first, projectDisplayName)
            return PersonLetter(member: member, name: name, lines: lines, text: ([head] + lines.map { "• " + $0 }).joined(separator: "\n"), photos: photoFiles(own.compactMap(\.photo)),
                                linked: member.flatMap { CrewInbox.shared.own($0.id, in: activeWorkspace) } != nil)
        }
    }
}
