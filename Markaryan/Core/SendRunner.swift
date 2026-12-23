import Foundation

// MARK: - Сборка: что готовится и сколько осталось

/// Один шаг: файл или ссылка. Прогулка из видов 3D собирается не секунду — у неё тот же ход и та же «Остановить».
enum SendStep: Hashable {
    case file(SendFormat), link(SendLink)

    /// Ключи каталога строк.
    var title: String {
        switch self {
        case .file(let format): return format.title
        case .link(let link): return link.title
        }
    }

    var working: String {
        switch self {
        case .file(let format): return format.working
        case .link(let link): return link.working
        }
    }
}

/// Ход сборки: «Готовим чертежи… · 1 из 3», потом «Готовим прогулку… · 3 из 3».
struct SendProgress: Equatable {
    let steps: [SendStep]
    /// Сколько уже готово.
    var done = 0

    init(steps: [SendStep], done: Int = 0) {
        self.steps = steps
        self.done = done
    }

    /// Сначала файлы, потом ссылки — в этом порядке и собираем.
    init(_ formats: Set<SendFormat>, links: Set<SendLink>) {
        steps = SendFormat.allCases.filter(formats.contains).map(SendStep.file) + SendLink.allCases.filter(links.contains).map(SendStep.link)
    }

    var current: SendStep? { steps.indices.contains(done) ? steps[done] : nil }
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
    /// Что получилось: файлы по порядку, ссылки и то, что собрать не вышло.
    struct Result<File> {
        var files: [File] = []
        var links: [SendLink: URL] = [:]
        var failed: [(step: SendStep, error: Error)] = []
    }

    /// Собирает по одному: сначала файлы, потом ссылки. Лист закрыли или нажали «Остановить» (задачу отменили) — следующий
    /// шаг не начинается, а готовое никуда не уходит: бросает `CancellationError`. Одно не собралось — остальное собирается дальше.
    static func run<File>(_ formats: Set<SendFormat>, links: Set<SendLink> = [], onStep: (SendProgress) async -> Void,
                          make: (SendFormat) async throws -> [File], link: (SendLink) async throws -> URL) async throws -> Result<File> {
        var progress = SendProgress(formats, links: links)
        var result = Result<File>()
        for step in progress.steps {
            try Task.checkCancellation()
            await onStep(progress)
            do {
                switch step {
                case .file(let format): result.files += try await make(format)
                case .link(let kind): result.links[kind] = try await link(kind)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                result.failed.append((step, error))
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
