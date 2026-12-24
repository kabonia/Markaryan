import SwiftUI

// MARK: - «Открыть по коду»: чужой объект по коду хозяина или свой — из файла копии
// Код набирают в обычном поле: его видят «Вставить» и VoiceOver. Разбор кода и сообщения с ним — `ObjectCode` (Core/FirstRun.swift).

struct MaketJoinByCodeSheet: View {
    @EnvironmentObject private var store: AppStore
    @State private var code = ""
    @State private var busy = false
    @State private var error: String?
    @State private var pickingFile = false
    @State private var showsParts = false
    /// Имя для остальных участников: спрашиваем один раз и только по желанию.
    @State private var name = MemberName.suggested
    @State private var asksName = !MemberName.asked
    @FocusState private var focused: Bool

    private var whole: Bool { ObjectCode.isWhole(code) }
    private var left: Int { ObjectCode.length - code.count }

    var body: some View {
        ScrollView { content.padding(.horizontal, 20).padding(.vertical, 16).readableWidth(720) }
            .scrollDismissesKeyboard(.interactively)
            .maketPinned { openButton }
            .screenBackground()
            .navigationTitle(Text("Открыть по коду"))
            .pageTitleMode()
            .helperScreen("Открыть по коду")
            .opensBackupFile($pickingFile)
            .holdsScreen(busy)
            .sheet(isPresented: $showsParts) { SharedObjectSheet(mine: false) }
            .onAppear { focused = true }
    }

    @ViewBuilder private var openButton: some View {
        PrimaryButton(title: busy ? "Открываем…" : "Открыть", icon: "arrow.right") { Task { await open() } }
            .disabled(busy || !whole)
        // Почему «Открыть» пока недоступна.
        if !busy, !whole {
            MaketDisabledReason(code.isEmpty ? "Введите код — 8 букв и цифр." : String(format: "Осталось знаков: %lld.".tr, left))
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Код присылает хозяин объекта: 8 букв и цифр.").font(.body).foregroundStyle(Theme.muted)
            field
            if let error { problem(error) }
            if asksName { MemberNameField(name: $name).padding(16).softCard() }
            MaketActionGroup {
                MaketActionRow(symbol: "eye", title: "Что вам будет видно", detail: "комнаты, работы и деньги объекта", separator: true, clip: "team") { showsParts = true }
                MaketActionRow(symbol: "doc", title: "Открыть файл копии", detail: "объект, сохранённый файлом", clip: "archive") { pickingFile = true }
            }
        }
    }

    private var field: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(alignment: .leading, spacing: 10) {
            TextField("Код объекта", text: $code, prompt: Text(verbatim: "AB12CD34").foregroundColor(Theme.faint))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .submitLabel(.go)
                .focused($focused)
                .maketFont(32, .semibold, relativeTo: .title, digits: true).tracking(4)
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 12).frame(minHeight: 72)
                .background(Theme.panel, in: shape)
                .overlay { shape.strokeBorder(whole ? Theme.fill : Theme.outline, lineWidth: whole ? 3 : 1.5) }
                .accessibilityLabel(Text("Код объекта"))
                .onChange(of: code) { _, value in
                    // Вставили всё сообщение — код достаём из него.
                    let clean = value.count > ObjectCode.length + 2 ? ObjectCode.find(in: value) ?? ObjectCode.typed(value) : ObjectCode.typed(value)
                    if clean != value { code = clean }
                    if !clean.isEmpty { error = nil }
                }
                .onSubmit { if whole { Task { await open() } } }
            Button { paste() } label: { SecondaryActionLabel(title: "Вставить код", icon: "doc.on.clipboard") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .disabled(busy)
        }
    }

    private func problem(_ text: String) -> some View {
        Label { Text(verbatim: text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
            .font(.headline).foregroundStyle(Theme.danger)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func paste() {
        Haptics.tap()
        guard let found = ObjectCode.find(in: UIPasteboard.general.string ?? "") else {
            Haptics.warning()
            error = "Кода в буфере нет. Скопируйте сообщение хозяина и вернитесь сюда.".tr
            return
        }
        error = nil
        code = found
        focused = false
    }

    private func open() async {
        guard !busy, whole else { return }
        busy = true
        defer { busy = false }
        error = nil
        if asksName { MemberName.save(name) }
        do {
            try await ObjectSync.join(code, store: store)
            Haptics.success()
            // Открытый объект — сразу на «Доме», окна закрываются сами.
            busy = false
            AppNavigator.shared.go(.tab(.home))
        } catch {
            Haptics.warning()
            self.error = error is URLError ? "Нет связи с сервером. Проверьте интернет и повторите.".tr : error.localizedDescription
        }
    }
}
