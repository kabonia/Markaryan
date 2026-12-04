import SwiftUI

// MARK: - Задачи, которые идут, пока пользуетесь приложением: прогулка по рендеру, живой рендер 360°, кадры дома, рендеры,
// смета по документам. Экран задачи можно свернуть — плашка поверх приложения показывает ход, «Открыть» возвращает к
// результату. Ход пишет LiveProgress (тот же, что в Dynamic Island), поэтому функции менять почти не нужно.

@MainActor
final class TaskCenter: ObservableObject {
    static let shared = TaskCenter()

    struct Item: Identifiable, Equatable {
        let id: String
        let kind: String
        var title: String
        var symbol: String
        var stage: String
        var progress: Double = 0
        var finished = false
        var failed = false
        var action: String?
        var updatedAt = Date()
    }

    /// Экран, который открывает «Открыть» на плашке (поверх всего приложения).
    enum Screen: Identifiable {
        case walk(map: WalkMap, bodies: [WallBody]?, title: String)
        case house(twin: HouseTwin, look: TwinLook)
        var id: String {
            switch self {
            case .walk(let map, _, let title): return "walk-\(title)-\(map.rooms.count)"
            case .house(let twin, _): return "house-\(twin.size)-\(twin.eave)"
            }
        }
    }

    @Published private(set) var items: [Item] = []
    @Published var presented: Screen?
    /// Как вернуться к результату задачи (экран, откуда её запустили); без него — вкладка по виду задачи.
    private var openers: [String: @MainActor () -> Void] = [:]
    /// Задан приложением: открыть вкладку по виду задачи (смета → «Смета», рендеры → «Дизайн»).
    var openKind: (@MainActor (String) -> Void)?

    var running: [Item] { items.filter { !$0.finished } }

    func start(_ id: String, kind: String, title: String, symbol: String, stage: String, open: (@MainActor () -> Void)?) {
        if let open { openers[id] = open }
        let item = Item(id: id, kind: kind, title: title, symbol: symbol, stage: stage)
        withAnimation(.snappy) {
            if let index = items.firstIndex(where: { $0.id == id }) { items[index] = item } else { items.append(item) }
        }
    }

    func update(_ id: String, stage: String, progress: Double) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].stage = stage
        items[index].progress = min(1, max(0, progress))
        items[index].updatedAt = Date()
    }

    func finish(_ id: String, stage: String, failed: Bool, action: String?) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.snappy) {
            items[index].stage = stage
            items[index].finished = true
            items[index].failed = failed
            if !failed { items[index].progress = 1 }
            items[index].action = action
            items[index].updatedAt = Date()
        }
        failed ? Haptics.warning() : Haptics.success()
        // Готовое висит 15 минут, если его не открыли и не закрыли.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15 * 60 * 1_000_000_000)
            self?.dismiss(id)
        }
    }

    func cancel(_ id: String) { dismiss(id) }

    /// «Открыть»: экран, откуда задачу запустили (или вкладка по виду); готовая задача с плашки уходит.
    func open(_ id: String) {
        let item = items.first { $0.id == id }
        if let opener = openers[id] { opener() } else if let kind = item?.kind { openKind?(kind) }
        if item?.finished == true { dismiss(id) }
    }

    func dismiss(_ id: String) {
        withAnimation(.snappy) { items.removeAll { $0.id == id } }
        openers[id] = nil
    }
}

/// Плашка поверх приложения: идёт задача — значок, название, ход; готово — «Открыть». Несколько задач — список.
struct TaskPill: View {
    @ObservedObject private var center = TaskCenter.shared
    @State private var showList = false

    var body: some View {
        if let item = center.items.last {
            HStack(spacing: 10) {
                ZStack {
                    Circle().stroke(.white.opacity(0.18), lineWidth: 3)
                    Circle().trim(from: 0, to: item.finished ? 1 : max(0.04, item.progress))
                        .stroke(item.failed ? AnyShapeStyle(Color.orange) : AnyShapeStyle(Lux.goldGradient), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.4), value: item.progress)
                    Image(systemName: item.finished ? (item.failed ? "exclamationmark" : "checkmark") : item.symbol)
                        .font(.caption.weight(.bold)).foregroundStyle(.white)
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(item.title).font(.subheadline.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                        if center.items.count > 1 {
                            Text("+\(center.items.count - 1)").font(.caption2.weight(.heavy)).foregroundStyle(Theme.ink)
                                .padding(.horizontal, 6).padding(.vertical, 1).background(Lux.goldGradient, in: Capsule())
                        }
                    }
                    Text(item.stage).font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
                Spacer(minLength: 4)
                if item.finished {
                    Button { Haptics.tap(); center.open(item.id) } label: {
                        Text((item.action ?? "Открыть").tr).font(.footnote.weight(.bold)).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 12).padding(.vertical, 7).background(Lux.goldGradient, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    Button { center.dismiss(item.id) } label: {
                        Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.7)).frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Скрыть")
                } else {
                    Text("\(Int((item.progress * 100).rounded())) %").font(.footnote.weight(.bold).monospacedDigit()).foregroundStyle(Theme.goldLight)
                }
            }
            .padding(.leading, 8).padding(.trailing, 10).padding(.vertical, 8)
            .background(Color(red: 0.05, green: 0.14, blue: 0.11).opacity(0.92), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.goldLight.opacity(0.35), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
            .contentShape(Capsule())
            .onTapGesture {
                Haptics.tap()
                if center.items.count > 1 { showList = true } else { center.open(item.id) }
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .sheet(isPresented: $showList) { TaskListView().presentationDetents([.medium]) }
            .accessibilityElement(children: .combine)
        }
    }
}

/// Все задачи: что идёт и что готово.
struct TaskListView: View {
    @ObservedObject private var center = TaskCenter.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(center.items.reversed()) { item in
                HStack(spacing: 12) {
                    Image(systemName: item.finished ? (item.failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill") : item.symbol)
                        .foregroundStyle(item.failed ? Color.orange : Theme.gold).frame(width: 26)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title).font(.subheadline.weight(.semibold))
                        Text(item.stage).font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
                        if !item.finished { ProgressView(value: item.progress).tint(Theme.gold) }
                    }
                    Spacer(minLength: 6)
                    Button((item.finished ? (item.action ?? "Открыть") : "Открыть").tr) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { center.open(item.id) }
                    }
                    .font(.footnote.weight(.bold))
                }
            }
            .navigationTitle("Задачи")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        }
    }
}

/// «Свернуть»: экран задачи закрывается, задача идёт дальше — её видно на плашке поверх приложения.
struct MinimizeTaskButton: View {
    var action: () -> Void
    var body: some View {
        Button { Haptics.tap(); action() } label: {
            Label("Свернуть — пользоваться приложением", systemImage: "chevron.down.circle.fill")
                .font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 16).padding(.vertical, 11)
                .background(Lux.goldGradient, in: Capsule())
        }
        .buttonStyle(.plain)
        .padding(.top, 8)
    }
}
