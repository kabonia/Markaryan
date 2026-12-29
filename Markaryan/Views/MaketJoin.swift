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
            .pageTitle(Text("Открыть по коду"))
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

    /// Восемь клеток, а под ними — обычное поле: «Вставить», автоподстановка и VoiceOver работают как везде.
    private var field: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                cells.accessibilityHidden(true)
                TextField(text: $code, prompt: Text(verbatim: " ")) { Text("Код объекта") }
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .submitLabel(.go)
                    .focused($focused)
                    .font(.system(size: 24))
                    .foregroundStyle(Color.clear).tint(Color.clear)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 62)
                    .contentShape(Rectangle())
                    .accessibilityLabel(Text("Код объекта"))
                    .onChange(of: code) { _, value in
                        // Вставили всё сообщение — код достаём из него.
                        let clean = value.count > ObjectCode.length + 2 ? ObjectCode.find(in: value) ?? ObjectCode.typed(value) : ObjectCode.typed(value)
                        if clean != value { code = clean }
                        if !clean.isEmpty { error = nil }
                    }
                    .onSubmit { if whole { Task { await open() } } }
            }
            Button { paste() } label: { SecondaryActionLabel(title: "Вставить код", icon: "doc.on.clipboard") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .disabled(busy)
        }
    }

    private var cells: some View {
        let letters = Array(code), shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return HStack(spacing: 6) {
            ForEach(0..<ObjectCode.length, id: \.self) { index in
                let next = focused && index == letters.count
                Text(verbatim: index < letters.count ? String(letters[index]) : "")
                    .maketFont(26, .semibold, relativeTo: .title2, digits: true).foregroundStyle(Theme.ink).minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, minHeight: 62)
                    .background(Theme.panel, in: shape)
                    .overlay { shape.strokeBorder(next || whole ? Theme.fill : Theme.outline, lineWidth: next || whole ? 2.5 : 1) }
            }
        }
        .animation(.easeOut(duration: 0.12), value: code)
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
            // Открытый объект — сразу в «Объектах», окна закрываются сами.
            busy = false
            AppNavigator.shared.go(.tab(.objects))
        } catch {
            Haptics.warning()
            self.error = error is URLError ? "Нет связи с сервером. Проверьте интернет и повторите.".tr : error.localizedDescription
        }
    }
}
