import SwiftUI
import UIKit

// MARK: - Прежние маршруты и миниатюра комнаты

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
