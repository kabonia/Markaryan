import Foundation
#if canImport(Network)
import Network
#endif

// MARK: - Связь: есть она или нет, и одно событие «вернулась» на всё приложение
// Полоска «Нет сети» обещает: «ИИ и цены — когда связь вернётся». Обещание выполняется здесь: кому нужна сеть, один раз
// записывается в `whenBack` — цены, возможности ИИ, недосланные оплаты, сметы — и запускается сам. Правило «вернулась» —
// чистое, без iOS (Tests/AppNetwork).

/// Когда считать, что связь вернулась. В лифте и метро она мигает — ждём, пока продержится.
struct ConnectionWatch: Equatable {
    /// Сколько секунд связь должна продержаться.
    static let settle = 2.0

    /// До первого ответа iOS считаем, что связь есть: полоска при запуске не мигает.
    private(set) var online = true
    private var ticket = 0

    /// iOS сказала, есть ли связь. Появилась — номер ожидания: через `settle` секунд спросить `isBack`; иначе nil.
    mutating func change(to up: Bool) -> Int? {
        guard up != online else { return nil }
        online = up
        ticket += 1
        return up ? ticket : nil
    }

    /// Связь держится с того самого возвращения — пора обновлять. На каждый обрыв — один раз.
    mutating func isBack(_ waiting: Int) -> Bool {
        guard online, waiting == ticket else { return false }
        ticket += 1
        return true
    }
}

#if canImport(Network)
@MainActor final class AppNetwork: ObservableObject {
    static let shared = AppNetwork()

    @Published private(set) var online = true
    private var watch = ConnectionWatch()
    private var works: [String: @MainActor () async -> Void] = [:]
    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let up = path.status == .satisfied
            // Очередью, а не задачами: «пропала — появилась» придут в том же порядке.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.changed(up) } }
        }
        monitor.start(queue: DispatchQueue(label: "app.network", qos: .utility))
    }

    /// Что сделать, когда связь вернётся. Под каждым `key` — одно дело: новая запись заменяет прежнюю.
    /// Уже занятые имена: "prices", "ai", "credits", "estimates", "objects", "account" (AppStore).
    func whenBack(_ key: String, _ work: @escaping @MainActor () async -> Void) { works[key] = work }

    private func changed(_ up: Bool) {
        let ticket = watch.change(to: up)
        if online != watch.online { online = watch.online }
        guard let ticket else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(ConnectionWatch.settle))
            guard let self, self.watch.isBack(ticket) else { return }
            for work in self.works.values { Task { await work() } }
        }
    }
}
#endif
