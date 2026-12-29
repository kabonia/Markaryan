import SwiftUI
import UIKit

// MARK: - «Исправлено ли»: ИИ сравнивает «было» и «стало»
// Мастер снял то же место — два снимка сравнивает ИИ. Сомнений нет — замечание закрывается само (и «Отменить» его вернёт);
// другое место или не понять — решает человек. Цена на кнопке, не вышло — кредиты возвращаются. Приложение закрыли — ответ запишет `PaidDelivery`.

struct RemarkFixCard: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var checks = RemarkFixer.shared
    let remark: Remark
    /// Запустили с этого экрана: ход видно и на кнопке. Вернулись позже — только карточка ожидания.
    @State private var started = false

    var body: some View {
        if remark.awaitsCheck, let id = remark.afterPhoto, let before = photo(remark.beforePhoto), let after = photo(id) {
            VStack(alignment: .leading, spacing: 12) {
                if let verdict = checks.verdicts[id] {
                    answer(verdict.title.tr, verdict.note, good: verdict.closes)
                } else if !remark.photoCheck.isEmpty {
                    answer("Проверка по фото".tr, remark.photoCheck, good: false)
                } else {
                    let since = checks.running[id]
                    Text("Исправлено?").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("ИИ сравнит два фото. Если всё исправлено, замечание закроется само.").captionStyle().fixedSize(horizontal: false, vertical: true)
                    if let since { AIWaitCard(.fixCheck, stage: "Сравниваем фото…", startedAt: since) }
                    if since == nil || started {
                        AIGateBox(.fixCheck, verb: "Сравнить фото", busyVerb: "Сравниваем фото…", place: AIPlace(title: remark.title, planID: remark.roomID, objectID: store.activeProjectID),
                                  secondary: true, asks: false) { _ in
                            started = true
                            defer { started = false }
                            try await checks.check(remark, before: before, after: after, store: store)
                        }
                    }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
            .onAppear { checks.shown = id }
            .onDisappear { if checks.shown == id { checks.shown = nil } }
        }
    }

    private func photo(_ id: UUID?) -> URL? {
        guard let id, let photo = store.projectPhotos.first(where: { $0.id == id }), let url = store.projectPhotoURL(photo),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private func answer(_ title: String, _ note: String, good: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: good ? "checkmark" : "eye").font(.subheadline.weight(.semibold)).foregroundStyle(good ? Theme.onAccent : Theme.ink)
                .frame(width: 32, height: 32).background(good ? Theme.fill : Theme.panelRaised, in: Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                if !note.isEmpty { Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted) }
                if !good { Text("Посмотрите сами: шторку на фото можно двигать.").font(.subheadline).foregroundStyle(Theme.muted) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Сравнение идёт, даже если с экрана ушли: ответ — в своё замечание, в каком бы объекте оно ни было.
@MainActor final class RemarkFixer: ObservableObject {
    static let shared = RemarkFixer()

    /// Что сравниваем и с какого времени — по снимку «стало»: новый снимок — новая проверка.
    @Published private(set) var running: [UUID: Date] = [:]
    @Published private(set) var verdicts: [UUID: FixVerdict] = [:]
    /// Снимок карточки на экране: итог видно на ней.
    var shown: UUID?

    func check(_ remark: Remark, before: URL, after: URL, store: AppStore) async throws {
        guard let object = store.activeProjectID, let photo = remark.afterPhoto else { return }
        running[photo] = Date()
        defer { running[photo] = nil }
        let verdict = try await compare(remark, before: before, after: after, owner: PaidOwner(object: object, plan: remark.roomID, note: remark.id.uuidString))
        withAnimation(.snappy) { verdicts[photo] = verdict }
        guard let closed = store.judgeRemark(remark.id, verdict, photo: photo, in: object) else { return }
        if closed {
            Haptics.success()
            UndoCenter.shared.offer("Исправлено — замечание закрылось") { store.updateWorks(in: object) { $0.change(remark.id) { $0.undoAccept() } } }
        } else if shown == photo {
            Haptics.warning()
        } else {
            UndoCenter.shared.ready(String(format: "Замечание %lld".tr, remark.number) + ": " + verdict.title.tr) { ResultOpener.open(ResultAddress(.remark, id: remark.id.uuidString, object: object)) }
        }
    }

    private func compare(_ remark: Remark, before: URL, after: URL, owner: PaidOwner) async throws -> FixVerdict {
        guard let base = AIServerConfig.baseURL else { throw ClaudeError.api("Проверка по фото работает через сервер приложения.") }
        let pictures = await Task.detached(priority: .userInitiated) {
            [before, after].map { ReelImages.downsample($0, maxPixel: 1400).map { HouseBuildBox(value: UIImage(cgImage: $0)) } }
        }.value
        guard let was = pictures[0]?.value, let now = pictures[1]?.value else { throw ClaudeError.api("Снимок не открылся. Снимите «стало» ещё раз.") }
        let system = """
        Ты принимаешь ремонт. Хозяин записал замечание, мастер исправил и снял то же место. Первое фото — «было», второе — «стало».
        samePlace — true, только если на обоих фото одно и то же место: совпадают плитка, углы, мебель, проёмы вокруг.
        state: fixed — дефект из замечания точно исчез; left — его ещё видно; unsure — не разобрать (темно, смазано, снято с другой стороны,
        дефекта не было видно и раньше). Сомневаешься — unsure: замечание с fixed закрывается само.
        note — одна короткая фраза для хозяина о том, что видно, без слова «ИИ». Язык ответа — \(AppLanguage.isRussian ? "русский" : AppLanguage.code).
        """
        let schema: [String: Any] = (try? JSONSerialization.jsonObject(with: Data(#"""
        {"type":"object","properties":{"samePlace":{"type":"boolean"},"state":{"type":"string","enum":["fixed","left","unsure"]},"note":{"type":"string"}},
         "required":["samePlace","state","note"]}
        """#.utf8))) as? [String: Any] ?? [:]
        let about = [remark.title, remark.detail, remark.place].filter { !$0.isEmpty }.joined(separator: ". ")
        let turns = [ClaudeTurn(role: .user, text: "Было", image: was), ClaudeTurn(role: .user, text: "Стало", image: now),
                     ClaudeTurn(role: .user, text: "Замечание: \(about). Исправлено?")]
        let data = try await ServerAIClient(base: base).owned(owner).structured(system: system, turns: turns, toolName: "remark_fix", toolDescription: "Исправлено ли замечание", schema: schema, maxTokens: 1200)
        return try JSONDecoder().decode(FixVerdict.self, from: data)
    }
}
