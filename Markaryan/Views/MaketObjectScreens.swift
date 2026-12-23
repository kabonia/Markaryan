import SwiftUI
import UIKit

// MARK: - Экраны объекта для полок главной: «Рендер», «Варианты», «Документы»
// Каждый — про открытый объект целиком: что уже есть и откуда сделать новое. Ничего не считают сами — ведут в
// настоящие места: страница комнаты (дизайн, варианты, рендер), «Экспорт и отправка», смета по документам, приёмка.

/// Рендеры объекта: визуализации, добавленные в объект, «как станет» по комнатам и картинки ИИ из «Фото и файлов».
/// Ниже — комнаты: у каждой «Сделать рендер» ведёт на страницу комнаты, где рендер и запускается.
struct MaketObjectRendersView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    struct Shot: Identifiable {
        let id: String
        let image: UIImage
        /// Уже переведённая подпись.
        let caption: String
    }

    @State private var shots: [Shot] = []
    @State private var loaded = false
    @State private var opened: Shot?
    @State private var room: UUID?
    @State private var launch: ShowcaseItem?
    @State private var watch: ShowcaseStart?

    private var plans: [FloorPlan] { store.floorPlans.sorted { $0.createdAt < $1.createdAt } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Пункт один — правая кнопка сразу открывает «Фото 360°» и подписана, без меню «…».
                MaketTopBar(title: "Рендер".tr, subtitle: store.projectDisplayName + (shots.isEmpty ? "" : " · \(shots.count)"),
                            trailingSymbol: "pano", trailingCaption: "Фото 360°",
                            trailingAction: { launch = ShowcaseItem.all.first { $0.id == "live360" } },
                            back: { dismiss() }) {
                    Button { launch = ShowcaseItem.all.first { $0.id == "live360" } } label: { Label("Фото 360°", systemImage: "pano") }
                }
                if loaded && shots.isEmpty {
                    MaketObjectEmptyCard(icon: "render", title: "Рендеров пока нет",
                                         text: plans.isEmpty ? "Снимите комнату — и сделайте её рендер в выбранном стиле."
                                                             : "Выберите комнату ниже — рендер покажет, как она будет выглядеть.")
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(shots) { shot in
                            Button { opened = shot } label: {
                                Color.clear
                                    .aspectRatio(4.0 / 3.0, contentMode: .fit)
                                    .overlay { Image(uiImage: shot.image).resizable().scaledToFill() }
                                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                    .overlay(alignment: .bottomLeading) {
                                        Text(shot.caption).font(.footnote.weight(.semibold)).foregroundStyle(Color.white)
                                            .lineLimit(1)
                                            .padding(.horizontal, 8).padding(.vertical, 4)
                                            .background(Theme.heroShade, in: MaketPlate())
                                            .padding(8)
                                    }
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.97))
                            .accessibilityLabel(Text(shot.caption))
                        }
                    }
                }
                if !plans.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("Сделать рендер комнаты").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                            .accessibilityAddTraits(.isHeader)
                        MaketInfoButton("Что такое рендер",
                                        text: "Картинка комнаты, похожая на фотографию: ваши стены, окна и выбранный дизайн. Делает ИИ, за кредиты — цена видна до запуска.")
                    }
                    .padding(.top, 6)
                    Text("Нажмите на комнату: откроется её страница, там рендер и запускается. Без дизайна сначала подберите стиль.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 10) {
                        ForEach(plans) { plan in
                            MaketObjectRoomRow(plan: plan, detail: plan.proposals.isEmpty ? "сначала дизайн" : "дизайн готов",
                                               action: plan.proposals.isEmpty ? "Дизайн" : "Рендер") { room = plan.id }
                        }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 28)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .background { MeshBackground().ignoresSafeArea() }
        .toolbar(.hidden, for: .navigationBar)
        .helperScreen("Рендер объекта")
        .navigationDestination(item: $room) { PlaceView(.room($0, .design)) }
        .modifier(FeatureLauncher(open: $launch, watch: $watch))
        .sheet(item: $opened) { shot in MaketImageViewer(image: shot.image, title: shot.caption) }
        .task(id: store.activeProjectID) { await load() }
    }

    /// Картинки читаются с диска в фоне, один раз на открытие экрана (и при смене объекта).
    private func load() async {
        let object = store.activeProjectID
        let links = object.map { ObjectLinks.shared.items(in: $0, kind: .picture) } ?? []
        let rooms = plans.map { ($0.id, $0.name.tr) }
        let photos = store.projectPhotos.filter(ObjectMediaView.isAI).sorted { $0.createdAt > $1.createdAt }
            .compactMap { photo in store.projectPhotoURL(photo).map { (photo.id, $0, photo.caption) } }
        let found = await Task.detached(priority: .userInitiated) { () -> [Shot] in
            var out: [Shot] = []
            for (id, name) in rooms {
                if let image = RoomLookStore.load(id) { out.append(Shot(id: "look-\(id)", image: image, caption: name)) }
            }
            for link in links {
                if let image = ObjectPictures.load(link.itemID) {
                    out.append(Shot(id: "link-\(link.itemID)", image: image, caption: link.title))
                }
            }
            for (id, url, caption) in photos.prefix(40) {
                if let image = UIImage(contentsOfFile: url.path) {
                    out.append(Shot(id: "photo-\(id)", image: image, caption: caption.tr))
                }
            }
            return out
        }.value
        shots = found
        loaded = true
    }
}

/// Варианты дизайна объекта: по каждой комнате — сколько вариантов и в каких стилях; касание открывает страницу
/// комнаты, где варианты сравнивают, выбирают и делают новые.
struct MaketObjectVariantsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var room: UUID?
    @State private var photoDesign = false

    private var plans: [FloorPlan] { store.floorPlans.sorted { $0.createdAt < $1.createdAt } }
    private var total: Int { plans.reduce(0) { $0 + $1.proposals.count } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MaketTopBar(title: "Варианты дизайна".tr,
                            subtitle: store.projectDisplayName + (total > 0 ? " · " + String(format: "вариантов: %lld".tr, total) : ""),
                            trailingSymbol: "photo.artframe", trailingCaption: "По фото",
                            trailingAction: { photoDesign = true },
                            back: { dismiss() }) {
                    Button { photoDesign = true } label: { Label("Дизайн по фото", systemImage: "photo.artframe") }
                }
                if plans.isEmpty {
                    MaketObjectEmptyCard(icon: "variants", title: "Пока нет комнат",
                                         text: "Снимите или нарисуйте комнату — и подберите для неё несколько вариантов дизайна.")
                    MaketButton(title: "Дизайн по фото", icon: "photo.artframe", fill: true) { photoDesign = true }
                } else {
                    MaketHint("Нажмите на комнату — там варианты сравнивают, выбирают лучший и подбирают новые.",
                              key: "object.variants.tap-room")
                    ForEach(plans) { plan in variantsCard(plan) }
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 28)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .background { MeshBackground().ignoresSafeArea() }
        .toolbar(.hidden, for: .navigationBar)
        .helperScreen("Варианты дизайна")
        .navigationDestination(item: $room) { PlaceView(.room($0, .design)) }
        .navigationDestination(isPresented: $photoDesign) { PhotoDesignView() }
    }

    private func variantsCard(_ plan: FloorPlan) -> some View {
        let proposals = plan.proposals.sorted { $0.createdAt > $1.createdAt }
        return Button { Haptics.tap(); room = plan.id } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    MaketRoomThumb(planID: plan.id, size: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(plan.name.tr).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                        Text(proposals.isEmpty ? "вариантов пока нет".tr : String(format: "вариантов: %lld".tr, proposals.count))
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 6)
                    Text((proposals.isEmpty ? "Подобрать" : "Сравнить").tr)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accentDeep)
                        .padding(.horizontal, 12).frame(height: 34)
                        .background(Theme.accentTint, in: MaketPlate())
                        .fixedSize()
                }
                if !proposals.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(proposals.prefix(6)) { proposal in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 3) {
                                        ForEach(Array(proposal.palette.prefix(4).enumerated()), id: \.offset) { _, hex in
                                            Circle().fill(Color(hex: hex) ?? Theme.track).frame(width: 14, height: 14)
                                        }
                                    }
                                    Text(proposal.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                                    Text(proposal.style).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                                }
                                .frame(width: 140, alignment: .leading)
                                .padding(10)
                                .glassPanel(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                        }
                    }
                }
            }
            .padding(14)
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

/// Документы объекта: готовые сразу (смета, чертежи, план DXF, 3D‑модель, акт скрытых работ), сметы по документам,
/// договор и платежи, приёмка — и «Экспорт и отправка».
struct MaketObjectDocsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @ObservedObject private var links = ObjectLinks.shared
    @ObservedObject private var billing = BillingCenter.shared
    @State private var export: Set<ExportSendSheet.Format>?
    @State private var estimate: String?
    @State private var media = false
    @State private var launch: ShowcaseItem?
    @State private var watch: ShowcaseStart?

    private struct Ready: Identifiable {
        let format: ExportSendSheet.Format
        /// Русские ключи.
        let title: String
        let note: String
        let badge: String
        var id: String { format.rawValue }
    }

    private let ready: [Ready] = [
        Ready(format: .smeta, title: "Смета", note: "по комнатам, с ценами города", badge: "PDF"),
        Ready(format: .drawings, title: "Чертежи", note: "планы, развёртки, размеры", badge: "PDF"),
        Ready(format: .dxf, title: "План квартиры", note: "для AutoCAD и проектировщика", badge: "DXF"),
        Ready(format: .model, title: "3D‑модель", note: "квартира целиком", badge: "3D"),
        Ready(format: .act, title: "Акт скрытых работ", note: "с фото до закрытия стен", badge: "PDF"),
        Ready(format: .csv, title: "Таблица сметы", note: "для Excel и Numbers", badge: "CSV"),
    ]

    private var estimates: [ObjectLinks.Link] {
        guard let object = store.activeProjectID else { return [] }
        return links.items(in: object, kind: .docEstimate).sorted { $0.addedAt > $1.addedAt }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MaketTopBar(title: "Документы".tr, subtitle: store.projectDisplayName, trailingCaption: "Ещё", back: { dismiss() }) {
                    Button { export = [.smeta, .act] } label: { Label("Экспорт и отправка", systemImage: "square.and.arrow.up") }
                    Button { media = true } label: { Label("Фото и файлы", systemImage: "photo.on.rectangle") }
                }
                section("Готовы сразу · бесплатно")
                VStack(spacing: 0) {
                    ForEach(Array(ready.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().overlay(Theme.hairline).padding(.leading, 62) }
                        docRow(badge: item.badge, title: item.title.tr, note: item.note.tr) { export = [item.format] }
                    }
                }
                .padding(.horizontal, 14)
                .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))

                section("Договор и приёмка")
                VStack(spacing: 0) {
                    docRow(symbol: "signature", title: "Договор с мастером".tr, note: "сроки, цена и платежи по этапам".tr) { open(.contracts) }
                    Divider().overlay(Theme.hairline).padding(.leading, 62)
                    docRow(symbol: "banknote", title: "Платежи по договору".tr, note: "этапы, суммы и сроки".tr) {
                        MoneyHubSection.payments.open(in: store)
                    }
                    Divider().overlay(Theme.hairline).padding(.leading, 62)
                    docRow(symbol: "checkmark.shield", title: "Акт приёмки".tr, note: "проверка по нормам и подпись".tr, price: price("acceptance")) {
                        launch = ShowcaseItem.all.first { $0.id == "acceptance" }
                    }
                    Divider().overlay(Theme.hairline).padding(.leading, 62)
                    docRow(symbol: "doc.text.magnifyingglass", title: "Проверка сметы бригады".tr, note: "по фото или PDF".tr, price: price("quoteCheck")) {
                        launch = ShowcaseItem.all.first { $0.id == "quoteCheck" }
                    }
                }
                .padding(.horizontal, 14)
                .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))

                section("Сметы по документам")
                if estimates.isEmpty {
                    docRow(symbol: "doc.on.doc", title: "Смета по чертежам".tr, note: "загрузите чертежи или ТЗ — ИИ посчитает объёмы и цены".tr,
                           price: price("docs")) {
                        launch = ShowcaseItem.all.first { $0.id == "docs" }
                    }
                    .padding(.horizontal, 14)
                    .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(estimates.enumerated()), id: \.element.id) { index, link in
                            if index > 0 { Divider().overlay(Theme.hairline).padding(.leading, 62) }
                            docRow(badge: "PDF", title: link.title, note: link.subtitle ?? link.addedAt.formatted(date: .abbreviated, time: .omitted)) {
                                estimate = link.itemID
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 28)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .background { MeshBackground().ignoresSafeArea() }
        .toolbar(.hidden, for: .navigationBar)
        .helperScreen("Документы объекта")
        .navigationDestination(item: $estimate) { DocEstimateResultLoader(id: $0) }
        .navigationDestination(isPresented: $media) { ObjectMediaView() }
        .modifier(FeatureLauncher(open: $launch, watch: $watch))
        .sheet(isPresented: Binding(get: { export != nil }, set: { if !$0 { export = nil } })) {
            ExportSendSheet(planID: nil, formats: export ?? [.smeta, .act])
        }
    }

    private func section(_ title: String) -> some View {
        Text(title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            .padding(.top, 4).padding(.horizontal, 4)
            .accessibilityAddTraits(.isHeader)
    }

    /// Цена функции витрины чипом — как в «Что умеет приложение» («4 кр.», «бесплатно»); nil — цены нет или она не пришла.
    private func price(_ id: String) -> CatalogPriceLabel? {
        FeatureCatalog.label(FeatureCatalog.price(of: id), billing: billing)
    }

    /// Строка документа: слева значок формата («PDF») или стеклянный значок, название, подпись, справа цена (у платного) и шеврон.
    private func docRow(badge: String? = nil, symbol: String? = nil, title: String, note: String, price: CatalogPriceLabel? = nil,
                        action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 12) {
                if let badge {
                    Text(verbatim: badge).font(.footnote.weight(.heavy)).foregroundStyle(Theme.accentDeep)
                        .frame(width: 40, height: 46)
                        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                } else if let symbol, let glass = GlassIcon.name(forSymbol: symbol, size: 44) {
                    GlassIconImage(name: glass, size: 44, radius: 13)
                } else if let symbol {
                    Image(systemName: symbol).font(.headline).foregroundStyle(Theme.accentDeep)
                        .frame(width: 44, height: 44)
                        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                    Text(note).font(.footnote).foregroundStyle(Theme.muted).lineLimit(2)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 6)
                if let price { CatalogPriceChip(label: price) }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
            }
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

// MARK: - Общие детали

/// Пустое состояние: стеклянный значок, заголовок и одна фраза.
struct MaketObjectEmptyCard: View {
    let icon: String
    /// Русские ключи.
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 10) {
            MaketShelfClipIcon(name: icon, size: 72, playing: true)
            Text(title.tr).font(.title3.weight(.bold)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
            Text(text.tr).font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
}

/// Строка комнаты: миниатюра, название, площадь и подпись, справа — действие капсулой.
struct MaketObjectRoomRow: View {
    let plan: FloorPlan
    /// Русские ключи.
    let detail: String
    let action: String
    let run: () -> Void

    var body: some View {
        Button { Haptics.tap(); run() } label: {
            HStack(spacing: 12) {
                MaketRoomThumb(planID: plan.id, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.name.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(Units.area(plan.area, digits: 1) + " · " + detail.tr).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 6)
                Text(action.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 14).frame(height: 34)
                    .background(Theme.accentGradient, in: MaketPlate())
                    .fixedSize()
            }
            .padding(12)
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

/// Картинка на весь экран: увеличение щипком, «Поделиться» и «Закрыть».
struct MaketImageViewer: View {
    let image: UIImage
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        NavigationStack {
            Image(uiImage: image).resizable().scaledToFit()
                .scaleEffect(max(1, zoom * pinch))
                .gesture(MagnificationGesture().updating($pinch) { value, state, _ in state = value }
                    .onEnded { zoom = min(4, max(1, zoom * $0)) })
                .onTapGesture(count: 2) { withAnimation(.snappy) { zoom = zoom > 1 ? 1 : 2 } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                .navigationTitle(Text(verbatim: title))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: Image(uiImage: image), preview: SharePreview(Text(verbatim: title), image: Image(uiImage: image))) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel(Text("Поделиться"))
                    }
                }
        }
    }
}
