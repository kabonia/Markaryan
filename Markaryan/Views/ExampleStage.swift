import SwiftUI

// MARK: - Функция на примере
// Полоса «Пример» сверху, под ней — настоящий экран функции на данных «Дома в соснах». Куда ведут переходы и как пример отделён от своего —
// Core/ExampleHouse.swift, готовые экраны функций с камерой и ИИ — ExampleScreens.swift.

private struct InExampleKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Экран стоит в примере: данные вымышленные, ИИ и камера не запускаются.
    var inExample: Bool {
        get { self[InExampleKey.self] }
        set { self[InExampleKey.self] = newValue }
    }
}

struct ExampleStage: View {
    let run: ExampleHouse.Run
    private var example: ExampleHouse { .shared }

    var body: some View {
        VStack(spacing: 0) {
            strip
            NavigationStack { PlaceScreen(page: run.root) }
                .environmentObject(run.store)
                .environment(\.inExample, true)
        }
        .background(Theme.background.ignoresSafeArea())
        .tint(Theme.accent)
    }

    private var strip: some View {
        HStack(spacing: 12) {
            Button { Haptics.tap(); example.leave() } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44).background(Theme.panel, in: Circle()).contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.94))
            .accessibilityLabel(Text("Выйти из примера"))
            VStack(alignment: .leading, spacing: 0) {
                Text("Пример").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(DemoVilla.name.tr).font(.footnote).foregroundStyle(Theme.muted)
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            Button { Haptics.tap(); example.own(run.card.place) } label: {
                Text("Сделать у себя").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onAccent).lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.horizontal, 16).frame(minHeight: 40).background(Theme.fill, in: Capsule())
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }
}

/// Нажали то, чего в примере нет: камеру, расчёт ИИ, отправку. Что это и сколько стоит у себя.
struct ExampleAsk: View {
    let place: AppPlace
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var billing = BillingCenter.shared

    private var function: AppFunction? { AppCatalog.function(place) }
    private var price: String {
        guard let work = function?.work else { return "Бесплатно".tr }
        return billing.price(work).text
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: function?.title ?? "Это пример")
                Text(verbatim: "Здесь всё уже готово, поэтому новое не запускается. На своём объекте сработает по-настоящему.".tr.held)
                    .font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                if function != nil { MaketTag(price, kind: .action, large: true) }
                PrimaryButton(title: "Сделать у себя", icon: "arrow.right") { ExampleHouse.shared.own(place) }
                MaketButton(title: "Остаться в примере", primary: false, fill: true) { dismiss() }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .screenBackground()
    }
}
