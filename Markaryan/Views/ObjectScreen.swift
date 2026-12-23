import SwiftUI
import UIKit

// MARK: - Экран объекта в стиле «Макет»
// Как в студии и Planner 5D: квартира на весь экран, переключатель 2D / 3D, столбик стеклянных кнопок справа,
// снизу шторка с разделами «Этапы» и «Комнаты» (и «Деньги», «Команда», «Файлы»). Касание комнаты выделяет её —
// шторка показывает комнату и «Открыть комнату». Ника — капсула «Спросить Нику» внизу справа.

/// Куда ведут экраны «Макет» (объект, этапы, комната).
enum MaketRoute: Hashable, Identifiable {
    case tasks, shopping, team, project, media, export, manualRoom, planFromImage, camera, measure, plans
    case stage(MaketStage)
    case room(UUID)
    case roomDetail(UUID)

    var id: String {
        switch self {
        case .stage(let stage): return "stage-\(stage.rawValue)"
        case .room(let id): return "room-\(id.uuidString)"
        case .roomDetail(let id): return "detail-\(id.uuidString)"
        default: return String(describing: self)
        }
    }
}

/// Экран по маршруту «Макет».
struct MaketRouteScreen: View {
    let route: MaketRoute
    @EnvironmentObject private var store: AppStore

    var body: some View { PlaceView(route.place) }
}

extension MaketRoute {
    /// Прежний маршрут — в место.
    var place: AppPlace {
        switch self {
        case .tasks: return .tasks
        case .shopping: return .shopping
        case .team: return .team
        case .project: return .objects
        case .media: return .files
        case .export: return .send
        case .manualRoom: return .roomBySize
        case .planFromImage: return .planPhoto
        case .measure, .plans: return .allRooms
        case .camera: return .scanRoom
        case .stage(let stage): return .stage(stage.number)
        case .room(let id): return .room(id)
        case .roomDetail(let id): return .room(id, .design)
        }
    }
}

/// Действия этапа: одна главная кнопка и одна запасная — общие для «Сейчас», экранов этапов и шторки.
struct MaketStageAction {
    /// Русский ключ.
    let title: String
    let icon: String
    let run: () -> Void
}

@MainActor enum MaketStageActions {
    /// Главная и запасная кнопки этапа. `open` — функция витрины по id, `push` — экран «Макет», `studio` — 3D‑студия.
    static func pair(_ stage: MaketStage, store: AppStore, open: @escaping (String) -> Void,
                     push: @escaping (MaketRoute) -> Void, studio: @escaping () -> Void) -> (MaketStageAction, MaketStageAction) {
        switch stage {
        case .obmer:
            return (MaketStageAction(title: "Снять комнату", icon: "viewfinder") {
                        AppNavigator.shared.open(.scanRoom)
                    },
                    MaketStageAction(title: "Ввести размеры", icon: "ruler") { push(.manualRoom) })
        case .dizain:
            return (MaketStageAction(title: "Примерить стиль", icon: "sparkles") { open("roomDesign") },
                    MaketStageAction(title: "3D‑студия", icon: "cube") { studio() })
        case .smeta:
            return (MaketStageAction(title: "Экспорт и отправка", icon: "square.and.arrow.up") { push(.export) },
                    MaketStageAction(title: "Все позиции", icon: "list.bullet.rectangle") { MoneyHubSection.estimate.open(in: store) })
        case .zakupka:
            return (MaketStageAction(title: "Список покупок", icon: "cart") { push(.shopping) },
                    MaketStageAction(title: "Чек в траты", icon: "doc.text.viewfinder") { open("receipt") })
        case .remont:
            return (MaketStageAction(title: "Задачи", icon: "checklist") { push(.tasks) },
                    MaketStageAction(title: "Фото работ", icon: "camera") { push(.media) })
        case .priemka:
            return (MaketStageAction(title: "Чек‑лист", icon: "checkmark.shield") { open("acceptance") },
                    MaketStageAction(title: "Сверка по LiDAR", icon: "viewfinder") { open("lidarAcceptance") })
        }
    }
}

// MARK: - Карточка комнаты и миниатюра

/// Миниатюра комнаты: «как станет» (рендер), иначе 3D‑снимок модели, иначе иконка на гипсе.
struct MaketRoomThumb: View {
    let planID: UUID
    var size: CGFloat = 72
    var height: CGFloat? = nil
    @EnvironmentObject private var store: AppStore
    @State private var image: UIImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(size, height ?? size) * 0.24, style: .continuous)
        ZStack {
            Theme.gypsum
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "square.split.bottomrightquarter")
                    .font(.system(size: min(size, height ?? size) * 0.42, weight: .medium)).foregroundStyle(Theme.muted)
            }
        }
        .frame(width: size, height: height ?? size)
        .clipShape(shape)
        .accessibilityHidden(true)
        .task(id: planID) {
            if let look = RoomLookStore.load(planID) { image = look; return }
            if let plan = store.floorPlans.first(where: { $0.id == planID }) {
                if let cached = ObjectModelSnapshot.cached(plan) { image = cached; return }
                let made = await Task.detached(priority: .utility) { ObjectModelSnapshot.make(plan) }.value
                if let made { image = made }
            }
        }
    }
}

// MARK: - «Как станет»
