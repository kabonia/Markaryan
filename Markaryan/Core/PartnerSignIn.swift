import AuthenticationServices
import CryptoKit
import UIKit

/// Вход кнопкой Apple или Google. Окно рисует система, приложение получает подписанный ответ и отдаёт его серверу: проверяет он.
@MainActor final class PartnerSignIn: NSObject {
    static let shared = PartnerSignIn()

    struct Answer: Sendable {
        let kind: LoginKind
        /// Подписанный токен: кто вошёл.
        let token: String
        /// Отпечаток этого числа — внутри токена: чужой токен не подставить.
        let nonce: String
        /// Apple называет имя один раз, при первом входе; Google — внутри токена.
        var name = ""
        /// Одноразовый код Apple: по нему сервер сможет отозвать вход, когда аккаунт удалят.
        var code: String?
    }

    /// Человек сам закрыл окно — это не ошибка.
    struct Closed: Error {}

    private var waiting: CheckedContinuation<ASAuthorizationAppleIDCredential, Error>?
    private var controller: ASAuthorizationController?
    private var reading: CheckedContinuation<URL, Error>?
    private var session: ASWebAuthenticationSession?

    func apple() async throws -> Answer {
        guard waiting == nil else { throw Closed() }
        let nonce = LoginSecret.random()
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = [.fullName, .email]
        request.nonce = Self.mark(nonce)
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        self.controller = controller
        defer { self.controller = nil }
        let person = try await withCheckedThrowingContinuation { (next: CheckedContinuation<ASAuthorizationAppleIDCredential, Error>) in
            waiting = next
            controller.performRequests()
        }
        guard let token = person.identityToken.flatMap({ String(data: $0, encoding: .utf8) }) else { throw Self.silent("Apple") }
        return Answer(kind: .apple, token: token, nonce: nonce, name: person.fullName?.givenName ?? "",
                      code: person.authorizationCode.flatMap { String(data: $0, encoding: .utf8) })
    }

    /// `client` — номер приложения в Google, его называет сервер.
    func google(_ client: String) async throws -> Answer {
        let nonce = LoginSecret.random()
        let ask = GoogleSignIn(client: client, verifier: LoginSecret.random(48), nonce: Self.mark(nonce), state: LoginSecret.random(16))
        guard let page = ask.page(challenge: LoginSecret.text(Data(SHA256.hash(data: Data(ask.verifier.utf8))))) else { throw Self.silent("Google") }
        let answer = try await open(page, scheme: ask.scheme)
        guard let code = ask.code(from: answer) else { throw Closed() }
        var request = URLRequest(url: GoogleSignIn.exchange, timeoutInterval: 25)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = ask.body(code: code)
        struct Reply: Decodable { let id_token: String }
        guard let (data, _) = try? await URLSession.shared.data(for: request) else {
            throw LoginRefusal(text: "Нет связи с сервером. Проверьте интернет и повторите.".tr)
        }
        guard let token = (try? JSONDecoder().decode(Reply.self, from: data))?.id_token else { throw Self.silent("Google") }
        return Answer(kind: .google, token: token, nonce: nonce)
    }

    private func open(_ page: URL, scheme: String) async throws -> URL {
        guard reading == nil else { throw Closed() }
        defer { session = nil }
        return try await withCheckedThrowingContinuation { (next: CheckedContinuation<URL, Error>) in
            reading = next
            let session = ASWebAuthenticationSession(url: page, callbackURLScheme: scheme) { answer, _ in
                Task { @MainActor in self.read(answer.map { .success($0) } ?? .failure(Closed())) }
            }
            session.presentationContextProvider = self
            self.session = session
            if !session.start() { read(.failure(Self.silent("Google"))) }
        }
    }

    /// Окно, которое не открылось, может ответить ещё раз: отвечаем один.
    private func read(_ answer: Result<URL, Error>) {
        reading?.resume(with: answer)
        reading = nil
    }

    private static func mark(_ nonce: String) -> String { SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined() }

    private static func silent(_ name: String) -> LoginRefusal {
        LoginRefusal(text: String(format: "%@ не ответил. Попробуйте ещё раз или войдите другим способом.".tr, name))
    }

    private var window: ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first ?? ASPresentationAnchor()
    }
}

extension PartnerSignIn: ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor { window }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { window }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        let person = authorization.credential as? ASAuthorizationAppleIDCredential
        waiting?.resume(with: person.map { .success($0) } ?? .failure(Self.silent("Apple")))
        waiting = nil
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        // «Отменить» и «на iPhone не вошли в аккаунт Apple» — система уже всё показала сама.
        let code = (error as? ASAuthorizationError)?.code
        waiting?.resume(throwing: code == .canceled || code == .unknown ? Closed() : Self.silent("Apple"))
        waiting = nil
    }
}
