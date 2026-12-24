import SwiftUI

// MARK: - «Данные и аккаунт»: согласие на ИИ, кто видит объект, что где хранится, «Выгрузить всё», удаление
// Что где лежит и сколько — Core/DataFacts.swift, архив — Core/AccountArchive.swift и AccountData.swift, сервер —
// Core/ServerAccount.swift.

struct MaketDataAccountView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var consent = AIConsent.shared
    @ObservedObject private var access = ObjectAccessCenter.shared
    @ObservedObject private var server = ServerAccountCenter.shared
    @StateObject private var export = AccountExport()
    @State private var size: Int64 = 0
    @State private var askAccount = false
    @State private var erasing = false
    @State private var serverLeft = false
    @State private var deleted = false

    private var object: UUID { store.activeProjectID ?? AppStore.looseWorkID }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketActionGroup {
                    PlaceRow(.aiConsent, "hand.raised.fill", "Согласие на ИИ", consent.isGranted ? "дано" : "не дано")
                    PlaceRow(.whoSees, "eye.fill", "Кто видит объект", access.summary(object))
                    NavigationLink { DataFactsView() } label: {
                        MaketActionRowLabel(symbol: "lock.fill", title: "Как хранятся данные", detail: "что на iPhone, что на сервере и сколько", clip: "shield")
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                }
                .task(id: store.activeProjectID) { await access.freshen(object, store: store) }
                MaketActionGroup { PlaceRow(.space, "internaldrive", "Место на iPhone", "чем занято и что можно убрать", last: true) }
                AccountExportCard(export: export, size: size)
                documents
                notes
                deletion
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .readableWidth(720)
        }
        .screenBackground()
        .pageTitle(Text("Данные и аккаунт"))
        .helperScreen("Данные и аккаунт")
        .holdsScreen(export.working || erasing || server.state == .deleting)
        .task { size = await Task.detached(priority: .utility) { AccountData.size() }.value }
        .confirmationDialog("Удалить аккаунт?", isPresented: $askAccount, titleVisibility: .visible) {
            if export.archive == nil {
                Button("Сначала выгрузить всё") { export.start(store) }
            }
            Button("Удалить всё", role: .destructive) { deleteAccount() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Удалятся объекты, фото, сметы, кредиты и настройки — на этом iPhone и на сервере. Общие объекты закроются, ссылки перестанут открываться. Вернуть будет нельзя. Подписку отменяют в настройках App Store.")
        }
        .alert("На сервере остались данные", isPresented: $serverLeft) {
            Button("Повторить") { deleteAccount() }
            Button("Удалить только с iPhone", role: .destructive) { wipePhone() }
            Button("Отмена", role: .cancel) { server.reset() }
        } message: {
            Text(verbatim: problem)
        }
        .alert("Аккаунт удалён", isPresented: $deleted) {
            Button("Закрыть приложение", role: .destructive) { exit(0) }
        } message: {
            Text("Данные сотрутся при следующем запуске — приложение откроется как новое.")
        }
    }

    private var documents: some View {
        MaketActionGroup {
            if let privacy = BillingView.privacyURL {
                Link(destination: privacy) { MaketActionRowLabel(symbol: "doc.text", title: "Политика конфиденциальности", separator: true) }
            }
            Link(destination: BillingView.termsURL) { MaketActionRowLabel(symbol: "doc.text", title: "Условия использования") }
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Объекты и файлы хранятся на этом iPhone и переезжают с его копией iCloud.")
            Text("Фото уходят в ИИ только для вашей задачи — с ценой до запуска.")
        }
        .font(.subheadline).foregroundStyle(Theme.muted)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 2)
    }

    // MARK: Удаление

    private var deletion: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Удалить").padding(.top, 6)
            MaketActionGroup {
                NavigationLink { ServerEraseView() } label: {
                    MaketActionRowLabel(symbol: "externaldrive.badge.xmark", title: "Удалить с сервера", detail: "объекты на iPhone останутся", destructive: true, separator: true)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                MaketActionRow(symbol: "trash", title: "Удалить аккаунт", detail: erasing ? "Удаляем с сервера…" : "всё — с iPhone и с сервера",
                               enabled: !erasing && !export.working, destructive: true, chevron: false) { askAccount = true }
            }
        }
    }

    private var problem: String {
        if case .failed(let text) = server.state { return text }
        return "Сервер не ответил.".tr
    }

    private func deleteAccount() {
        // Общие объекты и ссылки: закроются сейчас или при следующем запуске, даже если данные уже стёрты.
        ObjectSync.farewell(store)
        erasing = true
        Task {
            let done = await server.erase()
            erasing = false
            if done { wipePhone() } else { serverLeft = true }
        }
    }

    private func wipePhone() {
        AccountData.scheduleWipe()
        deleted = true
    }
}

// MARK: - «Выгрузить всё»

/// Сборка архива: ход, «Отменить», готовый файл и чего в нём нет.
@MainActor final class AccountExport: ObservableObject {
    @Published private(set) var working = false
    @Published private(set) var progress = 0.0
    @Published private(set) var archive: URL?
    /// Чего нет в архиве: человек должен прочитать это до «Удалить».
    @Published private(set) var warning: String?
    @Published private(set) var trouble: String?
    private var task: Task<Void, Never>?

    func start(_ store: AppStore) {
        guard !working else { return }
        working = true
        progress = 0
        archive = nil
        warning = nil
        trouble = nil
        task = Task {
            do {
                let made = try await AccountData.archive(store) { [weak self] part in self?.progress = part }
                archive = made.url
                warning = made.warning
                made.warning == nil ? Haptics.success() : Haptics.warning()
            } catch is CancellationError {
                // Отменил сам человек.
            } catch {
                trouble = "Не удалось собрать архив: ".tr + error.localizedDescription
                Haptics.warning()
            }
            working = false
        }
    }

    func cancel() { task?.cancel() }
}

private struct AccountExportCard: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var export: AccountExport
    let size: Int64

    private var space: String { size > 0 ? ByteCountFormatter.string(fromByteCount: size, countStyle: .file) : "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Выгрузить всё", note: space.isEmpty ? nil : String(format: "занято %@".tr, space), inCard: true)
            ForEach(AccountArchive.Fate.allCases, id: \.self) { fate in fateRow(fate) }
            if let warning = export.warning {
                Label { Text(verbatim: warning).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                    .font(.body.weight(.semibold)).foregroundStyle(Theme.warning)
            }
            if let trouble = export.trouble {
                Text(verbatim: trouble).font(.body.weight(.semibold)).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            }
            action
        }
        .padding(16).softCard(radius: 22)
    }

    private func fateRow(_ fate: AccountArchive.Fate) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(fate.title.tr).font(.headline).foregroundStyle(Theme.ink)
            ForEach(fate.lines(prices: WorksPriceCSV.own() != nil), id: \.self) { line in
                Text(verbatim: line).font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var action: some View {
        if export.working {
            VStack(alignment: .leading, spacing: 8) {
                Text("Собираем архив…").font(.headline).foregroundStyle(Theme.ink)
                MaketRuler(progress: export.progress)
                MaketButton(title: "Отменить", icon: nil, primary: false, fill: true) { export.cancel() }
            }
        } else if let archive = export.archive {
            ShareLink(item: archive) { MaketButtonFace(title: "Отправить архив", icon: "square.and.arrow.up") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            MaketLink("Собрать заново", chevron: false) { export.start(store) }
        } else {
            MaketButton(title: "Собрать архив", icon: "arrow.down.doc", primary: false, fill: true) { export.start(store) }
        }
    }
}

// MARK: - «Удалить с сервера»

struct ServerEraseView: View {
    @ObservedObject private var server = ServerAccountCenter.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @State private var confirm = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) { content }
                .padding(.horizontal, 20).padding(.vertical, 16)
                .readableWidth(720)
        }
        .screenBackground()
        .pageTitle(Text("Удалить с сервера"))
        .helperScreen("Удалить с сервера")
        .task { await server.look() }
        .onDisappear { server.reset() }
        .confirmationDialog("Удалить с сервера?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { erase() }
            Button("Отмена", role: .cancel) {}
        } message: {
            if case .ready(let account) = server.state { Text(verbatim: account.question) }
        }
    }

    @ViewBuilder private var content: some View {
        switch server.state {
        case .idle, .loading:
            SkeletonBlock(height: 180, radius: Theme.Radius.card).accessibilityLabel(Text("Загрузка"))
        case .deleting:
            VStack(spacing: 12) {
                ProgressView()
                Text("Удаляем с сервера…").font(.headline).foregroundStyle(Theme.ink)
            }
            .frame(maxWidth: .infinity).padding(24).softCard()
        case .deleted:
            MaketEmptyState(symbol: "checkmark.circle.fill", title: "С сервера удалено", text: "Объекты и файлы на этом iPhone остались.",
                            button: "Готово", icon: "checkmark") { dismiss() }
        case .failed(let text):
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: text).font(.headline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                MaketButtonRow {
                    MaketButton(title: "Повторить", icon: "arrow.clockwise") { Task { await server.look() } }
                    MaketButton(title: "Написать оператору", icon: nil, primary: false) { open(.support) }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        case .ready(let account):
            if account.isEmpty {
                MaketEmptyState(symbol: "externaldrive", title: "На сервере ничего вашего", text: "Удалять нечего.", button: "Понятно", icon: "checkmark") { dismiss() }
            } else {
                stored(account)
            }
        }
    }

    @ViewBuilder private func stored(_ account: ServerAccount) -> some View {
        list("Удалится", account.stored.map(\.line) + credits(account))
        list("Останется", (account.kept ?? []).map(\.line))
        Button { confirm = true } label: { MaketButtonFace(title: "Удалить с сервера", icon: "trash", kind: .danger) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private func credits(_ account: ServerAccount) -> [String] {
        guard let n = account.credits, n > 0 else { return [] }
        return ["Кредиты на балансе".tr + " · " + String(n)]
    }

    @ViewBuilder private func list(_ title: String, _ lines: [String]) -> some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title, inCard: true)
                ForEach(lines, id: \.self) { line in
                    Text(verbatim: line).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        }
    }

    private func erase() {
        Task {
            guard await server.erase() else { return }
            Haptics.success()
            await BillingCenter.shared.refreshBalance()
        }
    }
}

// MARK: - «Как хранятся данные»

/// Одна страница для «Данные и аккаунт» и «О приложении» — из таблицы `DataFacts`.
struct DataFactsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(DataFacts.Home.allCases, id: \.self) { home in
                    SectionHeader(home.title).padding(.top, 4)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(DataFacts.facts(home)) { fact in row(fact, last: fact.id == DataFacts.facts(home).last?.id) }
                    }
                    .padding(.horizontal, 14).softCard(radius: 22)
                }
                MaketActionGroup { PlaceRow(.whoSees, "eye.fill", "Кому видно", "люди и ссылки, закрыть доступ", clip: "team", last: true) }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Город нужен для цен: выбираете сами или разрешаете определить. Точное место не сохраняем.")
                    Text("Камера — для скана, рулетки и съёмки. Фото уходит в ИИ только после нажатия кнопки.")
                    Text("Технические события — какие экраны открывают и где ошибки — помогают исправлять приложение. Личных данных в них нет.")
                }
                .font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .readableWidth(720)
        }
        .screenBackground()
        .pageTitle(Text("Как хранятся данные"))
        .helperScreen("Как хранятся данные")
    }

    private func row(_ fact: DataFacts.Fact, last: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            GradientIconTile(fact.symbol, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(fact.title.tr).font(.headline).foregroundStyle(Theme.ink)
                if !fact.line.isEmpty { Text(verbatim: fact.line).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkSecondary) }
                Text(fact.note.tr.held).font(.subheadline).foregroundStyle(Theme.muted).wholeWords(fact.note.tr)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
        .accessibilityElement(children: .combine)
    }
}
