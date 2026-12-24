import SwiftUI

// MARK: - «Как платим»: полоса долей, границы тянут пальцем

struct PaymentSplitBar: View {
    @Binding var stages: [PaymentStage]
    /// Какими были доли, когда взялись за границу.
    @State private var grabbed: (border: Int, stages: [PaymentStage])?

    var body: some View {
        let advice = PaymentSplit.advice(stages)
        VStack(alignment: .leading, spacing: 12) {
            GeometryReader { box in
                ZStack(alignment: .topLeading) {
                    HStack(spacing: 0) {
                        ForEach(Array(stages.enumerated()), id: \.offset) { index, stage in
                            part(stage, index).frame(width: box.size.width * CGFloat(stage.percent / 100))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    ForEach(PaymentSplit.borders(stages), id: \.self) { border in
                        handle(border, width: box.size.width).position(x: box.size.width * edge(border), y: box.size.height / 2)
                    }
                }
            }
            .frame(height: 84)
            VStack(alignment: .leading, spacing: 2) {
                Text(advice.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(advice == .good ? Theme.ink : Theme.danger)
                Text(advice.detail.tr).font(.footnote).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
        .padding(.vertical, 6)
        .sensoryFeedback(.selection, trigger: stages.map(\.percent))
    }

    private func edge(_ border: Int) -> CGFloat { CGFloat(stages[...border].reduce(0) { $0 + $1.percent } / 100) }

    /// Чем позже платёж, тем темнее жёлтый: первый — деньги вперёд, он самый заметный.
    private func part(_ stage: PaymentStage, _ index: Int) -> some View {
        let shade = stages.count > 1 ? Double(index) / Double(stages.count - 1) : 0
        return ZStack {
            Theme.sceneAccent
            Color.black.opacity(0.58 * shade)
            Text(verbatim: "\(Int(stage.percent.rounded())) %").maketFont(20, .regular, relativeTo: .title3, digits: true)
                .foregroundStyle(shade > 0.55 ? Theme.onScene : Theme.onAccent).lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 12)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: stage.title.tr + ", \(Int(stage.percent.rounded())) %"))
    }

    private func handle(_ border: Int, width: CGFloat) -> some View {
        Capsule().fill(Color.white)
            .frame(width: 5, height: 92)
            .overlay { Capsule().fill(Color.white).frame(width: 18, height: 28).shadow(color: .black.opacity(0.3), radius: 3, y: 1) }
            .frame(width: 44, height: 92)
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { value in
                    if grabbed?.border != border { grabbed = (border, stages) }
                    guard let start = grabbed?.stages, width > 0 else { return }
                    stages = PaymentSplit.moving(start, border: border, by: Double(value.translation.width / width) * 100)
                }
                .onEnded { _ in grabbed = nil })
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: String(format: "Доля: %@".tr, stages[border].title.tr)))
            .accessibilityValue(Text(verbatim: "\(Int(stages[border].percent.rounded())) %"))
            .accessibilityAdjustableAction { direction in
                stages = PaymentSplit.moving(stages, border: border, by: direction == .increment ? PaymentSplit.step : -PaymentSplit.step)
            }
    }
}
