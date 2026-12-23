import SwiftUI

// MARK: - «Уровень» → «Записать в приёмку»: что меряли, в какой комнате и замечание ли это мастеру
// Телефон ошибается на 3–9 мм на метр, а нормы стен и пола — 1–2 мм. Поэтому сам он «в норме» не пишет: показание ложится
// в приёмку как есть, а замечание заводит человек — приложение только подсказывает, когда оно точно нужно.

/// Страница места `.bubbleLevel`: уровень и лист записи.
struct LevelPage: View {
    @Environment(\.openPlace) private var open
    @State private var reading: LevelReading?

    var body: some View {
        LevelView(onFlatness: { open(.level) }, onRecord: { reading = $0 })
            .sheet(item: $reading) { LevelRecordSheet(reading: $0) }
    }
}

/// Что приложили к уровню.
enum LevelSubject: String, CaseIterable, Identifiable {
    case wall, post, shelf, sill, pipe, floor, table, tray

    var id: String { rawValue }

    /// Русский ключ.
    var title: String {
        switch self {
        case .wall: return "Стена"
        case .post: return "Косяк"
        case .shelf: return "Полка"
        case .sill: return "Подоконник"
        case .pipe: return "Труба"
        case .floor: return "Пол"
        case .table: return "Столешница"
        case .tray: return "Поддон"
        }
    }

    /// Норма, если она есть: стена — вертикаль, пол — горизонталь.
    var norm: AcceptanceMeasureKind? {
        switch self {
        case .wall: return .verticalWall
        case .floor: return .slopeFloor
        default: return nil
        }
    }

    static func list(for mode: LevelMode) -> [LevelSubject] {
        switch mode {
        case .plumb: return [.wall, .post]
        case .horizon: return [.shelf, .sill, .pipe, .floor]
        case .flat: return [.floor, .table, .tray, .sill]
        }
    }
}

struct LevelRecordSheet: View {
    let reading: LevelReading
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @State private var subject: LevelSubject
    @State private var place: AcceptancePlace?
    /// nil — человек ещё не решал: как подсказывает показание.
    @State private var remark: Bool?
    @State private var saved: AcceptancePlace?

    init(reading: LevelReading) {
        self.reading = reading
        _subject = State(initialValue: LevelSubject.list(for: reading.mode).first ?? .wall)
    }

    private var tolerance: Double? { reading.targetPercent > 0 ? nil : subject.norm?.toleranceMm }
    private var verdict: LevelReading.Verdict { reading.verdict(tolerance: tolerance ?? LevelMath.millimeters(LevelGate.leave)) }
    private var isRemark: Bool { remark ?? (verdict == .bad) }
    private var chosen: AcceptancePlace? { place ?? (store.acceptancePlaces.count == 1 ? store.acceptancePlaces.first : nil) }

    var body: some View {
        Group {
            if let saved { done(saved) } else { form }
        }
        .screenBackground()
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Записать в приёмку").font(.title2.weight(.black)).tracking(-0.6).foregroundStyle(Theme.ink)
                            .accessibilityAddTraits(.isHeader)
                        Text(summary).font(.headline.weight(.bold)).foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 8)
                    CircleGlassButton("xmark", label: "Закрыть") { dismiss() }
                }
                SectionHeader("Что меряли")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(LevelSubject.list(for: reading.mode)) { item in
                            GlassChip(item.title, selected: subject == item) { subject = item }
                        }
                    }
                }
                SectionHeader("В какой комнате")
                VStack(spacing: 0) {
                    ForEach(store.acceptancePlaces) { item in room(item) }
                }
                .padding(.horizontal, 14).softCard()
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: Binding(get: { isRemark }, set: { remark = $0 })) {
                        Text("Это замечание мастеру").font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
                    }
                    .frame(minHeight: 44)
                    Text(advice).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                .padding(14).softCard()
            }
            .padding(20)
            .readableWidth(620)
        }
        .maketPinned {
            PrimaryButton(title: isRemark ? "Записать замечание" : "Записать", icon: "checkmark", action: save)
                .maketDisabled(chosen == nil ? "Выберите комнату" : nil, dims: false)
        }
    }

    private func room(_ item: AcceptancePlace) -> some View {
        let on = chosen == item
        return Button { Haptics.selection(); place = item } label: {
            HStack(spacing: 12) {
                Text(item.name).font(.headline.weight(.bold)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                MaketCheckMark(on: on)
            }
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func done(_ place: AcceptancePlace) -> some View {
        MaketEmptyState(symbol: "checkmark", title: String(format: "Записано: %@".tr, place.name), text: title + ". " + summary,
                        button: "Готово", icon: "checkmark", page: true) { dismiss() }
            .overlay(alignment: .bottom) {
                MaketLink("Открыть приёмку") {
                    dismiss()
                    open(place.roomID.map { .acceptRoom($0) } ?? .acceptance)
                }
                .padding(.bottom, 24)
            }
    }

    // MARK: Слова

    /// «0,4° — 7 мм на метр» или «уклон 1,9 % вместо 3 %».
    private var summary: String {
        if reading.targetPercent > 0 {
            return String(format: "Уклон %@ вместо %@".tr, LevelWords.percent(LevelMath.percent(reading.slope)), LevelWords.percent(reading.targetPercent, digits: 0...1))
        }
        return LevelWords.degrees(reading.degrees) + " — " + LevelWords.onMeter(reading.millimeters)
    }

    /// Название записи и замечания: «Стена: не по отвесу», «Полка: не по горизонту».
    private var title: String {
        if reading.isLevel { return String(format: "%@: ровно".tr, subject.title.tr) }
        if reading.targetPercent > 0 { return String(format: "%@: неверный уклон".tr, subject.title.tr) }
        return String(format: (reading.mode == .plumb ? "%@: не по отвесу" : "%@: не по горизонту").tr, subject.title.tr)
    }

    private var error: String { LevelWords.onMeter(LevelMath.millimeters(reading.error)) }

    private var advice: String {
        if verdict == .bad { return String(format: "Отклонение больше, чем может ошибиться телефон (%@).".tr, error) }
        if let tolerance {
            return String(format: "Норма — %@, а телефон ошибается до %@. Перепроверьте рейкой или «Ровностью стен».".tr, LevelWords.onMeter(tolerance), error)
        }
        return String(format: "Телефон ошибается до %@. Запишем показание без замечания.".tr, error)
    }

    private var detail: String { summary + ". " + String(format: "Померено уровнем в телефоне: он ошибается до %@.".tr, error) }

    private func save() {
        guard let chosen else { return }
        if isRemark {
            var draft = store.remarkDraft(in: chosen)
            draft.title = title
            draft.detail = detail
            store.addRemark(draft)
        } else {
            // Не замечание — просто показание: «Стена: 0,4° — 7 мм на метр», а не «не по отвесу» с зелёной галочкой.
            let name = reading.isLevel ? title : subject.title.tr + ": " + summary
            store.addChecks([.reading(room: chosen.name, title: name, detail: detail)], photo: nil, in: chosen)
        }
        Haptics.success()
        withAnimation(.easeOut(duration: 0.2)) { saved = chosen }
    }
}
