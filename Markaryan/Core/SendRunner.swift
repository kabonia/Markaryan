import Foundation

// MARK: - Сборка: что готовится и сколько осталось

/// Ход сборки файлов: «Готовим чертежи… · 1 из 3».
struct SendProgress: Equatable {
    let steps: [SendFormat]
    /// Сколько файлов уже готово.
    var done = 0

    var current: SendFormat? { steps.indices.contains(done) ? steps[done] : nil }
    /// Доля для полосы: 0…1.
    var fraction: Double { steps.isEmpty ? 1 : Double(min(done, steps.count)) / Double(steps.count) }

    /// Уже переведено; всё готово — nil.
    var title: String? {
        guard let current else { return nil }
        let text = ScreenText.tr(current.working)
        return steps.count > 1 ? text + " · " + ScreenText.fill("%@ из %@", String(done + 1), String(steps.count)) : text
    }
}

enum SendRunner {
    /// Что получилось: файлы по порядку и то, что собрать не вышло.
    struct Result<File> {
        var files: [File] = []
        var failed: [(format: SendFormat, error: Error)] = []
    }

    /// Собирает файлы по одному. Лист закрыли (задачу отменили) — следующий файл не начинается, а готовые никуда не уходят:
    /// бросает `CancellationError`. Один файл не собрался — остальные собираются дальше.
    static func run<File>(_ formats: Set<SendFormat>, onStep: (SendProgress) async -> Void, make: (SendFormat) async throws -> [File]) async throws -> Result<File> {
        var progress = SendProgress(steps: SendFormat.allCases.filter(formats.contains))
        var result = Result<File>()
        for format in progress.steps {
            try Task.checkCancellation()
            await onStep(progress)
            do {
                result.files += try await make(format)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                result.failed.append((format, error))
            }
            progress.done += 1
        }
        try Task.checkCancellation()
        await onStep(progress)
        return result
    }

    /// Чертежи квартиры и отдельных комнат — каждые своим файлом. Где листов для этого мастера нет, нет и файла; нет
    /// нигде — ошибка со словами, что сделать.
    static func parts<File>(_ makes: [() async throws -> File]) async throws -> [File] {
        var files: [File] = []
        var empty: DrawingEmptySet?
        for make in makes {
            do { files.append(try await make()) } catch let error as DrawingEmptySet { empty = error }
        }
        if files.isEmpty, let empty { throw empty }
        return files
    }

    /// Тяжёлая работа вне главного потока, которая останавливается вместе с листом: отменили задачу экрана — отменилась
    /// и она (обычный `Task.detached` про отмену не узнаёт и досчитывает до конца).
    static func background<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        let task = Task.detached(priority: .userInitiated, operation: work)
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
}
