import ActivityKit
import AppIntents
import SwiftUI

// MARK: - «Руки заняты» на экране блокировки, в Dynamic Island и на Apple Watch
// Общий файл приложения и расширения LiveActivity. На часах с watchOS 11 и iPhone с iOS 18 эту карточку часы показывают сами, в
// «Умной стопке»: шаг и часы. Слова приходят из приложения уже переведёнными. Ход дела — HandsFreeCenter (в приложении).

struct HandsFreeAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// «Положить и прижать».
        var title: String
        /// «Шаг 4 из 5».
        var step: String
        /// Короче — для острова и часов: «4/5».
        var short: String
        /// Что сделать на этом шаге.
        var text: String
        /// Часы шага: от и до; nil — стоят.
        var from: Date?
        var ends: Date?
        /// На этом шаге есть время.
        var timed: Bool
        /// Время вышло: пора дальше.
        var rang = false
        /// «Дальше» или «Готово»; «Засечь 3:00».
        var next: String
        var start: String
    }

    /// «Положить плитку».
    var guide: String
}

/// Кнопки карточки работают в самом приложении, без его открытия. Приложение подключает `run` при запуске.
enum HandsFreeBridge {
    @MainActor static var run: ((String) -> Void)?
}

struct HandsFreeNextIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Дальше"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult {
        await MainActor.run { HandsFreeBridge.run?("next") }
        return .result()
    }
}

struct HandsFreeTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Засечь время"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult {
        await MainActor.run { HandsFreeBridge.run?("timer") }
        return .result()
    }
}

// MARK: Виды

struct HandsFreeClock: View {
    let state: HandsFreeAttributes.ContentState
    var size: CGFloat = 34

    var body: some View {
        if let from = state.from, let ends = state.ends, ends > from {
            Text(timerInterval: from...ends, countsDown: true).font(.system(size: size, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(ProcessPalette.gold).multilineTextAlignment(.trailing)
        }
    }
}

struct HandsFreeButtons: View {
    let state: HandsFreeAttributes.ContentState

    var body: some View {
        HStack(spacing: 10) {
            if state.timed, state.ends == nil, !state.rang {
                Button(intent: HandsFreeTimerIntent()) { face(state.start, icon: "timer", strong: false) }.buttonStyle(.plain)
            }
            Button(intent: HandsFreeNextIntent()) { face(state.next, icon: "chevron.right", strong: true) }.buttonStyle(.plain)
        }
    }

    private func face(_ title: String, icon: String, strong: Bool) -> some View {
        Label(title, systemImage: icon).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(strong ? ProcessPalette.emerald : Color.white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(strong ? ProcessPalette.gold : Color.white.opacity(0.16), in: Capsule())
    }
}

struct HandsFreeLockView: View {
    let guide: String
    let state: HandsFreeAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: state.step + " · " + guide).font(.footnote.weight(.semibold)).foregroundStyle(ProcessPalette.gold).lineLimit(1)
                    Text(verbatim: state.title).font(.title3.weight(.semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                    Text(verbatim: state.text).font(.footnote).foregroundStyle(.white.opacity(0.75)).lineLimit(2)
                }
                Spacer(minLength: 0)
                HandsFreeClock(state: state).frame(maxWidth: 110)
            }
            HandsFreeButtons(state: state)
        }
        .padding(16)
    }
}
