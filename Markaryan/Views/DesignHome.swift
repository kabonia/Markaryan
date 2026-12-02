import SwiftUI
import QuickLook
import Photos

struct FloorPlansView: View {
    @EnvironmentObject private var store: AppStore
    @State private var planToDelete: FloorPlan?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if store.floorPlans.isEmpty { DesignStudioHero() } else { myRooms }
                newRoom
                more
                if store.floorPlans.isEmpty {
                    DesignStepsStrip()
                    Button { openExample() } label: {
                        SecondaryActionLabel(title: "Открыть готовый пример: квартира с дизайном", icon: "sparkles.rectangle.stack")
                    }
                    .buttonStyle(PremiumPressStyle())
                }
            }
            .padding(20)
            .readableWidth()
        }
        .background(Theme.background)
        .confirmationDialog("Удалить комнату со всеми дизайнами и чертежами?", isPresented: Binding(get: { planToDelete != nil }, set: { if !$0 { planToDelete = nil } }), titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { if let plan = planToDelete { withAnimation { store.deletePlan(plan) } }; planToDelete = nil }
            Button("Отмена", role: .cancel) { planToDelete = nil }
        }
        .navigationTitle("Дизайн").helperScreen("Дизайн").featureIntro(.design)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $store.planToOpen) { id in FloorPlanDetailView(planID: id) }
        .navigationDestination(item: $store.apartmentToOpen) { id in ApartmentView(apartmentID: id) }
    }

    /// Готовый проект для старта: квартира у моря с дизайном — копия, её можно менять как свою.
    /// Мои комнаты и квартиры — сверху: с ними работают чаще всего.
    private var myRooms: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(eyebrow: "Мои помещения", title: "Планы и дизайны")
            LazyVStack(spacing: 12) {
                ForEach(store.apartments) { apartment in
                    NavigationLink { ApartmentView(apartmentID: apartment.id) } label: { ApartmentRow(apartment: apartment) }
                        .buttonStyle(PremiumCardPressStyle())
                }
                ForEach(store.floorPlans.filter { $0.apartmentID == nil }) { plan in
                    NavigationLink { FloorPlanDetailView(planID: plan.id) } label: { FloorPlanRow(plan: plan) }
                        .buttonStyle(PremiumCardPressStyle())
                        .contextMenu {
                            Button(role: .destructive) { planToDelete = plan } label: { Label("Удалить комнату", systemImage: "trash") }
                        }
                }
            }
            Text("Долгое нажатие на комнату — удалить.").font(.caption2).foregroundStyle(Theme.muted)
        }
    }

    /// Шаг 1 — откуда взять комнату: пять способов, у каждого одна строка «что это».
    private var newRoom: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(eyebrow: "Новая комната", title: "Шаг 1. Откуда взять комнату")
            VStack(spacing: 0) {
                Button { store.showRoomScan = true } label: {
                    startRow(icon: "cube.transparent", title: "Сканировать", subtitle: "iPhone Pro с лидаром: стены, окна, двери и мебель за минуту")
                }
                Divider().padding(.leading, 62)
                Button { store.showAR = true } label: {
                    startRow(icon: "point.topleft.down.to.point.bottomright.curvepath", title: "Обвести камерой", subtitle: "Любой iPhone: отметьте углы пола")
                }
                Divider().padding(.leading, 62)
                NavigationLink { ManualRoomView() } label: {
                    startRow(icon: "square.dashed", title: "Ввести размеры", subtitle: "Ширина, длина и потолок — рулеткой или из плана")
                }
                Divider().padding(.leading, 62)
                NavigationLink { PlanFromImageView() } label: {
                    startRow(icon: "doc.viewfinder", title: "По картинке плана", subtitle: "Фото или скриншот плана квартиры — ИИ прочитает комнаты")
                }
                Divider().padding(.leading, 62)
                NavigationLink { RoomTemplatesView() } label: {
                    startRow(icon: "square.grid.2x2", title: "Готовая комната", subtitle: "16 планировок с мебелью и отделкой")
                }
            }
            .buttonStyle(.plain)
            .panelCard(20)
            Text("Дальше — шаг 2: дизайн (ИИ расставит мебель и подберёт отделку), шаг 3: 3D, прогулка и смета.")
                .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func startRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(Theme.orange)
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(title.tr).font(.headline).foregroundStyle(Theme.ink)
                Text(subtitle.tr).font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    /// Ещё в дизайне: фото, дом, фасад, свои материалы, примерка, идеи.
    private var more: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(eyebrow: "Ещё", title: "Другие инструменты")
            LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
                NavigationLink { PhotoDesignView() } label: {
                    DesignTile(icon: "camera.aperture", title: "Дизайн по фото", subtitle: "Новый стиль комнаты за минуту", badge: "ИИ", accent: Theme.sky)
                }
                Button { store.showHouseScan = true } label: {
                    DesignTile(icon: "house.lodge", title: "3D‑обмер дома", subtitle: "Размеры дома, окон и крыши, площади", badge: "НОВОЕ", accent: Theme.gold)
                }
                NavigationLink { AIVisionStudioView(initialStyle: .object) } label: {
                    DesignTile(icon: "house.and.flag", title: "Фасад и участок", subtitle: "Визуализация дома снаружи, крыши, забора", badge: nil, accent: Theme.sage)
                }
                NavigationLink { UserMaterialsView() } label: {
                    DesignTile(icon: "photo.on.rectangle.angled", title: "Мои материалы", subtitle: "Своя плитка, обои, ламинат — по фото", badge: nil, accent: Theme.orange)
                }
            }
            NavigationLink { FinishTryOnView() } label: { FinishTryOnPromo() }
                .accessibilityLabel("Примерка отделки: краска, пол и потолок на фото вашей комнаты")
            NavigationLink { IdeasGalleryView() } label: { SecondaryActionLabel(title: "Галерея идей: примеры и стили", icon: "sparkles.rectangle.stack") }
                .buttonStyle(PremiumPressStyle())
        }
        .buttonStyle(PremiumCardPressStyle())
    }

    private func openExample() {
        let demo = DemoContent.apartment()
        let id = UUID()
        let start = Date()
        let rooms = demo.rooms.enumerated().map { index, plan -> FloorPlan in
            var copy = plan
            copy.id = UUID()
            copy.apartmentID = id
            copy.apartmentName = "Пример: квартира у моря".tr
            copy.createdAt = start.addingTimeInterval(Double(index) * 0.001)
            copy.proposals = plan.proposals.map { proposal in var p = proposal; p.id = UUID(); return p }
            return copy
        }
        store.floorPlans.append(contentsOf: rooms)
        store.track("example_opened")
        Haptics.success()
        store.apartmentToOpen = id
    }
}

/// Top of the Design tab.
struct DesignStudioHero: View {
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [Color(red: 0.20, green: 0.17, blue: 0.14), Color(red: 0.07, green: 0.12, blue: 0.11)], startPoint: .topLeading, endPoint: .bottomTrailing)
            StyleRoomIllustration(palette: ["#E9E4DC", "#B89C7D", "#3D3F42", "#C8A15A"])
                .frame(width: 210, height: 150)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .rotationEffect(.degrees(-5))
                .offset(x: 150, y: -70)
                .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
            Glow(color: Theme.orange.opacity(0.28), size: 280).offset(x: 170, y: -120)
            VStack(alignment: .leading, spacing: 8) {
                Text("ПЛАНИРОВКА И ДИЗАЙН").font(.caption2.weight(.bold)).tracking(1.4).foregroundStyle(Theme.gold)
                Text("Любое помещение —\nв новом стиле").font(.title2.bold()).foregroundStyle(.white)
                Text("Скан → обмеры → стиль → фотореалистичный рендер по точной геометрии и PDF.")
                    .font(.caption).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, minHeight: 240, alignment: .bottomLeading)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.white.opacity(0.06)))
    }
}

struct DesignStartCard: View {
    let icon: String
    let eyebrow: String
    let title: String
    let subtitle: String
    let accent: Color
    var prominent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(Theme.onAccent)
                    .frame(width: 44, height: 44).background(accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Spacer()
                Image(systemName: "arrow.up.right").font(.caption.weight(.bold)).foregroundStyle(accent)
            }
            Text(eyebrow.tr).font(.caption2.weight(.bold)).tracking(1.1).foregroundStyle(accent)
            Text(title.tr).font(prominent ? .title3.bold() : .headline).foregroundStyle(Theme.ink).lineLimit(2)
            Text(subtitle.tr).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: prominent ? 0 : 196, alignment: .topLeading)
        .background(
            LinearGradient(colors: [accent.opacity(prominent ? 0.20 : 0.12), Theme.panel], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(accent.opacity(0.25), lineWidth: 1))
    }
}

/// How the room work goes, in one glance.
struct DesignStepsStrip: View {
    private let steps: [(String, String, String)] = [
        ("cube.transparent", "Скан", "Стены, окна, двери"),
        ("ruler", "Обмер", "Площади, плинтус, откосы"),
        ("paintpalette", "Дизайн", "Стиль и правки текстом"),
        ("photo.on.rectangle.angled", "Результат", "Рендеры и PDF"),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("КАК ЭТО РАБОТАЕТ").font(.caption.weight(.bold)).tracking(1.3).foregroundStyle(Theme.muted)
            HStack(alignment: .top, spacing: 8) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    VStack(spacing: 6) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: step.0).font(.body.weight(.semibold)).foregroundStyle(Theme.orange)
                                .frame(width: 42, height: 42).background(Theme.orange.opacity(0.12), in: Circle())
                            Text("\(index + 1)").font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.onAccent)
                                .frame(width: 15, height: 15).background(Theme.orange, in: Circle()).offset(x: 3, y: -3)
                        }
                        Text(step.1).font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(step.2).font(.system(size: 10)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(16)
        .panelCard(20)
    }
}

struct FloorPlanRow: View {
    let plan: FloorPlan
    var body: some View {
        HStack(spacing: 14) {
            FloorPlanCanvas(plan: plan, proposal: plan.proposals.last, showDimensions: false, compact: true)
                .frame(width: 92, height: 72).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text(plan.name.tr).font(.headline).foregroundStyle(Theme.ink)
                Text("\(CalculationEngine.format((plan.area * 10).rounded() / 10)) м² · \(plan.source == .lidar ? "скан".tr : "по камере".tr)").font(.caption).foregroundStyle(Theme.muted)
                Text(plan.proposals.isEmpty ? "Дизайн ещё не создан" : "Концепций: \(plan.proposals.count)").font(.caption.weight(.semibold)).foregroundStyle(plan.proposals.isEmpty ? Theme.muted : Theme.orange)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
        }
        .padding(12)
        .panelCard(18)
    }
}

// MARK: - Plan detail with AI design

/// Плитка раздела на вкладке «Дизайн»: значок, название и что получите — крупно, чтобы не путаться.
struct DesignTile: View {
    let icon: String
    let title: String
    let subtitle: String
    let badge: String?
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Image(systemName: icon).font(.title2.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(LinearGradient(colors: [accent, accent.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Spacer()
                if let badge {
                    Text(badge.tr).font(.caption2.weight(.heavy)).tracking(0.8).foregroundStyle(accent)
                        .padding(.horizontal, 7).padding(.vertical, 3).background(accent.opacity(0.12), in: Capsule())
                }
            }
            Text(title.tr).font(.system(.headline, design: .serif, weight: .bold)).foregroundStyle(Theme.ink)
                .lineLimit(2).minimumScaleFactor(0.85)
            Text(subtitle.tr).font(.caption).foregroundStyle(Theme.muted).lineLimit(3)
                .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 168, alignment: .topLeading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(accent.opacity(0.25), lineWidth: 1))
        .shadow(color: Theme.ink.opacity(0.06), radius: 10, y: 4)
    }
}
