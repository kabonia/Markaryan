import SwiftUI

// MARK: - Метки на макете комнаты: «Что здесь?»

/// Метка у стены: замечание — красная с номером, задача — жёлтая, снимки — белая. Остриём к полу.
struct RoomPinFace: View {
    let face: RoomMaketView.Pin.Face

    var body: some View {
        ZStack {
            Circle().fill(fill)
            switch face {
            case .remark(let number): Text(verbatim: "\(number)").font(.footnote.weight(.semibold))
            case .task: Image(systemName: "checkmark").font(.footnote.weight(.semibold))
            case .photos: Image(systemName: "camera.fill").font(.caption.weight(.semibold))
            }
        }
        .foregroundStyle(ink)
        .frame(width: 30, height: 30)
        .background(alignment: .bottom) {
            Rectangle().fill(fill).frame(width: 13, height: 13).rotationEffect(.degrees(45)).offset(y: 3)
        }
        .overlay(alignment: .topTrailing) {
            if case .photos(let count) = face, count > 1 {
                Text(verbatim: "\(count)").font(.caption2.weight(.semibold)).foregroundStyle(Theme.onScene)
                    .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16).background(Theme.photoTag, in: Capsule()).offset(x: 6, y: -5)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
        .shadow(color: .black.opacity(0.35), radius: 5, y: 3)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }

    private var fill: Color {
        switch face {
        case .remark: return Theme.sceneDanger
        case .task: return Theme.sceneAccent
        case .photos: return .white
        }
    }

    private var ink: Color {
        switch face {
        case .remark: return Theme.onScene
        case .task, .photos: return Theme.onAccent
        }
    }
}

/// Подержали стену — что здесь поставить.
struct RoomMarkSheet: View {
    enum Choice { case remark, task, photo, wall }
    let wall: Int
    let pick: (Choice) -> Void

    var body: some View {
        MaketFitSheet(guess: 340) {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Что здесь?", note: MaketWalls.title(wall))
                // Плитки одного роста: у соседок бывает разное число строк.
                Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow {
                        tile("exclamationmark.triangle", "Замечание", "что исправить", .remark)
                        tile("checkmark.circle", "Задача", "что сделать", .task)
                    }
                    GridRow {
                        tile("camera", "Фото", "снять эту стену", .photo)
                        tile("ruler", "Открыть стену", "размеры и розетки", .wall)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
    }

    private func tile(_ symbol: String, _ title: String, _ note: String, _ choice: Choice) -> some View {
        Button { Haptics.tap(); pick(choice) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: symbol).font(.title2.weight(.medium)).foregroundStyle(Theme.accent).frame(height: 30).accessibilityHidden(true)
                Text(title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(title.tr.wordLines).minimumScaleFactor(0.7).wholeWords(title.tr)
                Text(note.tr).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 104, maxHeight: .infinity, alignment: .topLeading)
            .padding(14)
            .softCard(radius: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityElement(children: .combine)
    }
}
