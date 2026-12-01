import UIKit

// MARK: - «Ссылка на 3D‑модель»: USDZ уходит на сервер приложения, получатель открывает ссылку в браузере —
// на iPhone и iPad модель встаёт в комнату (AR Quick Look), на компьютере — снимок и скачивание. Ссылка живёт 30 дней.

enum ModelShare {
    struct Answer: Decodable { let id: String; let url: String }

    static func upload(model file: URL, title: String, poster: UIImage?) async throws -> URL {
        guard let base = AIServerConfig.baseURL else { throw ClaudeError.api("Нет связи с сервером приложения.".tr) }
        var request = AIServerConfig.request(base, "v1/share/model", method: "PUT", timeout: 600, contentType: "model/vnd.usdz+zip")
        if let url = request.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.queryItems = [URLQueryItem(name: "title", value: String(title.prefix(120)))]
            request.url = parts.url
        }
        let (data, response) = try await URLSession.shared.upload(for: request, fromFile: file)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw ClaudeError.api(message ?? String(format: "Сервер ответил с кодом %lld.".tr, status))
        }
        let answer = try JSONDecoder().decode(Answer.self, from: data)
        if let poster, let jpeg = scaled(poster).jpegData(compressionQuality: 0.85) {
            var posterRequest = AIServerConfig.request(base, "v1/share/model/\(answer.id)/poster", method: "PUT", timeout: 60, contentType: "image/jpeg")
            posterRequest.httpBody = jpeg
            _ = try? await URLSession.shared.data(for: posterRequest)
        }
        guard let link = URL(string: answer.url.hasPrefix("http") ? answer.url : base.absoluteString.replacingOccurrences(of: "/$", with: "", options: .regularExpression) + answer.url) else {
            throw ClaudeError.badResponse
        }
        return link
    }

    /// Снимок не больше 1600 px — для страницы и превью в мессенджерах.
    private static func scaled(_ image: UIImage) -> UIImage {
        let side = max(image.size.width, image.size.height) * image.scale
        guard side > 1600 else { return image }
        let k = 1600 / side
        let size = CGSize(width: image.size.width * image.scale * k, height: image.size.height * image.scale * k)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}
