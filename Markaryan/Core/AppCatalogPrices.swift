import Foundation

// MARK: - Какая платная работа стоит за функцией каталога
// Цену пишет `BillingCenter.price(_:)` — одну и ту же на плитке, в списке и на кнопке запуска. Здесь только связь
// «функция → работа»; проверка — Tests/Search: у каждой платной функции работа названа.

extension AppFunction {
    /// Платная работа ИИ этой функции; nil — бесплатно или цена зависит от задачи (`isPricedAtLaunch`).
    var work: AIWork? {
        switch price {
        case "planPhoto": return .planPhoto
        case "photoRoom": return .roomSize
        case "house": return .houseOutside
        case "roomDesign": return .roomDesign
        case "design": return .photoDesign
        case "facade": return .facade
        case "materials": return .ownMaterial
        case "walk": return .walkVideo
        case "docs": return .smeta
        case "market": return .materialPrices
        case "receipt": return .receipt
        case "quoteCheck": return .quoteCheck
        case "count": return .photoCount
        case "helper": return .question
        case "yard": return .yardBuild
        default: return nil
        }
    }

    /// Точной цены до запуска нет: её покажет сам экран.
    var isPricedAtLaunch: Bool { price == "atLaunch" || work?.cost == .atLaunch }
}

extension AppPlace {
    /// Способ снять первую комнату — его место.
    init(_ way: FirstRun.Way) { self = way == .scanRoom ? .scanRoom : .roomBySize }
}
