import SwiftUI

// MARK: - «Кто сколько внёс»

struct ContributionsView: View {
    private enum Mode: Hashable { case real, even }

    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var mode: Mode = .real

    var body: some View {
        let people = Contributions.list(store.objectMoney.spends, me: store.payerName(""))
        MoneyPage("Кто сколько внёс", subtitle: store.projectDisplayName) {
            if people.isEmpty || people.map(\.name) == [""] {
                MaketEmptyState(clip: "crew", title: "Пока платите вы одни", text: "Записываете трату — отметьте, кто заплатил. Здесь будет видно, кто сколько внёс.",
                                button: "На что ушло", icon: "list.bullet") { open(.spending) }
            } else {
                shares(people)
                if people.count > 1 {
                    MaketSegments(selection: $mode.animation(.snappy), items: [(.real, "Как есть", nil), (.even, "Поровну", nil)])
                    if mode == .real { real(people) } else { even(people) }
                }
                let percents = Contributions.percents(people)
                VStack(spacing: 0) {
                    ForEach(people) { person in
                        HStack(spacing: 12) {
                            MWAvatar(name: name(person.name), size: 40)
                            Text(verbatim: name(person.name)).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Spacer(minLength: 8)
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(verbatim: CalculationEngine.money(person.sum)).font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                                Text(verbatim: "\(percents[person.name] ?? 0) %").font(.subheadline).foregroundStyle(Theme.muted)
                            }
                        }
                        .padding(.vertical, 10)
                        .accessibilityElement(children: .combine)
                        if person.id != people.last?.id { MWDivider() }
                    }
                }
                .padding(.horizontal, 14).softCard()
            }
        }
    }

    private func name(_ raw: String) -> String { raw.isEmpty ? "Вы".tr : raw }

    /// Ширина куска — доля человека; больше двух — остальные светлее.
    private func shares(_ people: [Contribution]) -> some View {
        GeometryReader { box in
            let room = box.size.width - CGFloat(people.count - 1) * 4, wide = Self.widths(people.map(\.share), room)
            HStack(spacing: 4) {
                ForEach(Array(people.enumerated()), id: \.element.id) { index, person in
                    let paint = Self.paints[index % Self.paints.count]
                    VStack(spacing: 6) {
                        // Узкой доле — только имя: сумма есть в списке ниже, а мелко её не прочесть.
                        if wide[index] > 76 {
                            Text(verbatim: MoneyText.short(person.sum)).maketFont(28, .light, relativeTo: .title, digits: true).tracking(-1).lineLimit(1).minimumScaleFactor(0.55)
                        }
                        Text(verbatim: name(person.name)).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .foregroundStyle(paint.ink)
                    .padding(6)
                    .frame(width: wide[index])
                    .frame(maxHeight: .infinity)
                    .background(paint.fill)
                }
            }
            .frame(width: box.size.width, alignment: .leading)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .frame(height: 164)
        .accessibilityHidden(true)
    }

    private static let paints: [(fill: Color, ink: Color)] = [
        (Theme.sceneAccent, Theme.onAccent), (Color(red: 0.93, green: 0.90, blue: 0.85), Theme.onAccent),
        (Color(red: 0.74, green: 0.55, blue: 0.36), Theme.onAccent), (Color(red: 0.45, green: 0.47, blue: 0.50), .white),
    ]

    /// Ширина кусков: узкой доле — место под имя, остальным — поровну к долям из того, что осталось. Вместе — ровно вся полоса.
    private static func widths(_ shares: [Double], _ room: CGFloat) -> [CGFloat] {
        let least = min(66, room / CGFloat(max(shares.count, 1))), narrow = shares.map { room * CGFloat($0) < least }
        let left = room - least * CGFloat(narrow.filter { $0 }.count)
        let sum = zip(shares, narrow).reduce(0) { $1.1 ? $0 : $0 + $1.0 }
        return zip(shares, narrow).map { share, isNarrow in isNarrow || sum <= 0 ? least : left * CGFloat(share / sum) }
    }

    private func real(_ people: [Contribution]) -> some View {
        note("Никто никому не должен", "Просто видно, кто сколько платил")
    }

    @ViewBuilder private func even(_ people: [Contribution]) -> some View {
        let moves = Contributions.even(people)
        if moves.isEmpty {
            note("Уже поровну", "Переводить ничего не нужно")
        } else {
            ForEach(Array(moves.enumerated()), id: \.offset) { _, move in
                note(String(format: "%@ → %@: %@".tr, name(move.from), name(move.to), CalculationEngine.money(move.sum)), "и вклад станет одинаковым")
            }
        }
    }

    private func note(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
            Text(text.tr).font(.subheadline).foregroundStyle(Theme.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// «Кто заплатил» в трате: вы, те, кого уже вписывали, люди объекта или новое имя.
struct PayerRow: View {
    @Binding var payer: String
    @EnvironmentObject private var store: AppStore
    @State private var asking = false
    @State private var name = ""

    var body: some View {
        HStack {
            Text("Кто заплатил").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
            Spacer(minLength: 8)
            Menu {
                Picker("Кто заплатил", selection: $payer) {
                    Text("Вы").tag("")
                    ForEach(names, id: \.self) { Text(verbatim: $0).tag($0) }
                }
                Button { name = ""; asking = true } label: { Label("Другой человек", systemImage: "person.badge.plus") }
            } label: {
                HStack(spacing: 4) {
                    Text(verbatim: payer.isEmpty ? "Вы".tr : payer).font(.body.weight(.semibold))
                    Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold))
                }
                .foregroundStyle(Theme.accent).frame(minHeight: 44).contentShape(Rectangle())
            }
        }
        .frame(minHeight: 56)
        .alert("Кто заплатил", isPresented: $asking) {
            TextField("Имя", text: $name)
            Button("Готово") { payer = name.trimmingCharacters(in: .whitespacesAndNewlines) }
            Button("Отмена", role: .cancel) {}
        }
    }

    private var names: [String] {
        let known = store.activeProjectID.flatMap { ObjectAccessCenter.shared.list($0)?.others.map(\.name) } ?? [], me = store.payerName("")
        var out: [String] = []
        for one in store.objectMoney.spends.map(\.payer) + [payer] + known + store.projectTeam.map(\.name) where !one.isEmpty && one != me && !out.contains(one) { out.append(one) }
        return out
    }
}
