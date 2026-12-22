import SwiftUI

// MARK: - «Макет · Вход»: открыть объект по коду — ячейки кода, кто вы в объекте, «Открыть» / «Отменить».

struct MaketJoinByCodeSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var busy = false
    @State private var error: String?
    @FocusState private var focused: Bool

    /// Код объекта — 8 букв и цифр.
    private let length = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Открыть по коду").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                Text("Войдёте в чужой объект: увидите план, работы и фото и сможете вести его вместе с хозяином. Код — 8 букв и цифр, его даёт хозяин: «Работы» → «Команда» → «Совместный доступ».")
                    .font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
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
            if let error {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Не получилось открыть объект", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote.weight(.bold)).foregroundStyle(Theme.danger)
                    Text("Проверьте код и интернет и попробуйте ещё раз. Не помогает — попросите у хозяина новый код.")
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: error).font(.footnote).foregroundStyle(Theme.faint).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if !busy && code.count < length {
                // Почему «Открыть» пока недоступна.
                MaketDisabledReason(String(format: "Введите код полностью: осталось знаков — %lld.".tr, length - code.count))
            }
            HStack(spacing: 10) {
                MaketButton(title: busy ? "Открываем…" : "Открыть", icon: "arrow.right.circle", fill: true) { Task { await open() } }
                    .disabled(busy || code.count < length)
                    .opacity(busy || code.count < length ? 0.5 : 1)
                MaketButton(title: "Отменить", primary: false) { dismiss() }
            }
        }
        .padding(20)
        .background { MeshBackground() }
        .presentationDetents([.height(540), .large])
        .onAppear { focused = true }
    }

    private func open() async {
        busy = true
        defer { busy = false }
        do {
            try await ObjectSync.join(code, store: store)
            Haptics.success()
            dismiss()
        } catch {
            Haptics.warning()
            self.error = error.localizedDescription
        }
    }
}
