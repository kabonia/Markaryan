import SwiftUI

/// «Видеоролик»: два способа и готовые. «Видеоролик прогулки» рисует ИИ за кредиты, «Видео для заказчика» собирает сам iPhone.
struct MoviePage: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var example = false
    @State private var ready: [MyFiles.Item] = []

    /// Есть своя комната с дизайном — снимать есть что.
    private var own: Bool { !HomeLiveWalk.usesDemo(store) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                walkCard
                clientCard
                if !ready.isEmpty {
                    SectionHeader("Готовые ролики").padding(.top, 8)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                        ForEach(ready.prefix(6)) { item in
                            Button { Haptics.tap(); play(item) } label: { MyFileThumb(item: item) }.buttonStyle(PressScaleStyle(scale: 0.97))
                        }
                    }
                    MaketActionGroup { PlaceRow(.file("videos"), "folder", "Все ролики", "смотреть, сохранить, отправить, удалить", last: true) }
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Видеоролик")
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Видеоролик")
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: MyFiles.changed)) { _ in reload() }
        .fullScreenCover(isPresented: $example) { DemoFilm() }
    }

    private func reload() { ready = MyFiles.items().filter(\.isVideo).sorted { $0.date > $1.date } }

    /// Коснулись ролика — он и открывается, а не полка со всеми.
    private func play(_ item: MyFiles.Item) {
        let key = MyFileKey.make(section: item.section.rawValue, name: item.url.lastPathComponent)
        open(.file(FileEntry.id(.myFile, key)))
    }

    private var walkCard: some View {
        card("demo-apt-1", "Видеоролик прогулки", "Камера сама идёт по комнатам с вашим дизайном — как в кино.",
             own ? "Рисует ИИ, цена и срок — перед стартом" : "Сначала нужна комната с дизайном") {
            if own {
                Button { Haptics.tap(); film() } label: { MaketButtonFace(title: "Сделать видеоролик", icon: "film") }
            } else {
                Button { Haptics.tap(); open(.addRoom) } label: { MaketButtonFace(title: "Добавить комнату", icon: "plus") }
            }
            Button { Haptics.tap(); example = true } label: { MaketButtonFace(title: "Посмотреть пример", icon: "play.fill", kind: .second) }
        }
    }

    private var clientCard: some View {
        card("demo-apt-4", "Видео для заказчика", "Рендеры, прогулка и фото объекта — с голосом и субтитрами.", "Бесплатно · около минуты") {
            Button { Haptics.tap(); open(.clientVideo) } label: { MaketButtonFace(title: "Собрать ролик", icon: "play.rectangle", kind: .second) }
        }
    }

    private func card<Buttons: View>(_ picture: String, _ title: String, _ text: String, _ note: String, @ViewBuilder buttons: () -> Buttons) -> some View {
        let bar = buttons()
        return VStack(alignment: .leading, spacing: 10) {
            if let image = DemoRenders.image(picture) {
                Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }
                    .frame(height: 150).frame(maxWidth: .infinity).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                    .accessibilityHidden(true)
            }
            Text(title.tr).font(.cardTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            Text(text.tr).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Text(note.tr).captionStyle().fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) { bar }.buttonStyle(PressScaleStyle(scale: 0.98)).padding(.top, 2)
        }
        .padding(14).softCard()
    }

    /// Прогулка сразу предложит ролик: пример, цена, срок.
    private func film() {
        WalkthroughView.startCine = true
        AppNavigator.shared.walk = HomeLiveWalk.latest(store)
    }
}

/// Готовый пример видеоролика прогулки («Дом в соснах»).
struct DemoFilm: View {
    var body: some View {
        if let demo = DemoRenders.apartment {
            if let video = DemoCine.video("demo-walk") {
                CineWalkScreen(video: video, track: DemoCine.track("demo-walk"), map: demo.map, frames: demo.frames, title: "Пример видеоролика прогулки".tr)
            } else {
                PhotoTourScreen(frames: demo.frames, map: demo.map, title: "Пример: кадры прогулки".tr)
            }
        }
    }
}
