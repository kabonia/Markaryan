import SwiftUI

// MARK: - «Открыть по коду»: чужой объект по коду хозяина или свой — из файла копии

struct MaketJoinByCodeSheet: View {
    @EnvironmentObject private var store: AppStore
    @State private var code = ""
    @State private var busy = false
    @State private var error: String?
    @State private var pickingFile = false
    @FocusState private var focused: Bool

    /// Код объекта — 8 букв и цифр.
    private let length = 8

    var body: some View {
        ScrollView { content.padding(20).readableWidth() }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .maketPinned { openButton }
            .screenBackground()
            .navigationTitle("Открыть по коду")
            .navigationBarTitleDisplayMode(.inline)
            .presentationDetents([.height(600), .large])
            .opensBackupFile($pickingFile)
            .onAppear { focused = true }
    }

    @ViewBuilder private var openButton: some View {
        PrimaryButton(title: busy ? "Открываем…" : "Открыть", icon: "arrow.right") { Task { await open() } }
            .disabled(busy || code.count < length)
        if !busy && code.count < length {
            // Почему «Открыть» пока недоступна.
            MaketDisabledReason(String(format: "Введите код полностью: осталось знаков — %lld.".tr, length - code.count))
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Увидите план, работы и фото чужого объекта и сможете вести его вместе с хозяином. Код — 8 букв и цифр, его присылает хозяин.")
                .captionStyle()
                .fixedSize(horizontal: false, vertical: true)
            ZStack {
                TextField("", text: $code)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .focused($focused)
                    .opacity(0.02)
                    .onChange(of: code) { _, value in
                        let clean = String(value.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(length))
                        if clean != value { code = clean }
                        error = nil
                    }
                HStack(spacing: 6) {
                    ForEach(0..<length, id: \.self) { index in
                        let chars = Array(code)
                        let filled = index < chars.count
                        Text(filled ? String(chars[index]) : " ")
                            .font(.title2.weight(.bold)).monospaced().foregroundStyle(Theme.ink)
                            .frame(maxWidth: .infinity).frame(height: 54)
                            .glassPanel(in: RoundedRectangle(cornerRadius: 12, style: .continuous), chip: true)
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(filled || index == chars.count ? Theme.accent : Theme.stroke, lineWidth: filled ? 1.5 : 1)
                            }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { focused = true }
            }
            if let error {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Не получилось открыть объект", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote.weight(.bold)).foregroundStyle(Theme.danger)
                    Text("Проверьте код и интернет и попробуйте ещё раз. Не помогает — попросите у хозяина новый код.")
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: error).font(.footnote).foregroundStyle(Theme.faint).lineLimit(2)
                }
            }
            MaketActionGroup {
                MaketActionRow(symbol: "doc", title: "Открыть файл копии", detail: "объект, сохранённый файлом .smetapro") { pickingFile = true }
            }
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "person.2").font(.headline).foregroundStyle(Theme.accentDeep)
                    .frame(width: 40, height: 40).background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Что вам будет видно").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                    Text("Комнаты, работы, смета и бюджет объекта. Правки одного видят все участники, фото остаются у каждого в телефоне.")
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func open() async {
        busy = true
        defer { busy = false }
        do {
            try await ObjectSync.join(code, store: store)
            Haptics.success()
            // Открытый объект — сразу на «Доме», окна закрываются сами.
            AppNavigator.shared.go(.tab(.home))
        } catch {
            Haptics.warning()
            self.error = error.localizedDescription
        }
    }
}
