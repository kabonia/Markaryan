import SwiftUI

// MARK: - «Нет интернета» и «Место на iPhone»
// Два служебных экрана: что работает прямо сейчас, что подождёт — и чем занято место, что можно убрать без потерь.

struct OfflineView: View {
    @ObservedObject private var network = AppNetwork.shared
    @State private var checking = false
    @State private var answer: Answer?
    @Environment(\.dismiss) private var dismiss

    private enum Answer { case none, serverSilent }

    /// На снимке экрана связи нет: ради этого вида его и снимают.
    private var online: Bool { network.online && !ScreenshotMode.active }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: online ? "Связь есть" : "Нет интернета")
                if online { works } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 8) { works; waits }
                        VStack(spacing: 8) { works; waits }
                    }
                    SectionHeader("Обновится само").padding(.top, 6)
                    MaketActionGroup {
                        row("tag", "Цены и кредиты", "как только появится связь")
                        row("doc.text", "Незаконченные сметы", "продолжим с того же места")
                        row("star", "Оплата", "не потеряется: отправим ещё раз", last: true)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
            .readableWidth(720)
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .maketPinned {
            if let answer {
                MaketDisabledReason(answer == .none ? "Связи пока нет. Всё, что вы делаете, сохраняется." : "Интернет есть, а сервер не отвечает. Попробуйте через минуту.")
            }
            if online, answer == nil {
                PrimaryButton(title: "Готово", icon: "checkmark") { dismiss() }
            } else {
                PrimaryButton(title: checking ? "Проверяем…" : "Проверить сеть", icon: "arrow.clockwise") { Task { await check() } }.disabled(checking)
            }
        }
        .helperScreen("Нет интернета")
    }

    private var works: some View {
        column("Работает", symbol: "checkmark", color: Theme.success, ["Рулетка и скан", "3D‑студия", "Смета", "Чеки и фото", "Чертежи", "Калькуляторы"] + (online ? Self.net : []))
    }

    private var waits: some View {
        column("Подождёт", symbol: "clock", color: Theme.muted, Self.net)
    }

    /// Без интернета не идёт.
    private static let net = ["Дизайн ИИ", "Ника", "Отправка"]

    private func column(_ title: LocalizedStringKey, symbol: String, color: Color, _ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
            ForEach(items, id: \.self) { item in
                HStack(spacing: 8) {
                    Image(systemName: symbol).font(.footnote.weight(.bold)).foregroundStyle(color).frame(width: 16).accessibilityHidden(true)
                    Text(item.tr).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .softCard()
        .accessibilityElement(children: .combine)
    }

    private func row(_ symbol: String, _ title: String, _ detail: String, last: Bool = false) -> some View {
        MaketActionRowLabel(symbol: symbol, title: title, detail: detail, chevron: false, separator: !last).accessibilityElement(children: .combine)
    }

    private func check() async {
        guard !checking else { return }
        Haptics.tap()
        checking = true
        defer { checking = false }
        guard network.online else { withAnimation(.snappy) { answer = Answer.none }; Haptics.warning(); return }
        var alive = false
        if let base = AIServerConfig.baseURL {
            var request = URLRequest(url: base.appendingPathComponent("health"))
            request.timeoutInterval = 8
            request.cachePolicy = .reloadIgnoringLocalCacheData
            alive = ((try? await URLSession.shared.data(for: request))?.1 as? HTTPURLResponse)?.statusCode == 200
        }
        if alive { Haptics.success() } else { Haptics.warning() }
        withAnimation(.snappy) { answer = alive ? nil : .serverSilent }
    }
}

// MARK: - «Место на iPhone»

struct PhoneSpaceView: View {
    @Environment(\.openPlace) private var open
    @State private var sizes: [PhoneSpace.Kind: Int64]?
    @State private var free: Int64?
    @State private var cleaning = false
    @State private var freed: Int64?

    private static var own: [URL] { [UserDataPaths.base, UserDataPaths.documents] }
    private static var temporary: [URL] { [UserDataPaths.caches, FileManager.default.temporaryDirectory] }

    /// Мельче — убирать незачем.
    private var spare: Int64 { sizes?[.temporary] ?? 0 }
    private var worth: Bool { spare > 10_000_000 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                number
                if let sizes {
                    bar(sizes)
                    rows(sizes)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                }
                Text("Временное — ролики, картинки каталога и голос Ники: понадобятся — загрузятся снова. Ваши фото, сканы и оплаченное остаются.")
                    .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .readableWidth(720)
        }
        .screenBackground()
        .pageTitle(Text("Место на iPhone"))
        .helperScreen("Место на iPhone")
        .maketPinned {
            if let freed, !cleaning {
                Text(verbatim: String(format: "Освободили %@".tr, Self.words(freed))).font(.headline).foregroundStyle(Theme.success).frame(maxWidth: .infinity)
            } else if worth || cleaning {
                PrimaryButton(title: cleaning ? "Освобождаем…" : String(format: "Освободить %@".tr, Self.words(spare)), icon: "trash") { Task { await clean() } }.disabled(cleaning)
            } else if sizes != nil {
                MaketDisabledReason("Убирать пока нечего")
            }
        }
        .task { await measure() }
    }

    private var number: some View {
        let parts = Self.words(free ?? 0).split(separator: "\u{a0}", maxSplits: 1).flatMap { $0.split(separator: " ", maxSplits: 1) }.map(String.init)
        return VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: free == nil ? "…" : parts.first ?? "0").maketFont(72, .light, relativeTo: .largeTitle, digits: true).tracking(-3)
                if parts.count > 1 { Text(verbatim: parts[1]).maketFont(28, .regular, relativeTo: .title) }
            }
            .foregroundStyle((free ?? .max) < PhoneSpace.low ? Theme.danger : Theme.ink)
            Text((free ?? .max) < PhoneSpace.low ? "свободно — для съёмки мало" : "свободно на iPhone").font(.subheadline).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func color(_ kind: PhoneSpace.Kind) -> Color {
        switch kind {
        case .media: return Theme.fill
        case .scans: return Theme.fill.opacity(0.45)
        case .records: return Theme.muted.opacity(0.5)
        case .temporary: return MoneyShareTint.color(2, dark: true)
        }
    }

    private func bar(_ sizes: [PhoneSpace.Kind: Int64]) -> some View {
        let shown = PhoneSpace.Kind.allCases.filter { (sizes[$0] ?? 0) > 0 }, all = max(1, shown.reduce(Int64(0)) { $0 + (sizes[$1] ?? 0) })
        return GeometryReader { box in
            let room = box.size.width - CGFloat(max(0, shown.count - 1)) * 2
            HStack(spacing: 2) {
                ForEach(shown, id: \.self) { kind in
                    color(kind).frame(width: max(4, room * CGFloat(Double(sizes[kind] ?? 0) / Double(all))))
                }
            }
            .frame(width: box.size.width, alignment: .leading)
        }
        .frame(height: 20)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    private func rows(_ sizes: [PhoneSpace.Kind: Int64]) -> some View {
        MaketActionGroup {
            row(.media, "photo", "Фото и видео", sizes) { open(.files) }
            row(.scans, "cube.transparent", "Сканы и 3D", sizes) { open(.allRooms) }
            row(.records, "doc.text", "Записи и документы", sizes) { open(.documents) }
            row(.temporary, "trash", "Временное", sizes, last: true, action: nil)
        }
    }

    @ViewBuilder private func row(_ kind: PhoneSpace.Kind, _ symbol: String, _ title: String, _ sizes: [PhoneSpace.Kind: Int64], last: Bool = false, action: (() -> Void)?) -> some View {
        let size = Self.words(sizes[kind] ?? 0)
        if let action {
            MaketActionRow(symbol: symbol, title: title, detail: size, separator: !last, action: action)
        } else {
            MaketActionRowLabel(symbol: symbol, title: title, detail: size + ", " + "можно убрать".tr, chevron: false, separator: !last).accessibilityElement(children: .combine)
        }
    }

    private static func words(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    private func measure() async {
        let own = Self.own, temporary = Self.temporary
        let (found, left) = await Task.detached(priority: .userInitiated) { (PhoneSpace.measure(own: own, temporary: temporary), HouseScanStore.freeBytes()) }.value
        withAnimation(.snappy) { sizes = found; free = left }
    }

    private func clean() async {
        guard !cleaning else { return }
        Haptics.tap()
        cleaning = true
        let temporary = Self.temporary
        let gone = await Task.detached(priority: .userInitiated) { PhoneSpace.clean(temporary) }.value
        await measure()
        cleaning = false
        freed = gone
        Haptics.success()
    }
}
