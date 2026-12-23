import SwiftUI

// MARK: - Что видит другой участник: списки, чужая смета, чужое фото
//
// Слова и правила — Core/SharedObject.swift. Здесь — как это выглядит на «Пригласить по коду», «Кто видит объект»,
// «Смете» и там, где вместо снимка раньше стоял серый значок.

/// Два честных списка: что человек увидит и сможет менять и что останется только на этом iPhone.
struct SharedObjectLists: View {
    /// Сам показываю объект (хозяин) — или вошёл в чужой.
    var mine = true

    var body: some View {
        list(mine ? "Увидит и сможет менять" : "Видно всем участникам", SharedObject.sees(ObjectSync.fields), symbol: "checkmark", tint: Theme.ink)
        list(mine ? "Останется только у вас" : "У каждого остаётся своё", SharedObject.stays(ObjectSync.fields), symbol: "iphone", tint: Theme.muted)
    }

    private func list(_ title: String, _ lines: [String], symbol: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.tr).font(.headline.weight(.heavy)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: symbol).font(.subheadline.weight(.bold)).foregroundStyle(tint).frame(width: 20).accessibilityHidden(true)
                    Text(line.tr).font(.subheadline).foregroundStyle(tint == Theme.ink ? Theme.inkSecondary : Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }
}

/// Окно «Что видно по коду» — из «Кто видит объект».
struct SharedObjectSheet: View {
    @Environment(\.dismiss) private var dismiss
    var mine = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Text("Что видно по коду").maketFont(27, .black, relativeTo: .title).tracking(-0.8).foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    CircleGlassButton("xmark", label: "Закрыть") { dismiss() }
                }
                SharedObjectLists(mine: mine)
            }
            .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 24)
            .readableWidth()
        }
        .screenBackground()
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

/// «Смета у хозяина объекта: 1,2 млн ₽, 14 декабря» — у того, у кого файла сметы нет. Своя смета есть или чужой не было —
/// пусто.
struct HostEstimateCard: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var access = ObjectAccessCenter.shared
    @ObservedObject private var links = ObjectLinks.shared
    let object: UUID

    var body: some View {
        if let note = access.hostEstimate(object) {
            let sum = CalculationEngine.money(note.total)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.heading).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    Text(sum).maketFont(24, .black, relativeTo: .title2).tracking(-0.7).foregroundStyle(Theme.ink)
                    Text([ObjectPeople.day(note.at), note.title].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(Theme.muted)
                    Text("Сам файл сметы по коду не передаётся.").font(.subheadline).foregroundStyle(Theme.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                ShareLink(item: SharedObject.estimateRequest(note, sum: sum, object: store.objectName(object) ?? "Мой объект".tr)) {
                    MaketButtonFace(title: "Попросить файл", icon: "paperplane", kind: .second, wide: false)
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .softCard()
        }
    }
}

/// Вместо снимка, которого на этом iPhone нет: чей он и как его получить. Рисуется в чужой рамке: в маленькой — значок, в
/// средней — ещё и слова, в большой — и «Попросить прислать», если известно, о чём снимок.
struct MissingPhotoView: View {
    @EnvironmentObject private var store: AppStore
    /// Кто снял, если известно.
    var author = ""
    /// О чём снимок: «замечание №3 «Скол плитки»». Пусто — без кнопки.
    var about = ""
    /// Снимок мог ещё записываться на диск: слова — через пару секунд.
    @State private var sure = false

    private var object: UUID { store.activeProjectID ?? AppStore.looseWorkID }
    private var words: String { SharedObject.missingPhoto(shared: ObjectAccessCenter.shared.wasShared(object), author: author) }

    var body: some View {
        GeometryReader { frame in
            let wide = sure && frame.size.width >= 130 && frame.size.height >= 84
            VStack(spacing: 6) {
                Image(systemName: sure ? "iphone" : "photo").font(.title2).foregroundStyle(Theme.muted)
                if wide {
                    Text(words).font(.subheadline).foregroundStyle(Theme.inkSecondary).multilineTextAlignment(.center)
                        .minimumScaleFactor(0.85)
                    if !about.isEmpty, frame.size.height >= 160 {
                        ShareLink(item: SharedObject.photoRequest(about: about, object: store.projectDisplayName)) {
                            MaketButtonFace(title: "Попросить прислать", kind: .second, wide: false)
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.97))
                    }
                }
            }
            .padding(wide ? 10 : 0)
            .frame(width: frame.size.width, height: frame.size.height)
        }
        .background(Theme.panelRaised)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(words))
        .task {
            try? await Task.sleep(for: .seconds(2))
            sure = true
        }
    }
}
