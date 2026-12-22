import SwiftUI

// MARK: - Инструкция перед сканом («Как снять комнату») и общие детали HUD скана
// Экран инструкции — по макету out-v3-guide: изометрическая комната с колонной и пилоном, путь телефона вокруг колонны,
// метка «1–1,5 м», шаги с объёмными иконками, «Видео» и «Начать скан». HUD скана (out-v3-live) собирают
// RoomScanView, LidarScanView и HouseScanView из деталей ниже: верхняя стеклянная полоса, подсказка,
// мини‑карта, большая кнопка «Готово» и широкие стеклянные кнопки.

/// Инструкция перед сканом. `onStart == nil` — экран показан из «Помощи»: внизу только «Понятно».
/// Что снимаем: план комнаты (RoomPlan) или 3D‑модель с цветом (сетка лидара).
enum ScanGuideKind { case room, mesh }

struct ScanGuideView<Extras: View>: View {
    typealias Kind = ScanGuideKind

    var kind: Kind = .room
    /// Сокращённый вид для тех, кто уже снимал: шаги свёрнуты, картинка ниже.
    var compact = false
    var hasLiDAR = true
    var backTitle: String? = nil
    var startTitle = "Начать скан"
    var onClose: () -> Void
    var onStart: (() -> Void)?
    var onManual: (() -> Void)?
    /// Свой заголовок вместо «Как снять комнату». Русский ключ.
    var title: String? = nil
    /// Картинка и шаги съёмки; `false` — когда эта инструкция к iPhone не подходит (нет датчика глубины).
    var showsGuide = true
    /// Выбор перед сканом (`extras`) — сразу под заголовком, до картинки и шагов.
    var extrasFirst = false
    /// Строка над кнопками: что выбрано перед стартом. Уже переведено.
    var startNote: String? = nil
    /// Подпись и значок кнопки рядом со стартом. Русский ключ.
    var manualTitle = "Вручную"
    var manualIcon = "pencil"
    let extras: Extras

    @State private var showVideo = false
    @State private var showSteps = false

    init(kind: Kind = .room, compact: Bool = false, hasLiDAR: Bool = true, backTitle: String? = nil, startTitle: String = "Начать скан",
         onClose: @escaping () -> Void, onStart: (() -> Void)? = nil, onManual: (() -> Void)? = nil,
         title: String? = nil, showsGuide: Bool = true, extrasFirst: Bool = false, startNote: String? = nil,
         manualTitle: String = "Вручную", manualIcon: String = "pencil", @ViewBuilder extras: () -> Extras) {
        self.kind = kind
        self.compact = compact
        self.hasLiDAR = hasLiDAR
        self.backTitle = backTitle
        self.startTitle = startTitle
        self.onClose = onClose
        self.onStart = onStart
        self.onManual = onManual
        self.title = title
        self.showsGuide = showsGuide
        self.extrasFirst = extrasFirst
        self.startNote = startNote
        self.manualTitle = manualTitle
        self.manualIcon = manualIcon
        self.extras = extras()
    }

    struct Step: Identifiable {
        let id: Int
        let title: String
        let text: String
        let symbol: String
        let palette: IconPalette
        var isNew = false
    }

    static func steps(for kind: Kind) -> [Step] {
        switch kind {
        case .room:
            return [
                Step(id: 0, title: "Свет и свободный пол", text: "Включите свет, отодвиньте вещи от стен", symbol: "sun.max.fill", palette: .amber),
                Step(id: 1, title: "Обойдите по периметру", text: "Телефон на уровне груди, спокойный шаг", symbol: "figure.walk", palette: .blue),
                Step(id: 2, title: "Держите 1–1,5 м от стен", text: "В каждом углу задержитесь на секунду", symbol: "arrow.left.and.right", palette: .violet),
                Step(id: 3, title: "Колонны и ниши отметьте", text: "Колонну обойдите по кругу, пилон — с двух сторон", symbol: "rectangle.portrait.fill", palette: .slate, isNew: true),
                Step(id: 4, title: "Проверьте размеры", text: "После скана сверьте одну стену с рулеткой", symbol: "ruler", palette: .green)
            ]
        case .mesh:
            return [
                Step(id: 0, title: "Свет и свободный пол", text: "Включите весь свет. Уберите из кадра людей и животных.", symbol: "sun.max.fill", palette: .amber),
                Step(id: 1, title: "Обойдите по периметру", text: "Медленно идите вдоль стен на расстоянии 1–3 м.", symbol: "figure.walk", palette: .blue),
                Step(id: 2, title: "От пола до потолка", text: "Ведите телефон, как кисточкой. Цветная сетка — то, что уже снято.", symbol: "arrow.up.and.down", palette: .violet),
                Step(id: 3, title: "Пол, потолок и углы", text: "Снимите места за мебелью. Галочки внизу покажут, что готово.", symbol: "checklist", palette: .teal),
                Step(id: 4, title: "1,5–3 минуты", text: "На комнату обычно уходит 1,5–3 минуты. Можно ставить на паузу.", symbol: "timer", palette: .green)
            ]
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                topBar
                Text(screenTitle)
                    .screenTitleStyle()
                    .fixedSize(horizontal: false, vertical: true)
                    .appearStagger(index: 0)
                // Выбор перед сканом виден сразу, без прокрутки; картинка и шаги — ниже.
                if extrasFirst { extras }
                if showsGuide {
                    illustration.appearStagger(index: 1)
                    stepsCard.appearStagger(index: 2)
                }
                if !extrasFirst { extras }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 16)
            .readableWidth(620)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .screenBackground()
        .sheet(isPresented: $showVideo) { FeatureIntroSheet(intro: .roomScan) }
        .onAppear { showSteps = !compact }
    }

    private var screenTitle: String {
        (title ?? (kind == .room ? "Как снять комнату" : "Как снять 3D‑модель")).tr
    }

    private var topBar: some View {
        HStack {
            if let backTitle {
                Button { Haptics.tap(); onClose() } label: {
                    Label(backTitle.tr, systemImage: "chevron.left").font(.headline).foregroundStyle(Theme.accent)
                }
                .buttonStyle(.pressScale)
            }
            Spacer()
            CircleGlassButton("xmark", label: "Закрыть") { onClose() }
        }
        .padding(.top, 4)
    }

    // MARK: Картинка

    private var illustration: some View {
        // Видеоурок — про скан комнаты; у 3D‑модели свои шаги ниже, ролик про комнату им противоречил.
        ScanGuideIllustration(hasLiDAR: hasLiDAR, showColumn: kind == .room, onVideo: kind == .room ? { showVideo = true } : nil)
            .frame(height: compact ? 240 : 320)
            .softCard(radius: 30, raised: true)
    }

    // MARK: Шаги

    private var stepsCard: some View {
        VStack(spacing: 0) {
            if compact {
                Button {
                    Haptics.selection()
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showSteps.toggle() }
                } label: {
                    HStack(spacing: 12) {
                        GradientIconTile("list.bullet", palette: .slate, size: 40)
                        Text("Как снимать").font(.cardTitle).foregroundStyle(Theme.ink)
                        Spacer()
                        Image(systemName: "chevron.down").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                            .rotationEffect(.degrees(showSteps ? 180 : 0))
                    }
                    .padding(14).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if showSteps {
                let steps = Self.steps(for: kind)
                ForEach(steps) { step in
                    if step.id > 0 || compact { Divider().overlay(Theme.hairline).padding(.leading, 82) }
                    stepRow(step).appearStagger(index: step.id + 3)
                }
            }
        }
        .softCard(radius: 26)
    }

    private func stepRow(_ step: Step) -> some View {
        HStack(spacing: 16) {
            GradientIconTile(step.symbol, palette: step.palette, size: 50)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(step.title.tr).font(.cardTitle).foregroundStyle(Theme.ink)
                    if step.isNew {
                        Text("Новое").font(.caption2.weight(.heavy)).foregroundStyle(Theme.background)
                            .padding(.horizontal, 6).padding(.vertical, 2).background(Theme.ink, in: Capsule())
                    }
                }
                Text(step.text.tr).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    // MARK: Низ

    private var bottomBar: some View {
        VStack(spacing: 8) {
            // Что выбрано выше — видно и тогда, когда карточки выбора ушли за край экрана.
            if let startNote, onStart != nil {
                Text(startNote).font(.caption.weight(.medium)).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity)
            }
            HStack(spacing: 12) {
                if let onManual {
                    Button { Haptics.tap(); onManual() } label: {
                        Label(manualTitle.tr, systemImage: manualIcon).font(.headline).foregroundStyle(Theme.ink)
                            .lineLimit(1).minimumScaleFactor(0.85)
                            .frame(minHeight: 54).padding(.horizontal, 18)
                            .softCard(radius: 18)
                    }
                    .buttonStyle(PremiumPressStyle())
                    .fixedSize(horizontal: true, vertical: false)
                }
                if let onStart {
                    PrimaryButton(title: startTitle, icon: "viewfinder") { onStart() }
                } else {
                    PrimaryButton(title: "Понятно", icon: "checkmark") { onClose() }
                }
            }
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 8)
        .readableWidth(620)
        .background {
            LinearGradient(colors: [Theme.meshBase.opacity(0), Theme.meshBase.opacity(0.92), Theme.meshBase], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }
}

extension ScanGuideView where Extras == EmptyView {
    init(kind: Kind = .room, compact: Bool = false, hasLiDAR: Bool = true, backTitle: String? = nil, startTitle: String = "Начать скан",
         onClose: @escaping () -> Void, onStart: (() -> Void)? = nil, onManual: (() -> Void)? = nil,
         title: String? = nil, showsGuide: Bool = true, extrasFirst: Bool = false, startNote: String? = nil,
         manualTitle: String = "Вручную", manualIcon: String = "pencil") {
        self.init(kind: kind, compact: compact, hasLiDAR: hasLiDAR, backTitle: backTitle, startTitle: startTitle,
                  onClose: onClose, onStart: onStart, onManual: onManual, title: title, showsGuide: showsGuide,
                  extrasFirst: extrasFirst, startNote: startNote, manualTitle: manualTitle, manualIcon: manualIcon) { EmptyView() }
    }
}

/// Экран «Помощи»: инструкция скана листом, без кнопки старта.
struct ScanGuideHelpSheet: View {
    var kind: ScanGuideKind = .room
    var hasLiDAR = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // `extras:` с меткой: без неё замыкание подошло бы и к `onStart` у варианта без дополнений.
        ScanGuideView(kind: kind, hasLiDAR: hasLiDAR, onClose: { dismiss() }, extras: {
            if kind == .room && hasLiDAR { RoomScanHelpExtras() }
        })
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Theme.Radius.sheet)
    }
}

/// «Помощь» скана комнаты: квартира целиком, что делать во время скана и сложные случаи (на экране перед сканом —
/// только нужное для старта).
struct RoomScanHelpExtras: View {
    private static let hardCases: [(text: String, icon: String)] = [
        ("Кухня‑гостиная — снимайте как одну комнату: так план и материалы будут цельными.", "rectangle.split.2x1"),
        ("Арка или проём без двери — закончите комнату у проёма и нажмите «Следующая комната».", "door.left.hand.open"),
        ("Коридор и холл — отдельной комнатой: в расчёте материалов у них свой набор работ.", "arrow.left.and.right"),
        ("Г‑образная комната и ниши — обойдите все углы, iPhone сам соберёт сложный контур.", "square.on.square.dashed"),
        ("Мебель вплотную к стене — по возможности отодвиньте: иначе стена за ней будет короче.", "sofa")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            tip("slider.horizontal.3", palette: .green,
                "Что снимать — план или план + 3D — выбирается на первом экране, до старта. ИИ‑помощника можно включить и выключить кнопкой вверху прямо во время скана.")
            tip("square.split.2x2", palette: .teal, "Квартира целиком: после комнаты нажмите «Следующая комната» и идите дальше")
            tip("scope", palette: .blue, "«Отметить деталь» — наведите крестик на арку, короб или колонну и выберите, что это.")
            tip("hand.tap", palette: .amber, "Подпись на камере можно нажать: «Верно», «Убрать» или «Выбрать другое».")
            tip("questionmark.bubble", palette: .violet,
                "Датчик не уверен или ИИ видит другое — на камере появится вопрос. Ответьте одним касанием или пропустите: находка останется «проверить».")
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    GradientIconTile("questionmark", palette: .slate, size: 36)
                    Text("Сложные случаи").font(.cardTitleSmall).foregroundStyle(Theme.ink)
                }
                ForEach(Self.hardCases, id: \.text) { item in
                    Label(item.text.tr, systemImage: item.icon).font(.footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
        }
    }

    private func tip(_ icon: String, palette: IconPalette, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            GradientIconTile(icon, palette: palette, size: 44)
            Text(text.tr).font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
    }
}

// MARK: - Изометрическая комната

/// Комната в изометрии: две стены с окном и дверью, пилон у стены, колонна посередине, точки лидара, путь телефона по кругу
/// вокруг колонны и метка «1–1,5 м». Телефон медленно едет по пути (без движения при «Уменьшении движения»).
struct ScanGuideIllustration: View {
    var hasLiDAR = true
    var showColumn = true
    var onVideo: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let length = 4.6   // вдоль x (правая стена)
    private static let width = 4.2    // вдоль y (левая стена)
    private static let height = 2.5
    private static let column = (x: 2.5, y: 2.3, size: 0.42)
    private static let pathRadius = 1.25

    var body: some View {
        GeometryReader { geo in
            let iso = Iso(size: geo.size, length: Self.length, width: Self.width, height: Self.height)
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Theme.meshBlue.opacity(0.10), Theme.meshLilac.opacity(0.10), Theme.meshMint.opacity(0.14)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Canvas { context, _ in draw(&context, iso) }
                if showColumn { labels(iso) }
                phone(iso)
                badges
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Схема: обойдите колонну по кругу в 1–1,5 м")
    }

    /// Изометрия: x уходит вправо‑вниз, y — влево‑вниз, z — вверх; комната вписана в размер картинки.
    struct Iso {
        let scale: CGFloat
        let origin: CGPoint
        init(size: CGSize, length: Double, width: Double, height: Double) {
            let c = cos(Double.pi / 6), s = sin(Double.pi / 6)
            let spanX = (length + width) * c
            let spanY = (length + width) * s + height
            let k = min(Double(size.width) * 0.84 / spanX, Double(size.height) * 0.78 / spanY)
            scale = CGFloat(k)
            let left = Double(size.width) / 2 - (length - width) * c * k / 2
            let top = Double(size.height) / 2 - ((length + width) * s - height) * k / 2 + 6
            origin = CGPoint(x: left, y: top)
        }
        func callAsFunction(_ x: Double, _ y: Double, _ z: Double = 0) -> CGPoint {
            let c = cos(Double.pi / 6), s = sin(Double.pi / 6)
            return CGPoint(x: origin.x + CGFloat((x - y) * c) * scale, y: origin.y + CGFloat((x + y) * s - z) * scale)
        }
        func poly(_ points: [(Double, Double, Double)]) -> Path {
            var path = Path()
            guard let first = points.first else { return path }
            path.move(to: self(first.0, first.1, first.2))
            for p in points.dropFirst() { path.addLine(to: self(p.0, p.1, p.2)) }
            path.closeSubpath()
            return path
        }
    }

    private static let floorColor = Color(red: 0.937, green: 0.835, blue: 0.682)
    private static let plankColor = Color(red: 0.851, green: 0.725, blue: 0.553)
    private static let leftWall = Color(red: 0.925, green: 0.918, blue: 0.898)
    private static let rightWall = Color(red: 0.973, green: 0.969, blue: 0.957)
    private static let edge = Color(red: 0.780, green: 0.784, blue: 0.800)

    private func draw(_ context: inout GraphicsContext, _ iso: Iso) {
        let L = Self.length, W = Self.width, H = Self.height
        // Пол с досками.
        context.fill(iso.poly([(0, 0, 0), (L, 0, 0), (L, W, 0), (0, W, 0)]), with: .color(Self.floorColor))
        var planks = Path()
        var x = 0.45
        while x < L { planks.move(to: iso(x, 0)); planks.addLine(to: iso(x, W)); x += 0.45 }
        context.stroke(planks, with: .color(Self.plankColor.opacity(0.55)), lineWidth: 0.8)
        // Стены: левая (x = 0) и правая (y = 0), сверху — торец.
        context.fill(iso.poly([(0, 0, 0), (0, W, 0), (0, W, H), (0, 0, H)]), with: .color(Self.leftWall))
        context.fill(iso.poly([(0, 0, 0), (L, 0, 0), (L, 0, H), (0, 0, H)]), with: .color(Self.rightWall))
        context.fill(iso.poly([(-0.14, -0.14, H), (L, -0.14, H), (L, 0, H), (0, 0, H), (0, W, H), (-0.14, W, H)]), with: .color(.white))
        context.stroke(iso.poly([(-0.14, -0.14, H), (L, -0.14, H), (L, 0, H), (0, 0, H), (0, W, H), (-0.14, W, H)]), with: .color(Self.edge), lineWidth: 1)
        context.fill(iso.poly([(-0.14, W, 0), (0, W, 0), (0, W, H), (-0.14, W, H)]), with: .color(Self.edge))
        context.fill(iso.poly([(L, -0.14, 0), (L, 0, 0), (L, 0, H), (L, -0.14, H)]), with: .color(Self.edge))
        // Окно на правой стене, дверь на левой.
        context.fill(iso.poly([(2.7, 0, 0.9), (3.9, 0, 0.9), (3.9, 0, 2.05), (2.7, 0, 2.05)]), with: .color(Color(red: 0.62, green: 0.80, blue: 0.97)))
        context.stroke(iso.poly([(2.7, 0, 0.9), (3.9, 0, 0.9), (3.9, 0, 2.05), (2.7, 0, 2.05)]), with: .color(.white), lineWidth: 2.5)
        var mullion = Path(); mullion.move(to: iso(3.3, 0, 0.9)); mullion.addLine(to: iso(3.3, 0, 2.05))
        context.stroke(mullion, with: .color(.white), lineWidth: 2)
        context.fill(iso.poly([(0, 3.0, 0), (0, 3.8, 0), (0, 3.8, 2.05), (0, 3.0, 2.05)]), with: .color(Color(red: 0.82, green: 0.73, blue: 0.62)))
        // Точки лидара на стенах.
        var dots = Path()
        for zi in stride(from: 0.35, to: H - 0.2, by: 0.38) {
            for xi in stride(from: 0.3, to: L - 0.1, by: 0.42) where !(xi > 2.6 && xi < 4.0 && zi > 0.8 && zi < 2.1) {
                let p = iso(xi, 0, zi); dots.addEllipse(in: CGRect(x: p.x - 1.4, y: p.y - 1.4, width: 2.8, height: 2.8))
            }
            for yi in stride(from: 0.3, to: W - 0.1, by: 0.42) where !(yi > 2.9 && yi < 3.9 && zi < 2.1) {
                let p = iso(0, yi, zi); dots.addEllipse(in: CGRect(x: p.x - 1.4, y: p.y - 1.4, width: 2.8, height: 2.8))
            }
        }
        context.fill(dots, with: .color(Theme.orangeSoft.opacity(0.75)))
        guard showColumn else { return }
        // Пилон у левой стены.
        box(&context, iso, x0: 0, x1: 0.28, y0: 1.1, y1: 1.5, z1: H, highlight: false)
        // Путь телефона вокруг колонны и сектор обзора.
        let c = Self.column
        let cx = c.x + c.size / 2, cy = c.y + c.size / 2
        var ring = Path()
        for i in 0...64 {
            let a = Double(i) / 64 * 2 * .pi
            let p = iso(cx + cos(a) * Self.pathRadius, cy + sin(a) * Self.pathRadius)
            if i == 0 { ring.move(to: p) } else { ring.addLine(to: p) }
        }
        context.fill(ring, with: .color(Theme.orangeSoft.opacity(0.14)))
        context.stroke(ring, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, dash: [7, 6]))
        var reach = Path(); reach.move(to: iso(cx, cy)); reach.addLine(to: iso(cx + Self.pathRadius, cy))
        context.stroke(reach, with: .color(Theme.accent.opacity(0.7)), style: StrokeStyle(lineWidth: 1.2, dash: [2, 3]))
        // Колонна посередине.
        box(&context, iso, x0: c.x, x1: c.x + c.size, y0: c.y, y1: c.y + c.size, z1: H, highlight: true)
    }

    /// Брусок с видимыми гранями: верх, грань x = x1 и грань y = y1.
    private func box(_ context: inout GraphicsContext, _ iso: Iso, x0: Double, x1: Double, y0: Double, y1: Double, z1: Double, highlight: Bool) {
        let fill = highlight ? Theme.accentTint.opacity(0.92) : Color.white.opacity(0.95)
        let line = highlight ? Theme.accent : Theme.orangeSoft
        let faces = [
            iso.poly([(x1, y0, 0), (x1, y1, 0), (x1, y1, z1), (x1, y0, z1)]),
            iso.poly([(x0, y1, 0), (x1, y1, 0), (x1, y1, z1), (x0, y1, z1)]),
            iso.poly([(x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)])
        ]
        for (index, face) in faces.enumerated() {
            context.fill(face, with: .color(index == 1 ? fill.opacity(0.8) : fill))
            context.stroke(face, with: .color(line), lineWidth: 1.6)
        }
        if highlight {
            var dots = Path()
            for z in stride(from: 0.2, to: z1 - 0.1, by: 0.26) {
                for t in [0.25, 0.75] {
                    let a = iso(x1, y0 + (y1 - y0) * t, z), b = iso(x0 + (x1 - x0) * t, y1, z)
                    dots.addEllipse(in: CGRect(x: a.x - 1.5, y: a.y - 1.5, width: 3, height: 3))
                    dots.addEllipse(in: CGRect(x: b.x - 1.5, y: b.y - 1.5, width: 3, height: 3))
                }
            }
            context.fill(dots, with: .color(Theme.accent))
        }
    }

    // MARK: Подписи и телефон

    private func labels(_ iso: Iso) -> some View {
        let c = Self.column
        let cx = c.x + c.size / 2, cy = c.y + c.size / 2
        return ZStack(alignment: .topLeading) {
            tag("пилон").position(offset(iso(0.14, 1.3, Self.height + 0.55), dy: 0))
            tag("колонна").position(offset(iso(cx, cy, Self.height + 0.35), dy: 0))
            Text("1–1,5 м").font(.subheadline.weight(.heavy)).foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Theme.accentGradient, in: Capsule())
                .shadow(color: Theme.accent.opacity(0.35), radius: 6, x: 0, y: 3)
                .position(offset(iso(cx + Self.pathRadius * 0.95, cy + Self.pathRadius * 0.55), dy: 10))
        }
    }

    private func offset(_ p: CGPoint, dy: CGFloat) -> CGPoint { CGPoint(x: p.x, y: p.y + dy) }

    private func tag(_ title: String) -> some View {
        Text(title.tr).font(.caption.weight(.heavy)).foregroundStyle(Theme.Day.accentDeep)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Color.white, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.orangeSoft, lineWidth: 1.5))
    }

    private func phone(_ iso: Iso) -> some View {
        let c = Self.column
        let cx = c.x + c.size / 2, cy = c.y + c.size / 2
        return TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0.0 : timeline.date.timeIntervalSinceReferenceDate
            let angle = 2.1 + t * 0.45
            let p = iso(cx + cos(angle) * Self.pathRadius, cy + sin(angle) * Self.pathRadius, 0.9)
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.19, blue: 0.22), Color(red: 0.05, green: 0.07, blue: 0.09)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Theme.accent.opacity(0.85)).padding(3))
                .frame(width: 20, height: 34)
                .rotationEffect(.degrees(-18))
                .shadow(color: Color.black.opacity(0.25), radius: 4, x: 0, y: 3)
                .position(p)
        }
        .allowsHitTesting(false)
    }

    /// Подходит ли это устройство: на iPad — про iPad, на iPhone — про iPhone.
    private var deviceBadge: String {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        if hasLiDAR { return pad ? "Этот iPad подходит" : "Этот iPhone подходит" }
        return pad ? "Нужен iPad Pro" : "Нужен iPhone Pro"
    }

    private var badges: some View {
        VStack {
            HStack {
                Spacer()
                HStack(spacing: 7) {
                    Image(systemName: hasLiDAR ? "checkmark.circle.fill" : "info.circle.fill")
                        .font(.body.weight(.bold)).foregroundStyle(hasLiDAR ? Theme.success : Theme.muted)
                    Text(deviceBadge.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .glassSurface(in: Capsule())
            }
            Spacer()
            HStack {
                if let onVideo {
                    Button { Haptics.tap(); onVideo() } label: {
                        HStack(spacing: 9) {
                            Image(systemName: "play.fill").font(.caption.weight(.bold)).foregroundStyle(.white)
                                .frame(width: 30, height: 30).background(Theme.ink, in: Circle())
                            Text("Видеоурок").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        }
                        .padding(.leading, 6).padding(.trailing, 14).padding(.vertical, 6)
                        .glassSurface(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.pressScale)
                    .accessibilityLabel("Видеоурок")
                }
                Spacer()
            }
        }
        .padding(14)
    }
}

// MARK: - Детали HUD скана (поверх камеры)

/// Верхняя полоса скана: закрыть, название и «время · снято», справа — свои кнопки; ниже — полоса прогресса.
struct ScanHUDTopBar<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var recording = true
    /// nil — без полосы прогресса.
    var progress: Double? = nil
    let onClose: () -> Void
    let trailing: Trailing

    init(title: String, subtitle: String? = nil, recording: Bool = true, progress: Double? = nil,
         onClose: @escaping () -> Void, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.recording = recording
        self.progress = progress
        self.onClose = onClose
        self.trailing = trailing()
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                CircleGlassButton("xmark", label: "Закрыть", size: 48, tone: .dark) { onClose() }
                HStack(spacing: 10) {
                    if recording { ScanRecDot() }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title.tr).font(.headline).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
                        if let subtitle {
                            Text(subtitle).font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(.white.opacity(0.75))
                                .lineLimit(1).contentTransition(.numericText())
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).frame(minHeight: 52)
                .glassSurface(in: RoundedRectangle(cornerRadius: 20, style: .continuous), tone: .dark)
                trailing
            }
            if let progress { ScanProgressBar(progress: progress) }
        }
    }
}

extension ScanHUDTopBar where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, recording: Bool = true, progress: Double? = nil, onClose: @escaping () -> Void) {
        self.init(title: title, subtitle: subtitle, recording: recording, progress: progress, onClose: onClose) { EmptyView() }
    }
}

/// Красная «запись» с мягкой пульсацией.
struct ScanRecDot: View {
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            Circle().fill(Theme.danger.opacity(0.35)).frame(width: 22, height: 22).scaleEffect(pulse ? 1 : 0.6)
            Circle().fill(Theme.danger).frame(width: 11, height: 11)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
        }
        .accessibilityHidden(true)
    }
}

/// Тонкая полоса прогресса над камерой: изумруд на белой дорожке.
struct ScanProgressBar: View {
    let progress: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.3))
                Capsule().fill(LinearGradient(colors: [Theme.mint, Theme.orangeSoft], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(8, geo.size.width * min(1, max(0, progress))))
                    .animation(.spring(response: 0.5, dampingFraction: 0.85), value: progress)
            }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel("Снято")
        .accessibilityValue(Text(min(1, max(0, progress)), format: .percent.precision(.fractionLength(0))))
    }
}

/// Подсказка, что делать дальше: светлое стекло, круглая иконка и тёмный текст. `warning` — красная иконка.
struct ScanCoachPill: View {
    let text: String
    var icon = "arrow.right"
    var warning = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.subheadline.weight(.bold)).foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(warning ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(Theme.accentGradient), in: Circle())
                .symbolEffect(.bounce, value: text)
            Text(text.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
        .padding(.leading, 8).padding(.trailing, 18).padding(.vertical, 8)
        .glassSurface(in: Capsule())
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: text)
        .accessibilityElement(children: .combine)
    }
}

/// Большая круглая кнопка «Готово» (затвор): белый круг с изумрудной подписью в стеклянном кольце.
struct ScanShutterButton: View {
    var title = "Готово"
    var size: CGFloat = 86
    var dimmed = false
    let action: () -> Void

    var body: some View {
        Button { Haptics.success(); action() } label: {
            ZStack {
                Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 4)
                    .frame(width: size + 14, height: size + 14)
                    .glassSurface(in: Circle(), tone: .dark)
                Circle().fill(Color.white).frame(width: size, height: size)
                    .shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 6)
                Text(title.tr).font(.headline.weight(.heavy)).foregroundStyle(Theme.Day.accentDeep)
                    .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 8)
            }
            .frame(width: size + 14, height: size + 14)
            .opacity(dimmed ? 0.55 : 1)
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .accessibilityLabel(Text(title.tr))
    }
}

/// Чипы «что уже снято», как в макете скана: «Стены 3 из 4», «Окно», «Дверь» — зелёные с галочкой, когда есть.
struct ScanProgressChips: View {
    let walls: Int
    let windows: Int
    let doors: Int

    var body: some View {
        HStack(spacing: 6) {
            chip(String(format: "Стены %lld из %lld".tr, walls, max(4, walls)), done: walls >= 4)
            chip("Окно".tr, done: windows > 0)
            chip("Дверь".tr, done: doors > 0)
        }
    }

    private func chip(_ text: String, done: Bool) -> some View {
        HStack(spacing: 5) {
            if done { Image(systemName: "checkmark").font(.caption2.weight(.heavy)) }
            Text(text).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
        }
        .foregroundStyle(done ? Color(red: 0.48, green: 0.94, blue: 0.74) : Color.white.opacity(0.75))
        .frame(maxWidth: .infinity, minHeight: 30)
        .background(done ? Color(red: 0.24, green: 0.86, blue: 0.59).opacity(0.18) : Color.white.opacity(0.1), in: Capsule())
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: done)
    }
}

/// Малая круглая кнопка у затвора («Отметить деталь», «Убрать последнюю»): стеклянный круг и подпись под ним
/// (длинная — в две строки).
struct ScanSmallControl: View {
    let title: String
    let icon: String
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.12), in: Circle())
                Text(title.tr).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 96)
            .opacity(disabled ? 0.45 : 1)
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .disabled(disabled)
    }
}

/// Широкая стеклянная кнопка HUD («Шаг назад», «Следующая комната»): тёмное стекло и белая подпись.
struct ScanHUDButton: View {
    let title: String
    let icon: String
    var highlighted = false
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            Label(title.tr, systemImage: icon).font(.subheadline.weight(.semibold))
                .foregroundStyle(highlighted ? Theme.accent : .white)
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, minHeight: 52)
                .padding(.horizontal, 10)
                .background {
                    if highlighted {
                        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white)
                    } else {
                        Color.clear.glassSurface(in: RoundedRectangle(cornerRadius: 18, style: .continuous), tone: .dark, interactive: true)
                    }
                }
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
    }
}

/// Карточка мини‑карты над камерой — тёмное стекло 22.
struct ScanMapCard<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        content.padding(8).glassCard(radius: 22, tone: .dark)
    }
}
