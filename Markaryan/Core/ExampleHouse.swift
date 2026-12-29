import SwiftUI

// MARK: - Пример «Дом в соснах»
// Пример — не объект: он не лежит среди своих, ничего своего не меняет и кредитов не тратит. Функция открывается на отдельном хранилище
// в памяти (`AppStore(example:)`), его фото — во временной папке, готовые ответы — под своими номерами. Вышли — всё стёрто.
// Чем он наполнен — ExampleData.swift, как выглядит — Views/ExampleStage.swift.

@MainActor final class ExampleHouse: ObservableObject {
    static let shared = ExampleHouse()

    struct Run: Identifiable {
        let id = UUID()
        let card: LiveCard
        let store: AppStore
        let root: PlacePage
    }

    /// Открытая функция примера; nil — человек у себя.
    @Published private(set) var run: Run?
    private var opening = false

    var isOn: Bool { run != nil }

    /// Функция на примере: показ во весь экран или её экран с готовыми данными.
    func open(_ card: LiveCard) {
        guard !ExampleWay.shows(card.place) else { return AppNavigator.shared.show(example: card.place) }
        guard run == nil, !opening else { return }
        opening = true
        Task {
            await Self.fill()
            let store = AppStore(example: ExampleData.workspace(), region: UserRegion(city: "Москва", region: "Москва", source: .manual))
            run = Run(card: card, store: store, root: PlacePage(ExampleWay.start(card.place)))
            opening = false
        }
    }

    /// Переход внутри примера: страница на его данных — дальше по цепочке, показ — вместо неё, остальное — «у себя».
    /// false — пример закрыт, решает навигатор.
    func step(_ wanted: AppPlace, from page: PlacePage?) -> Bool {
        guard let run else { return false }
        let place = wanted.resolved(room: ExampleData.living)
        if ExampleWay.shows(place) {
            AppNavigator.shared.show(example: place)
        } else if ExampleWay.opens(place), AppNavigator.exists(place, in: run.store) {
            (page ?? run.root.top).open(place)
        } else {
            ask(place)
        }
        return true
    }

    /// Прыжок, пока открыт пример: его страница — шаг внутри, своё у человека (готовая смета, снятая комната) — выйти и открыть там.
    func jump(_ wanted: AppPlace) -> Bool {
        guard let run else { return false }
        let place = wanted.resolved(room: ExampleData.living)
        if ExampleWay.shows(place) || ExampleWay.opens(place) && AppNavigator.exists(place, in: run.store) { return step(place, from: nil) }
        leave()
        return false
    }

    /// Чему в примере нужны свой дом, камера или сервер: что это, сколько стоит и «Сделать у себя».
    func ask(_ place: AppPlace) {
        Haptics.tap()
        AppNavigator.shared.lay(ExampleAsk(place: place), detents: [.medium(), .large()])
    }

    /// Запуск ИИ с экрана примера: true — не запускаем, вместо него `ask`.
    func stops(_ work: AIWork) -> Bool {
        guard let run else { return false }
        ask(AppCatalog.all.first { $0.work == work }?.spot ?? run.card.place)
        return true
    }

    /// «Сделать у себя»: выйти из примера и открыть функцию.
    func own(_ place: AppPlace) {
        leave()
        AppNavigator.shared.open(place == .scanRoom ? AppPlace(FirstRun.advised(.this)) : place)
    }

    func leave() {
        guard run != nil else { return }
        run = nil
        Task.detached(priority: .utility) { Self.sweep() }
    }

    // MARK: Временное

    nonisolated static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Example", isDirectory: true)

    /// Снимки сборки — в папку примера: экраны берут их так же, как свои фото.
    nonisolated private static func fill() async {
        await Task.detached(priority: .userInitiated) {
            sweep()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for name in ExampleData.pictures {
                let picture = UIImage(named: name) ?? DemoRenders.image(name)
                try? picture?.jpegData(compressionQuality: 0.85)?.write(to: folder.appendingPathComponent(ExampleData.file(name)))
            }
        }.value
    }

    /// Стереть всё, что оставил пример. И при запуске: приложение могли закрыть, не выходя из него.
    nonisolated static func sweep() {
        try? FileManager.default.removeItem(at: folder)
        ShoppingListStore().delete(ExampleData.id.uuidString)
        SavedResults.erase(.quote, ExampleData.quote)
        SavedResults.erase(.count, ExampleData.count)
        SavedResults.erase(.sizes, ExampleData.sizes)
        try? FileManager.default.removeItem(at: PhotoScanStoreFiles.folder(PhotoScanStoreFiles.sample))
        // Что экраны запомнили о комнатах примера: открытая вкладка, отметки, свои варианты.
        let own = Set(DemoVilla.rooms().map(\.id.uuidString) + [ExampleData.id.uuidString])
        for key in UserDefaults.standard.dictionaryRepresentation().keys where own.contains(where: key.contains) { UserDefaults.standard.removeObject(forKey: key) }
    }
}
