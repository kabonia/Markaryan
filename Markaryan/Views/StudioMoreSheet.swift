import SwiftUI

// MARK: - «Ещё» студии: всё, что не поместилось в столбик справа, — четыре плитки с роликами и строки с пояснением
// Лист только спрашивает: что делает каждая строка, решает ProStudio.swift (`run` — запрос, как у голоса и «Поиска»).

struct StudioMoreSheet: View {
    @ObservedObject var studio: ProStudioController
    /// Свой проект (не пример): есть «Отправить» человеку из команды и «Переименовать».
    let own: Bool
    /// Где человек: «Квартира · 4 комнаты · 62 м²».
    let subtitle: String
    /// Действие по имени; лист к этому времени закрыт.
    let run: (Request) -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var billing = BillingCenter.shared

    enum Request {
        case send, networks, ruler, view, drawings, planPicture, modelApple, modelOther, estimatePDF
        case photo, file, shop, shopping, checks, rename, fit, help
    }

    private var rooms: Bool { !studio.rooms.isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ещё").maketFont(27, .black, relativeTo: .title).tracking(-0.6).foregroundStyle(Theme.ink)
                            .accessibilityAddTraits(.isHeader)
                        Text(subtitle).maketFont(15, .regular, relativeTo: .subheadline).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    CircleGlassButton("xmark", label: "Закрыть", size: 44) { dismiss() }
                }
                MaketClipShelf(items: tiles, columns: tiles.count)
                if rooms { furnitureRows }
                fileRows
                studioRows
            }
            .padding(.horizontal, 18)
            .padding(.top, 22)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .background(Theme.sheet.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationBackground(Theme.sheet)
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Theme.Radius.sheet)
    }

    /// Лист уходит, потом действие: второй лист поверх уходящего iOS не показывает.
    private func pick(_ request: Request) {
        dismiss()
        let run = run
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            run(request)
        }
    }

    private var tiles: [MaketGlassFunction] {
        var items = [MaketGlassFunction(id: "studio-send", icon: "send", title: "Отправить", note: "файлом или по ссылке") { pick(.send) }]
        if rooms {
            items.append(MaketGlassFunction(id: "studio-networks", icon: "ai", title: "Электрика и трубы", note: "на плане и в 3D") { pick(.networks) })
            items.append(MaketGlassFunction(id: "studio-ruler", icon: "ruler", title: "Рулетка", note: "длина, площадь") { pick(.ruler) })
        }
        items.append(MaketGlassFunction(id: "studio-view", icon: "studio", title: "Вид", note: "время суток, слои") { pick(.view) })
        return items
    }

    private var furnitureRows: some View {
        section("Своя мебель") {
            MaketActionRow(symbol: "camera.viewfinder", title: "Мебель по фото", detail: "ИИ узнает предмет и поставит в комнату",
                           value: MaketPrice.credits(.ownMaterial).map { CreditsText.count($0) }) { pick(.photo) }
            MaketActionRow(symbol: "doc.badge.plus", title: "3D‑модель из файла", detail: "USDZ, GLB, OBJ, STL", separator: true) { pick(.file) }
            if studio.selectedItem != nil {
                MaketActionRow(symbol: "cart.badge.plus", title: "Подобрать товар", detail: "настоящий товар вместо выбранного предмета",
                               separator: true) { pick(.shop) }
            }
            MaketActionRow(symbol: "cart", title: "Мебель к покупке", detail: "вся мебель проекта с товарами", separator: true) { pick(.shopping) }
        }
    }

    private var fileRows: some View {
        section("Файлы") {
            if rooms {
                MaketActionRow(symbol: "doc.text", title: "Чертежи", detail: own ? "разделы, оформление, печать" : "листы с размерами, PDF") { pick(.drawings) }
                MaketActionRow(symbol: "rublesign.circle", title: "Смета PDF", detail: studio.estimate.lines.isEmpty ? "сначала добавьте мебель или отделку" : "работы, материалы, мебель",
                               enabled: !studio.estimate.lines.isEmpty, separator: true) { pick(.estimatePDF) }
                MaketActionRow(symbol: "photo", title: "Картинка плана", detail: "план сверху с размерами", separator: true) { pick(.planPicture) }
            }
            MaketActionRow(symbol: "cube", title: "3D‑модель для iPhone", detail: "USDZ: откроется на iPhone, iPad и Mac", separator: rooms) { pick(.modelApple) }
            MaketActionRow(symbol: "cube.transparent", title: "3D‑модель для программ", detail: "GLB: Blender, сайты, Android", separator: true) { pick(.modelOther) }
        }
    }

    private var studioRows: some View {
        section("Студия") {
            if rooms {
                MaketActionRow(symbol: "checklist", title: "Площади и проверка", detail: "потолки, источник, что мешает пройти") { pick(.checks) }
            }
            if own, rooms {
                MaketActionRow(symbol: "pencil", title: "Переименовать", separator: true) { pick(.rename) }
            }
            MaketActionRow(symbol: "arrow.up.left.and.arrow.down.right", title: "Показать целиком", separator: rooms) { pick(.fit) }
            if rooms {
                MaketActionRow(symbol: "questionmark.circle", title: "Как пользоваться", detail: "четыре короткие подсказки", separator: true) { pick(.help) }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.tr).maketFont(20, .black, relativeTo: .title3).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            MaketActionGroup { content() }
        }
    }
}
