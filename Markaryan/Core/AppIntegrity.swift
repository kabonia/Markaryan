import Foundation
import DeviceCheck
import CryptoKit

// MARK: - Подлинность приложения (App Attest)
// Ключ живёт в Secure Enclave этого iPhone; Apple подтверждает серверу, что ключ создан нашим приложением
// на настоящем устройстве. Сервер выдаёт сессию на 7 дней — она уходит заголовком X-App-Session с запросами к ИИ.
// Так чужой скрипт с токеном из приложения не может тратить баланс ИИ. Всё тихо, в фоне; не вышло — приложение
// работает как раньше (сервер в мягком режиме пускает и без сессии).

enum AppIntegrity {
    private static let keyAccount = "app-attest-key"
    private static let sessionAccount = "app-attest-session"
    private static let expiryKey = "appAttest.expires"
    @MainActor private static var refreshing = false
    private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// После удаления аккаунта: ключ и сессия старой установки больше не нужны — при следующей проверке будет новый ключ.
    static func forget() {
        KeychainStore.delete(keyAccount)
        KeychainStore.delete(sessionAccount)
        UserDefaults.standard.removeObject(forKey: expiryKey)
    }

    /// Действующая сессия для заголовка запросов.
    static var session: String? {
        guard UserDefaults.standard.double(forKey: expiryKey) > Date().timeIntervalSince1970 else { return nil }
        return KeychainStore.read(sessionAccount)
    }

    /// Сервер не принял сессию (401 с `attest`): забыть её срок и получить новую. true — новая есть, запрос можно повторить.
    @MainActor static func renew() async -> Bool {
        guard !refreshing else { return false }
        UserDefaults.standard.removeObject(forKey: expiryKey)
        await refreshIfNeeded()
        return session != nil
    }

    /// Получить или продлить сессию, если её нет или осталось меньше суток.
    @MainActor static func refreshIfNeeded() async {
        guard !refreshing, let base = AIServerConfig.baseURL, DCAppAttestService.shared.isSupported else { return }
        if UserDefaults.standard.double(forKey: expiryKey) - Date().timeIntervalSince1970 > 86_400 { return }
        refreshing = true
        defer { refreshing = false }
        do {
            if let key = KeychainStore.read(keyAccount), try await prove(key, base: base) {
                // С новой сессией сервер может подарить кредиты (за установку, разработчикам) — обновить баланс.
                await BillingCenter.shared.refresh()
                return
            }
            try await attestNewKey(base: base)
            await BillingCenter.shared.refresh()
        } catch {
            // Тихо: следующая попытка — при следующем открытии приложения.
        }
    }

    /// Подтвердить уже аттестованный ключ подписью. false — ключа больше нет (нужен новый).
    private static func prove(_ key: String, base: URL) async throws -> Bool {
        let challenge = try await fetchChallenge(base)
        let assertion: Data
        do {
            assertion = try await DCAppAttestService.shared.generateAssertion(key, clientDataHash: hash(challenge))
        } catch {
            KeychainStore.delete(keyAccount)
            return false
        }
        let (json, status) = try await post(base, "v1/ai/attest/assert", ["keyId": key, "assertion": assertion.base64EncodedString()])
        if status == 409 { KeychainStore.delete(keyAccount); return false }
        guard status == 200 else { throw URLError(.badServerResponse) }
        save(json)
        return true
    }

    private static func attestNewKey(base: URL) async throws {
        let service = DCAppAttestService.shared
        let key = try await service.generateKey()
        let challenge = try await fetchChallenge(base)
        let attestation = try await service.attestKey(key, clientDataHash: hash(challenge))
        let (json, status) = try await post(base, "v1/ai/attest", ["keyId": key, "attestation": attestation.base64EncodedString()])
        guard status == 200 else { throw URLError(.badServerResponse) }
        KeychainStore.save(key, account: keyAccount)
        save(json)
    }

    private static func hash(_ challenge: String) -> Data {
        Data(SHA256.hash(data: Data(base64Encoded: challenge) ?? Data()))
    }

    private static func fetchChallenge(_ base: URL) async throws -> String {
        let (json, status) = try await post(base, "v1/ai/attest/challenge", [:])
        guard status == 200, let value = json["challenge"] as? String else { throw URLError(.badServerResponse) }
        return value
    }

    private static func post(_ base: URL, _ path: String, _ body: [String: Any]) async throws -> ([String: Any], Int) {
        var request = AIServerConfig.request(base, path, method: "POST", timeout: 30)
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        return (json, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private static func save(_ json: [String: Any]) {
        guard let token = json["session"] as? String, let expires = json["expiresAt"] as? String,
              let date = fractional.date(from: expires) ?? ISO8601DateFormatter().date(from: expires) else { return }
        KeychainStore.save(token, account: sessionAccount)
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: expiryKey)
    }
}

