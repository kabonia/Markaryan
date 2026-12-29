import SwiftUI

// MARK: - Мостик витрины: прежние экраны открывают функцию по id, пока их не заменили
// Новые экраны зовут `open(место)`; ролики — страница `.clips(id)`.

// MARK: - Пояснение перед примером

/// Что объяснить перед тем, как открыть функцию без своей комнаты.
enum LauncherNote: String, Identifiable {
    case demoWalk, demoStudio
    /// Живой дом: сам, двор, постройка словами, рентген.
    case demoHouse, demoYard, demoBuild, demoXray
    var id: String { rawValue }

    /// Ролик `shelf-<clip>`.
    var clip: String {
        switch self {
        case .demoWalk: return "tour"
        case .demoStudio: return "studio"
        case .demoHouse, .demoYard: return "facadesite"
        case .demoBuild: return "blank"
        case .demoXray: return "rebar"
        }
    }

    /// Живой дом: что открыть на примере или у себя, когда дом появится. nil — прогулка и студия.
    var live: AppPlace? {
        switch self {
        case .demoWalk, .demoStudio: return nil
        case .demoHouse: return .liveHouse
        case .demoYard: return .yardScan
        case .demoBuild: return .buildWords
        case .demoXray: return .xray
        }
    }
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
    @EnvironmentObject private var store: AppStore
    let kind: LauncherNote
    /// Открыть место: лист закрывает навигатор.
    var onOpen: (AppPlace) -> Void
    /// «Смотреть пример».
    var onContinue: () -> Void

    /// Комнаты есть, но объект — квартира или помещение: двора у него нет.
    private var isFlat: Bool { kind.live != nil && !store.floorPlans.isEmpty && !store.objectKind.hasExterior }

    /// Русские ключи.
    private var words: (title: String, text: String) {
        if isFlat { return ("Двор есть у дома", "Этот объект не отмечен как дом. Если это дом, нажмите — и всё откроется.") }
        if kind.live != nil, kind != .demoXray { return ("Сначала снимите комнату", "Двор и постройки встают вокруг вашего дома: хватит одной комнаты.") }
        return ("Это пример: «Дом в соснах»", "Добавьте свою комнату — и всё это будет по ней. Пример можно смотреть бесплатно.")
    }

    var body: some View {
        let way = FirstRun.advised(.this)
        MaketFitSheet {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: words.title)
                HStack(alignment: .top, spacing: 14) {
                    MaketShelfClipIcon(name: kind.clip, size: 84, playing: true)
                    Text(words.text.tr).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }
                if isFlat, let place = kind.live {
                    PrimaryButton(title: "Это дом", icon: "house") { store.setObjectKind(.house); onOpen(place) }
                } else {
                    PrimaryButton(title: way.button, icon: way == .scanRoom ? "camera.metering.matrix" : "ruler") { onOpen(AppPlace(way)) }
                }
                MaketButton(title: "Смотреть пример", icon: "play.fill", primary: false, fill: true, action: onContinue)
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
    }
}
