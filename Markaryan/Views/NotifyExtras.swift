import SwiftUI
import UIKit

// MARK: - «Уведомления»: чего не видно по переключателям
//
// Под списком видов и «Не беспокоить»: «Без подробностей» — что видно на закрытом экране, — и честно, когда придёт новое от
// мастеров. «Обновление контента» выключено в настройках iPhone — говорим об этом и ведём туда. Слова — Core/NotifyPrefs.swift.

struct NotifyExtras: View {
    @State private var discreet = NotifyPrefs.discreet
    @State private var isRefreshOff = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: $discreet) { face }
                .padding(14).softCard(radius: 22)
            if isRefreshOff { refreshOff }
            Text(note)
                .font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
        .onChange(of: discreet) { _, on in
            NotifyPrefs.discreet = on
            Haptics.selection()
        }
        .onAppear(perform: look)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in look() }
    }

    private var face: some View {
        HStack(spacing: 12) {
            GradientIconTile("eye.slash", size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(NotifyPrefs.discreetTitle.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(NotifyPrefs.discreetDetail.tr).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var refreshOff: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(NotifyPrefs.refreshOffTitle.tr, systemImage: "arrow.clockwise.circle")
                .font(.headline).foregroundStyle(Theme.ink)
            Text(NotifyPrefs.refreshOffDetail.tr).font(.subheadline).foregroundStyle(Theme.muted)
            MaketButton(title: "Открыть Настройки", icon: "gearshape", primary: false) {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16).softCard()
    }

    private var note: String { NotifyPrefs.lateNote.tr + " " + NotifyPrefs.operatorNote.tr }

    private func look() { isRefreshOff = BackgroundRefresh.isOff }
}
