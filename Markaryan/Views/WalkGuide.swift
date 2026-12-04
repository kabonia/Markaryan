import SwiftUI

// MARK: - Подсказчик маршрута в 3D‑прогулке: «изнутри — наружу» шаг за шагом, стрелка к цели и быстрые переходы.

extension WalkGoal {
    var title: String {
        switch self {
        case .look: return "Осмотритесь"
        case .door: return "Подойдите к входной двери"
        case .exit: return "Выйдите на улицу"
        case .terrace: return "Терраса: оглянитесь на дом"
        case .facade: return "Посмотрите на фасад"
        case .yard: return "Обойдите двор"
        }
    }

    var hint: String {
        switch self {
        case .look: return "Ведите пальцем по экрану — смотреть вокруг. Джойстик слева — идти."
        case .door: return "Идите к золотой метке у выхода — или нажмите «Провести»."
        case .exit: return "Дверь открыта: идите джойстиком прямо в проём."
        case .terrace: return "Пройдите к краю террасы и повернитесь лицом к дому."
        case .facade: return "Идите по дорожке к калитке и обернитесь — дом виден целиком."
        case .yard: return "Зайдите за угол дома: газон, деревья и забор можно обойти."
        }
    }

    var icon: String {
        switch self {
        case .look: return "eye.fill"
        case .door: return "door.left.hand.open"
        case .exit: return "figure.walk"
        case .terrace: return "sofa.fill"
        case .facade: return "house.fill"
        case .yard: return "tree.fill"
        }
    }
}

extension WalkStop {
    var title: String {
        switch self {
        case .inside: return "В дом"
        case .door: return "К двери"
        case .porch: return "Крыльцо"
        case .terrace: return "Терраса"
        case .facade: return "Фасад"
        case .yard: return "Двор"
        }
    }

    var icon: String {
        switch self {
        case .inside: return "sofa.fill"
        case .door: return "door.left.hand.open"
        case .porch: return "figure.walk"
        case .terrace: return "sun.max.fill"
        case .facade: return "house.fill"
        case .yard: return "tree.fill"
        }
    }
}

/// Стрелка к цели шага и расстояние: поворачивается вместе со взглядом.
struct WalkGoalArrow: View {
    @ObservedObject var state: WalkPoseState
    let target: PlanPoint

    var body: some View {
        let pose = state.pose
        let dx = target.x - pose.x, dy = target.y - pose.y
        let distance = (dx * dx + dy * dy).squareRoot()
        // Угол цели относительно взгляда: 0 — прямо, плюс — справа.
        let angle = remainder(atan2(dy, dx) - pose.yaw, 2 * Double.pi)
        HStack(spacing: 5) {
            Image(systemName: "location.north.fill").font(.system(size: 13, weight: .bold))
                .rotationEffect(.radians(angle))
            Text(String(format: "%lld м".tr, Int(distance.rounded()))).font(.caption.weight(.bold)).monospacedDigit()
        }
        .foregroundStyle(Theme.goldLight)
        .accessibilityLabel(String(format: "До цели %lld м".tr, Int(distance.rounded())))
    }
}

/// Карточка маршрута: какой шаг, что сделать, стрелка к цели и «Провести».
struct WalkCoachCard: View {
    @ObservedObject var model: WalkthroughModel

    var body: some View {
        Group {
            if let goal = model.goal {
                step(goal).id(goal.rawValue)
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
            } else {
                finished.transition(.scale(scale: 0.92).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: model.goalsDone)
    }

    private var dots: some View {
        let current: Int = model.goal?.rawValue ?? WalkGoal.allCases.count
        return HStack(spacing: 4) {
            ForEach(WalkGoal.allCases) { item in
                dot(done: item.rawValue < current, now: item.rawValue == current)
            }
        }
    }

    private func dot(done: Bool, now: Bool) -> some View {
        let style: AnyShapeStyle = done ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.white.opacity(now ? 0.9 : 0.28))
        return Capsule().fill(style).frame(width: now ? 16 : 7, height: 4)
    }

    private func step(_ goal: WalkGoal) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                Circle().fill(Theme.accentGradient).frame(width: 42, height: 42)
                Image(systemName: goal.icon).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.onAccent)
                    .symbolEffect(.bounce, value: model.goalsDone)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(String(format: "Шаг %lld из %lld".tr, goal.rawValue + 1, WalkGoal.allCases.count))
                        .font(.caption2.weight(.bold)).foregroundStyle(Theme.goldLight)
                    dots
                }
                Text(goal.title.tr).font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text(goal.hint.tr).font(.caption).foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                if goal != .look {
                    HStack(spacing: 10) {
                        Button { Haptics.tap(); model.travel(to: goal.stop) } label: {
                            Label("Провести", systemImage: "arrow.turn.up.right").font(.caption.weight(.bold)).foregroundStyle(Theme.onAccent)
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(Theme.accentGradient, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        if let target = model.goalPoint { WalkGoalArrow(state: model.poseState, target: target) }
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: 460, alignment: .leading)
        .background(Color.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 1))
        .overlay(alignment: .topTrailing) { hide }
        .accessibilityElement(children: .contain)
    }

    private var finished: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.seal.fill").font(.title3).foregroundStyle(Theme.orange)
                    .symbolEffect(.bounce, value: model.goalsDone)
                Text("Маршрут пройден").font(.subheadline.weight(.bold)).foregroundStyle(.white)
            }
            Text("Вы посмотрели дом изнутри и снаружи. Гуляйте свободно: внизу — быстрые переходы, на плане — любая точка.")
                .font(.caption).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button { Haptics.tap(); model.travel(to: .inside) } label: {
                    Label("В дом", systemImage: "sofa.fill").font(.caption.weight(.bold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 12).padding(.vertical, 7).background(Theme.accentGradient, in: Capsule())
                }
                .buttonStyle(.plain)
                Button { Haptics.tap(); model.restartGuide() } label: {
                    Label("Ещё раз", systemImage: "arrow.counterclockwise").font(.caption.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 7).background(Color.white.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(maxWidth: 460, alignment: .leading)
        .background(Color.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 1))
        .overlay(alignment: .topTrailing) { hide }
    }

    private var hide: some View {
        Button { Haptics.tap(); withAnimation(.easeOut(duration: 0.25)) { model.guideOn = false } } label: {
            Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.8))
                .frame(width: 26, height: 26).background(Color.white.opacity(0.12), in: Circle())
                .padding(6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Скрыть маршрут")
    }
}

/// Быстрые переходы: одним касанием — в дом, к двери, на террасу, к фасаду, во двор.
struct WalkStopsBar: View {
    @ObservedObject var model: WalkthroughModel
    private let stops: [WalkStop] = [.inside, .door, .terrace, .facade, .yard]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Text("Перейти:").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                ForEach(stops) { stop in
                    let here = stop == .inside ? !model.outside : false
                    Button { Haptics.tap(); model.travel(to: stop) } label: {
                        Label(stop.title.tr, systemImage: stop.icon).font(.caption.weight(.bold))
                            .foregroundStyle(here ? Theme.onAccent : Color.white)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(here ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.black.opacity(0.5)), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.white.opacity(here ? 0 : 0.2), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }
}
