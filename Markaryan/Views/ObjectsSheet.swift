import SwiftUI
import UniformTypeIdentifiers

// MARK: - «Мои объекты»: окно из шапки любой вкладки
// Каждый объект — большая карточка: снимок, площадь, этап и сколько дел ждёт; касание открывает его и закрывает окно. Остальное —
// в «…» у каждого (Views/ObjectPage.swift). Шаги окна («Новый объект», «Открыть по коду», «Архив», «Без объекта») идут внутри него.

struct ObjectsSheet: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var archive = MaketObjectArchive.shared
    @ObservedObject private var undo = UndoCenter.shared
    @Environment(\.openPlace) private var open
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Мои объекты")
                if !store.listedObjects.isEmpty { list }
                actions
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .maketPinned {
            MaketButtonRow {
                MaketButton(title: "Новый", icon: "plus", fill: true) { open(.newObject) }
                MaketButton(title: "Открыть по коду", icon: "qrcode", primary: false, fill: true) { open(.joinByCode) }
            }
        }
        .helperScreen("Мои объекты")
        // Этап «Закупка» и «ждут вас» знают о покупках только отсюда.
        .task { await PurchaseFacts.shared.refresh(store) }
    }

    // MARK: Объекты

    private var list: some View {
        VStack(spacing: 12) { ForEach(store.listedObjects) { card($0) } }
    }

    private func card(_ object: ProjectWorkspace) -> some View {
        let isOpen = object.id == store.activeProjectID
        return Button { choose(object.id) } label: { ObjectCard(object: object, isOpen: isOpen) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .accessibilityAddTraits(isOpen ? .isSelected : [])
            .overlay(alignment: .topTrailing) {
                Button { Haptics.tap(); open(.objectCard(object.id)) } label: { ObjectCardMore() }
                    .buttonStyle(PressScaleStyle(scale: 0.94))
                    .accessibilityLabel(Text(verbatim: "Ещё".tr + ": " + object.displayName))
            }
    }

    // MARK: Ниже списка

    /// «объектов: 2 · записей: 1».
    private var removedLine: String {
        let objects = archive.trashed.isEmpty ? nil : String(format: "объектов: %lld".tr, archive.trashed.count)
        let records = undo.past.isEmpty ? nil : String(format: "записей: %lld".tr, undo.past.count)
        return [objects, records].compactMap { $0 }.joined(separator: " · ")
    }

    private var actions: some View {
        let archived = store.archivedCount
        return MaketActionGroup {
            MaketActionRow(symbol: "tray", title: "Без объекта", detail: looseLine, value: store.inObject ? nil : "Сейчас", valueKind: .accent,
                           separator: true) { workLoose() }
            if archived > 0 {
                MaketActionRow(symbol: "archivebox", title: "Архив", detail: String(format: "объектов: %lld".tr, archived), separator: true) { open(.archive) }
            }
            if !archive.trashed.isEmpty || !undo.past.isEmpty {
                MaketActionRow(symbol: "trash", title: "Удалённое", detail: removedLine, separator: true) { open(.trash) }
            }
            MaketActionRow(symbol: "eye", title: "Пример: Дом в соснах", detail: "посмотреть готовое", clip: "house") { open(.example) }
        }
    }

    /// Пусто — зачем это; есть сделанное — что именно лежит без объекта.
    private var looseLine: String {
        let contents = store.looseContents()
        return contents.isEmpty ? "снять или посчитать, не заводя объект" : contents.parts.compactMap { contents.line($0) }.joined(separator: " · ")
    }

    // MARK: Действия

    /// Выбрали объект — окно закрывается, он открыт на всех вкладках.
    private func choose(_ id: UUID) {
        Haptics.selection()
        store.selectProject(id)
        dismiss()
    }

    /// Там уже что‑то лежит — показываем это (перенести в объект — там же); пусто — просто работаем без объекта.
    private func workLoose() {
        if store.looseContents().isEmpty { store.workWithoutObject(); dismiss() } else { open(.library(AppStore.looseWorkID)) }
    }
}

/// Что с объектом одной строкой: «72 м² · этап 3 из 6».
struct ObjectLine {
    let text: String
    /// Сколько пройдено, 0…1.
    let share: Double

    @MainActor init(_ object: ProjectWorkspace, _ store: AppStore, stage named: Bool = true) {
        let path = MaketPath.of(object, store: store), all = MaketStage.allCases.count
        var parts: [String] = []
        if path.area >= 0.5 { parts.append(Units.area(path.area, digits: 0)) }
        if object.isBlank, path.isEmpty {
            parts.append("пока пусто".tr)
            share = 0
        } else if let stage = path.current {
            if named { parts.append(String(format: "этап %lld из %lld".tr, stage.number, all)) }
            share = Double(stage.number - 1) / Double(all)
        } else {
            if named { parts.append("все этапы пройдены".tr) }
            share = 1
        }
        text = parts.joined(separator: " · ")
    }
}

/// Большая карточка объекта: снимок, имя, что с ним и полоса пройденного. Открытый — в жёлтой рамке.
struct ObjectCard: View {
    let object: ProjectWorkspace
    var isOpen = false
    /// «Ждут вас» — только в «Моих объектах»; в архиве они ни к чему.
    var full = true
    /// Номер этапа; в паспорте рядом «Что сейчас делают» — там он спорил бы с выбором человека.
    var stage = true
    @EnvironmentObject private var store: AppStore
    /// Крупный шрифт — выше карточка: имя не залезает под кнопки сверху.
    @ScaledMetric(relativeTo: .title2) private var tall: CGFloat = 172

    private var waiting: Int {
        guard full else { return 0 }
        return store.waiting(in: object, purchase: PurchaseFacts.shared.waiting(object.id)).filter(\.isPressing).count
    }

    var body: some View {
        let line = ObjectLine(object, store, stage: stage), waiting = self.waiting
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        Color.clear.frame(height: min(tall, 260))
            .overlay { ObjectCover(object: object) }
            .overlay {
                LinearGradient(stops: [.init(color: Color.black.opacity(0), location: 0.3), .init(color: Color.black.opacity(0.78), location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: object.displayName).maketFont(24, .semibold, relativeTo: .title2).tracking(-0.7).lineLimit(1).minimumScaleFactor(0.7)
                    if !line.text.isEmpty { Text(verbatim: line.text).font(.subheadline).opacity(0.85).lineLimit(1).minimumScaleFactor(0.8) }
                    if full {
                        GeometryReader { box in
                            Capsule().fill(Theme.onScene.opacity(0.3))
                                .overlay(alignment: .leading) { Capsule().fill(Theme.sceneAccent).frame(width: box.size.width * line.share) }
                        }
                        .frame(height: 4).padding(.top, 7)
                    }
                }
                .foregroundStyle(Theme.onScene)
                .padding(18)
            }
            .overlay(alignment: .topLeading) {
                if waiting > 0 {
                    Text(verbatim: String(format: "ждут вас: %lld".tr, waiting)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 12).padding(.vertical, 6).background(Theme.sceneAccent, in: Capsule()).padding(14)
                }
            }
            .clipShape(shape)
            .overlay { if isOpen { shape.strokeBorder(Theme.fill, lineWidth: 2.5) } }
            .contentShape(shape)
            .accessibilityElement(children: .combine)
    }
}

/// Круглая «…» на карточке объекта.
struct ObjectCardMore: View {
    var body: some View {
        Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(Theme.onScene)
            .frame(width: 44, height: 44).background(Theme.photoTag.opacity(0.7), in: Circle())
            .padding(12).contentShape(Rectangle())
    }
}

/// Чем показать объект: последний свой снимок, макет своих комнат, а пока ничего нет — дом или голые стены.
struct ObjectCover: View {
    let object: ProjectWorkspace
    @EnvironmentObject private var store: AppStore

    private var photo: URL? {
        object.projectPhotos.sorted { $0.date > $1.date }.lazy.compactMap { store.projectPhotoURL($0) }.first
    }

    var body: some View {
        let layout = MaketLayout.cached(object.floorPlans)
        Color.clear.overlay {
            if let photo {
                LocalThumbnail(url: photo, maxPixel: 1000)
            } else if !layout.isEmpty {
                MaketModelView(layout: layout, threeD: true, selected: .constant(nil), showChips: false, interactive: false, showsSizes: false,
                               insets: EdgeInsets(top: 10, leading: 60, bottom: 34, trailing: 24))
                    .background(Theme.heroPanel).environment(\.colorScheme, .dark)
            } else if object.kind == .house {
                Image("house-day").resizable().scaledToFill()
            } else {
                Image("room-before").resizable().scaledToFill()
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - «Новый объект»

/// «Что строим?» — четыре картинки: нажали — объект уже есть, и можно начинать. Название подставлено, этаж, адрес и площадь
/// спросит паспорт или впишет обмер. Хотите назвать сразу — тихая строка внизу. Пустой безымянный объект получает имя, второй не
/// заводится; дальше — «Объекты», а у участка — сразу его план.
struct NewObjectPage: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.windowTop) private var windowTop
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var name = ""
    @State private var address = ""
    @State private var naming = false
    /// Уже создаём: второе касание второй объект не заведёт.
    @State private var made = false
    @FocusState private var typing: Bool

    /// Что строим: участок — это дом без дома, сначала нужен план земли.
    private struct Choice: Identifiable {
        let id: String
        let title: String
        let usual: String
        let picture: String
        let kind: ProjectKind
        var opens: AppPlace = .tab(.objects)
    }
    private static let choices: [Choice] = [
        Choice(id: "apartment", title: "Квартира", usual: "Моя квартира", picture: "home-living", kind: .apartment),
        Choice(id: "house", title: "Дом", usual: "Мой дом", picture: "house-lit", kind: .house),
        Choice(id: "plot", title: "Участок", usual: "Мой участок", picture: "new-plot", kind: .house, opens: .parcel),
        Choice(id: "premises", title: "Помещение", usual: "Моё помещение", picture: "home-shop", kind: .premises),
    ]

    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Что строим?").maketFont(31, .semibold, relativeTo: .largeTitle).tracking(-0.9).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    Text("Нажмите картинку. Остальное спросим потом.").font(.body).foregroundStyle(Theme.inkSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, windowTop ? 4 : 64)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: type.isBig ? 1 : 2), spacing: 12) {
                    ForEach(Self.choices) { card($0) }
                }
                if naming { fields } else {
                    Button { Haptics.tap(); withAnimation(.snappy) { naming = true }; typing = true } label: {
                        Text("Сначала ввести название").font(.headline.weight(.semibold)).foregroundStyle(Theme.accent).frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .overlay(alignment: .topLeading) {
            // В окне крестик уже стоит в полосе сверху: второй не нужен.
            if !windowTop { CircleGlassButton("xmark", label: "Закрыть") { dismiss() }.padding(.leading, 16).padding(.top, 14) }
        }
        .toolbar(windowTop ? .automatic : .hidden, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .helperScreen("Новый объект")
        // Название или адрес уже введены — ссылка или голос окно не закроют.
        .holdsScreen(!made && (!name.isEmpty || !address.isEmpty))
    }

    private func card(_ choice: Choice) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        return Button { create(choice) } label: {
            // Окно на iPad ниже телефона: все четыре картинки должны быть видны сразу.
            Color.clear.aspectRatio(type.isBig ? 1.9 : UIDevice.current.userInterfaceIdiom == .pad ? 1.4 : 0.92, contentMode: .fit)
                .overlay { picture(choice.picture) }
                .clipped()
                .overlay { LinearGradient(stops: [.init(color: .black.opacity(0), location: 0.45), .init(color: .black.opacity(0.75), location: 1)], startPoint: .top, endPoint: .bottom) }
                .overlay(alignment: .bottomLeading) {
                    Text(choice.title.tr).maketFont(21, .semibold, relativeTo: .title3).tracking(-0.4).foregroundStyle(Theme.onScene).lineLimit(1).minimumScaleFactor(0.7).padding(16)
                }
                .clipShape(shape).contentShape(shape)
                .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .disabled(made)
        .accessibilityHint(Text("Создать и начать"))
    }

    /// Своего снимка участка в приложении нет: трава и колышки разметки — рисунком.
    @ViewBuilder private func picture(_ name: String) -> some View {
        if name == "new-plot" { NewPlotPicture() } else { Image(name).resizable().scaledToFill() }
    }

    private var fields: some View {
        VStack(spacing: 10) {
            field(TextField("Название", text: $name).focused($typing).submitLabel(.done))
            field(TextField("Адрес — по желанию", text: $address).submitLabel(.done).textContentType(.fullStreetAddress))
            Text("Теперь нажмите картинку — объект появится с этим названием.").captionStyle().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func field(_ content: some View) -> some View {
        content.font(.body.weight(.semibold)).foregroundStyle(Theme.ink).padding(.horizontal, 20).frame(minHeight: 60)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    /// Имя по умолчанию: «Моя квартира», второе — «Моя квартира 2».
    private func usual(_ choice: Choice) -> String {
        let base = choice.usual.tr, taken = Set(store.objects.map { $0.passport.name.lowercased() })
        guard taken.contains(base.lowercased()) else { return base }
        return (2...99).lazy.map { base + " \($0)" }.first { !taken.contains($0.lowercased()) } ?? base
    }

    private func create(_ choice: Choice) {
        guard !made else { return }
        made = true
        let form = (name: clean.isEmpty ? usual(choice) : clean, address: address)
        Haptics.success()
        DispatchQueue.main.async {
            store.startObject(name: form.name, address: form.address, kind: choice.kind, floor: nil)
            AppNavigator.shared.go(choice.opens)
        }
    }
}

/// Участок: трава, дорожка света и колышки со шнуром.
private struct NewPlotPicture: View {
    var body: some View {
        Canvas { context, size in
            let whole = CGRect(origin: .zero, size: size)
            context.fill(Path(whole), with: .linearGradient(Gradient(colors: [Theme.rgb(0xA9C7E8), Theme.rgb(0xDCE7EE)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height * 0.4)))
            let ground = CGRect(x: 0, y: size.height * 0.36, width: size.width, height: size.height * 0.64)
            context.fill(Path(ground), with: .linearGradient(Gradient(colors: [Theme.rgb(0x9DB66E), Theme.rgb(0x6E8F45)]), startPoint: CGPoint(x: 0, y: ground.minY), endPoint: CGPoint(x: 0, y: ground.maxY)))
            // Контур в перспективе: дальняя сторона короче.
            let corners = [CGPoint(x: 0.3, y: 0.46), CGPoint(x: 0.72, y: 0.46), CGPoint(x: 0.9, y: 0.72), CGPoint(x: 0.1, y: 0.72)].map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
            var line = Path()
            line.addLines(corners)
            line.closeSubpath()
            context.fill(line, with: .color(Theme.rgb(0xFFFFFF).opacity(0.14)))
            context.stroke(line, with: .color(Theme.rgb(0xFFC400)), style: StrokeStyle(lineWidth: 3, dash: [9, 5]))
            for point in corners {
                let tall = size.height * (point.y / size.height) * 0.13
                context.fill(Path(CGRect(x: point.x - 3, y: point.y - tall, width: 6, height: tall)), with: .color(Theme.rgb(0x7A5230)))
                context.fill(Path(CGRect(x: point.x - 4, y: point.y - tall, width: 8, height: 6)), with: .color(Theme.rgb(0xFFC400)))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Файл копии

extension View {
    /// «Открыть файл копии»: выбор файла .smetapro и восстановление объекта; потом — «Объекты».
    func opensBackupFile(_ shown: Binding<Bool>) -> some View { modifier(BackupFileOpener(shown: shown)) }
}

private struct BackupFileOpener: ViewModifier {
    @EnvironmentObject private var store: AppStore
    @Binding var shown: Bool

    private static let type = UTType(filenameExtension: SmetaProBackup.fileExtension) ?? .data

    func body(content: Content) -> some View {
        content.fileImporter(isPresented: $shown, allowedContentTypes: [Self.type, .data]) { result in
            guard case .success(let url) = result else { return }
            Task {
                let open = url.startAccessingSecurityScopedResource()
                // Сначала закрыть окно: восстановленный объект открывается в «Объектах».
                await AppNavigator.shared.go(.tab(.objects)).value
                await store.restoreBackupFile(url)
                if open { url.stopAccessingSecurityScopedResource() }
            }
        }
    }
}
