import SwiftUI

// MARK: - «Ещё»: всё, что нужно реже, — одним списком
// На «Объектах», «Деньгах» и «Мастерах» видно одно главное дело, остальное лежит здесь: имя и что даёт. Имена и пояснения — из
// каталога (Core/AppCatalog.swift), поэтому «Все функции», поиск и «Ещё» называют одно и то же одинаково.

/// Строка листа «Ещё».
struct MoreItem: Identifiable {
    let id: String
    /// Русские ключи.
    let title: String
    let note: String
    var clip: String?
    /// Что там сейчас: «7 680 ₽» — уже готовая строка.
    var value: String?
    /// Функция каталога: у платной под пояснением стоит цена.
    var function: AppFunction?
    let action: () -> Void

    /// Функции каталога по порядку. Нажали — лист закроется сам, место откроется.
    /// `whole` — как зовётся весь объект целиком: «Вся квартира», «Весь дом».
    @MainActor static func list(_ spots: [AppSpot], whole: String = "Вся квартира", open: OpenPlace) -> [MoreItem] {
        spots.compactMap { spot in
            AppCatalog.function(spot).map { item in
                MoreItem(id: spot.name, title: item.shownTitle(whole: whole), note: item.note, clip: item.clip, function: item) { open(spot) }
            }
        }
    }
}

/// Последняя строка вкладки: «Ещё» и примеры того, что за ней.
struct MoreRow: View {
    /// Русский ключ: «документы, фото, чертежи».
    let note: String
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: { PlainRowFace(title: "Ещё".tr, note: note.tr) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

/// Плашка в одну строку: имя, пояснение и стрелка. Слова уже переведены.
struct PlainRowFace: View {
    let title: String
    let note: String
    /// Просрочено — пояснение красным.
    var isLate = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                if !note.isEmpty { Text(verbatim: note).font(.subheadline).foregroundStyle(isLate ? Theme.danger : Theme.muted) }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .frame(minHeight: 68)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .fingerSpot(title)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct MoreSheet: View {
    /// Русский ключ.
    let title: String
    let items: [MoreItem]
    /// Совсем редкое — ниже, раскрывается касанием. Подсказка «куда нажать» ведёт через этот лист — раскрыто сразу.
    var rare: [MoreItem] = []
    @ObservedObject private var finger = FingerCenter.shared
    @State private var unfolded = false

    var body: some View {
        MaketFitSheet(guess: 640) {
            VStack(alignment: .leading, spacing: 16) {
                WindowHeader(title: title)
                group(items)
                if !rare.isEmpty {
                    if unfolded || finger.route != nil {
                        Text("Нужно реже").font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted).padding(.leading, 4).padding(.top, 4)
                            .accessibilityAddTraits(.isHeader)
                        group(rare)
                    } else {
                        Button { Haptics.tap(); withAnimation(.snappy) { unfolded = true } } label: {
                            SecondaryActionLabel(title: "Нужно реже".tr + ": \(rare.count)", icon: "chevron.down")
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                    }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 28)
        }
        .presentationDragIndicator(.visible)
    }

    private func group(_ list: [MoreItem]) -> some View {
        VStack(spacing: 0) {
            ForEach(list) { item in
                Button { Haptics.tap(); item.action() } label: { row(item, last: item.id == list.last?.id) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 2)
        .softCard()
    }

    private func row(_ item: MoreItem, last: Bool) -> some View {
        HStack(spacing: 14) {
            if let clip = item.clip { MaketShelfClipIcon(name: clip, size: 48, radius: 14) }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(item.note.tr).font(.subheadline).foregroundStyle(Theme.muted)
                if let function = item.function, !function.isFree { FunctionPriceTag(item: function).padding(.top, 2) }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let value = item.value {
                Text(verbatim: value).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
            }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
        }
        .padding(.vertical, 10)
        .frame(minHeight: 68)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
        .fingerSpot(item.title)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Вкладка пуста

/// Вопрос крупно, одна жёлтая кнопка и, если есть, вторая тише. Стоит посередине пустой вкладки.
struct TabStart: View {
    /// Русские ключи.
    let title: String
    let note: String
    let button: String
    let action: () -> Void
    var second: String?
    var also: () -> Void = {}

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                Text(verbatim: title.tr.held).maketFont(31, .semibold, relativeTo: .largeTitle).tracking(-1.05).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: note.tr.held).font(.body).foregroundStyle(Theme.muted)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 4)
            Button { Haptics.tap(); action() } label: { MaketButtonFace(title: button, kind: .primary) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            if let second {
                Button { Haptics.tap(); also() } label: { MaketButtonFace(title: second, kind: .second) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
    }
}
