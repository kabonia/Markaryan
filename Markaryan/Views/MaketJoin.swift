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
                Text("Код даёт хозяин объекта — в «Доступ» на объекте").font(.subheadline).foregroundStyle(Theme.muted)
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
                    Text("Роль задаёт хозяин: семья видит всё, прораб — работы, приёмку и фото, без бюджета.")
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if let error { Text(error).font(.footnote).foregroundStyle(Theme.danger) }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                MaketButton(title: busy ? "Открываем…" : "Открыть", fill: true) { Task { await open() } }
                    .disabled(busy || code.count < length)
                MaketButton(title: "Отменить", primary: false) { dismiss() }
            }
        }
        .padding(20)
        .background { MeshBackground() }
        .presentationDetents([.height(430)])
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
