import Foundation
import Speech
import UniformTypeIdentifiers

// MARK: - Голосовое сообщение словами
// Файл из «Файлов» или мессенджера → текст. Распознаёт iPhone (Speech): если умеет без сети — запись никуда не уходит.

enum AudioWords {
    enum Problem: Error { case denied, empty, format }

    static func reads(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ["m4a", "mp3", "wav", "aac", "caf", "aiff", "ogg", "oga", "opus"].contains(ext) || UTType(filenameExtension: ext)?.conforms(to: .audio) == true
    }

    static func read(_ url: URL) async throws -> String {
        // Голосовые Telegram (.ogg) iPhone не открывает: честная ошибка, а не пустое задание.
        guard !["ogg", "oga", "opus"].contains(url.pathExtension.lowercased()) else { throw Problem.format }
        let allowed = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0 == .authorized) }
        }
        let locale = await Locale(identifier: HumanVoice.speechLocale(HumanVoice.languageCode))
        guard allowed, let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable || recognizer.supportsOnDeviceRecognition else { throw Problem.denied }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        let once = Once()
        let words = try await withCheckedThrowingContinuation { (done: CheckedContinuation<String, Error>) in
            _ = recognizer.recognitionTask(with: request) { result, error in
                if let error { once.run { done.resume(throwing: error) } } else if let result, result.isFinal { once.run { done.resume(returning: result.bestTranscription.formattedString) } }
            }
        }
        let clean = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw Problem.empty }
        return clean
    }

    /// Система зовёт ответ несколько раз; продолжить можно только однажды.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func run(_ work: () -> Void) {
            lock.lock()
            defer { lock.unlock() }
            guard !done else { return }
            done = true
            work()
        }
    }
}
