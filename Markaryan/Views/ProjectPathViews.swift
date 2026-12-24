import SwiftUI

// MARK: - Мостик витрины: прежние экраны открывают функцию по id, пока их не заменили
// Новые экраны зовут `open(место)`; ролики — страница `.clips(id)`.

// MARK: - Пояснение перед примером

/// Что объяснить перед тем, как открыть функцию без своей комнаты.
enum LauncherNote: String, Identifiable {
    case demoWalk, demoStudio
    var id: String { rawValue }

    /// Ролик `shelf-<clip>`.
    var clip: String { self == .demoWalk ? "tour" : "studio" }
}

/// Метка «Пример» на карточках и экранах, которые открывают образец, а не своё.
struct DemoBadge: View {
    var body: some View {
        Text("Пример").maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Theme.accentGradient, in: MaketPlate())
            .fixedSize()
            .accessibilityLabel(Text("Пример"))
    }
}

/// Лист‑пояснение: что сейчас откроется и что лучше сделать сначала. Жёлтая — снять свою комнату самым коротким путём.
struct LauncherNoteSheet: View {
    let kind: LauncherNote
    /// Открыть место: лист закрывает навигатор.
    var onOpen: (AppPlace) -> Void
    /// «Смотреть пример».
    var onContinue: () -> Void

    var body: some View {
        let way = FirstRun.advised(.this)
        MaketFitSheet {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Это пример: «Дом в соснах»")
                HStack(alignment: .top, spacing: 14) {
                    MaketShelfClipIcon(name: kind.clip, size: 84, playing: true)
                    Text("Добавьте свою комнату — и всё это будет по ней. Пример можно смотреть бесплатно.").font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }
                PrimaryButton(title: way.button, icon: way == .scanRoom ? "camera.metering.matrix" : "ruler") { onOpen(AppPlace(way)) }
                MaketButton(title: "Смотреть пример", icon: "play.fill", primary: false, fill: true, action: onContinue)
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
    }
}
