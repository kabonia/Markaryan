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

