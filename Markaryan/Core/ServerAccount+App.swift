import Foundation

@MainActor
final class ServerAccountCenter: ObservableObject {
    static let shared = ServerAccountCenter()

    enum State: Equatable { case idle, loading, ready(ServerAccount), failed(String), deleting, deleted }
    @Published private(set) var state: State = .idle

    var busy: Bool { state == .loading || state == .deleting }

    /// Что сервер хранит об этой установке.
    func look() async {
        guard !busy else { return }
        state = .loading
        do { state = .ready(try await ask("v1/account/data", confirm: false)) } catch { state = .failed(Self.text(error)) }
    }

    /// Удалить всё с сервера. false — не вышло: данные на месте, причина в `state`.
    @discardableResult
    func erase() async -> Bool {
        guard state != .deleting else { return false }
        state = .deleting
        do {
            _ = try await ask("v1/account/delete", confirm: true)
            LastBalance.forget()
            state = .deleted
            return true
        } catch {
            state = .failed(Self.text(error))
            return false
        }
    }

    func reset() { if !busy { state = .idle } }

    private func ask(_ path: String, confirm: Bool) async throws -> ServerAccount {
        guard let base = AIServerConfig.marketURL else { throw ClaudeError.api("Нет связи с сервером приложения.".tr) }
        var request = AIServerConfig.request(base, path, timeout: confirm ? 90 : 25)
        if confirm {
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: ["confirm": true])
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // Сервер старше этой сборки: удалить может оператор.
        if status == 404 { throw ClaudeError.api("Удалить отсюда пока нельзя. Напишите оператору — удалит он.".tr) }
        guard (200...299).contains(status) else { throw ClaudeError.api(AIErrorText.server(data, status: status)) }
        return try JSONDecoder().decode(ServerAccount.self, from: data)
    }

    private static func text(_ error: Error) -> String {
        error is URLError ? "Нет связи с сервером. Проверьте интернет и повторите.".tr : error.localizedDescription
    }
}
