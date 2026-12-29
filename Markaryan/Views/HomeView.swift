import SwiftUI
import PhotosUI
import MapKit

extension View {
    /// Fades and lifts the dashboard blocks in one after another on the first appearance.
    func reveal(_ shown: Bool, delay: Double) -> some View {
        opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 14)
            .animation(.spring(response: 0.55, dampingFraction: 0.86).delay(delay), value: shown)
    }
}

struct PriceAlertBanner: View {
    let text: String
    let onClose: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill").font(.title3).foregroundStyle(Theme.orange)
            VStack(alignment: .leading, spacing: 5) { Text("Цены обновились").font(.headline); Text(text.tr).font(.footnote).foregroundStyle(Theme.muted) }
            Spacer()
            Button(action: onClose) { Image(systemName: "xmark").foregroundStyle(Theme.muted).padding(4).tapArea(10) }.accessibilityLabel("Скрыть")
        }
        .padding(16).background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}



// MARK: - Витрина‑карусель на главной: функции листаются сами (раз в 7 с; свайп перезапускает отсчёт) и пальцем.
// Играет только видимый слайд — остальные стоят (батарея и плавность). С «Уменьшением движения» и VoiceOver сама не листает.

/// Что открыть по «Живому рендеру 360°» с главной: последняя квартира с дизайном, иначе комната с дизайном, иначе пример.
struct HomeLiveWalk: Identifiable {
    let id = UUID()
    var apartment: Apartment
    var plan: FloorPlan?
    /// Открываем не своё, а образец: своих комнат с дизайном ещё нет.
    var isDemo = false
    /// «Гуляем вместе»: номер чужой прогулки — дом придёт с сервера.
    var together: String? = nil

    /// Своих комнат с дизайном нет — «Живой рендер 360°» и «3D‑студия» покажут пример (без сборки самого примера).
    @MainActor static func usesDemo(_ store: AppStore) -> Bool {
        if store.apartments.contains(where: { $0.rooms.contains { !$0.proposals.isEmpty } }) { return false }
        if store.floorPlans.contains(where: { $0.apartmentID == nil && !$0.proposals.isEmpty }) { return false }
        return true
    }

    @MainActor static func latest(_ store: AppStore) -> HomeLiveWalk {
        if let apartment = store.apartments.first(where: { $0.rooms.contains { !$0.proposals.isEmpty } }) {
            return HomeLiveWalk(apartment: apartment, plan: nil)
        }
        if let plan = store.floorPlans.first(where: { $0.apartmentID == nil && !$0.proposals.isEmpty }) {
            return HomeLiveWalk(apartment: DemoContent.apartment(), plan: plan)
        }
        // Пример — весь «Дом в соснах»: прогулка идёт по обоим этажам, через проём лестницы.
        return HomeLiveWalk(apartment: DemoContent.villa(), plan: nil, isDemo: true)
    }
}
