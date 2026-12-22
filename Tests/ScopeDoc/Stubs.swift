import Foundation

// Тип из экрана рыночной сметы: в моделях сметы он только хранится.
struct MarketEstimateSource: Codable, Hashable {
    var title: String
    var url: String
    var price: Double?
}
