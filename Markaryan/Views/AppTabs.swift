import SwiftUI
import StoreKit
import Contacts
import ContactsUI

// MARK: - Объёмные плитки для строк: палитра по смыслу значка

extension IconPalette {
    /// Палитра плитки по имени SF Symbol: одинаковые по смыслу строки окрашены одинаково во всём приложении.
    static func forSymbol(_ symbol: String) -> IconPalette {
        let rules: [(String, IconPalette)] = [
            ("cart", .orange), ("doc.text.viewfinder", .orange), ("hammer", .orange), ("paint", .orange),
            ("doc", .blue), ("questionmark", .blue), ("globe", .blue), ("viewfinder", .blue), ("camera", .blue),
            ("photo", .pink), ("gift", .pink), ("heart", .pink),
            ("book", .amber), ("star", .amber), ("lightbulb", .amber), ("bell", .amber),
            ("checkmark", .green), ("creditcard", .green), ("bubble", .green), ("rublesign", .green), ("mappin", .green),
            ("list", .teal), ("clipboard", .teal), ("arrow", .teal), ("ruler", .teal), ("chart", .teal),
            ("person", .violet), ("folder", .violet), ("wand", .violet), ("sparkles", .violet), ("cube", .violet),
            ("building", .slate), ("info", .slate), ("tray", .slate), ("gear", .slate), ("link", .slate)
        ]
        if let hit = rules.first(where: { symbol.contains($0.0) }) { return hit.1 }
        // Детерминированно (hashValue в Swift меняется между запусками).
        let sum = symbol.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return IconPalette.cycle(sum)
    }

    /// Палитра под старый цветовой параметр карточек (accent: Color).
    static func forAccent(_ color: Color) -> IconPalette {
        if color == Theme.sky { return .blue }
        if color == Theme.danger { return .pink }
        if color == Theme.sage { return .green }
        if color == Theme.success { return .green }
        if color == Theme.assistant { return .violet }
        return .green
    }
}

// MARK: - Задачи: просрочено ли и что написать мастеру

/// Просрочена ли задача и что о ней написать мастеру.
enum ProjectTaskFilter {
    /// Просрочена: срок раньше сегодняшнего дня, а задача не готова (как красная дата в строке).
    static func isOverdue(_ task: ProjectTask) -> Bool {
        guard let due = task.dueDate, task.status != .done else { return false }
        return due < Calendar.current.startOfDay(for: .now)
    }

    /// «Задача: … . Срок: … . Объект: …» — текст исполнителю (без цен).
    static func message(title: String, due: Date?, object: String) -> String {
        var parts = [String(format: "Задача: %@".tr, title)]
        if let due { parts.append(String(format: "Срок: %@".tr, due.formatted(date: .abbreviated, time: .omitted))) }
        parts.append(String(format: "Объект: %@".tr, object))
        return parts.joined(separator: ". ")
    }
}

/// Делегат системного выбора контакта: имя и выбранный номер телефона.
final class TaskContactPickerDelegate: NSObject, CNContactPickerDelegate {
    private let onPick: (String, String) -> Void

    init(onPick: @escaping (String, String) -> Void) {
        self.onPick = onPick
    }

    func contactPicker(_ picker: CNContactPickerViewController, didSelect contactProperty: CNContactProperty) {
        let contact = contactProperty.contact
        var parts: [String] = []
        if contact.isKeyAvailable(CNContactGivenNameKey) { parts.append(contact.givenName) }
        if contact.isKeyAvailable(CNContactFamilyNameKey) { parts.append(contact.familyName) }
        var name = parts.filter { !$0.isEmpty }.joined(separator: " ")
        if name.isEmpty, contact.isKeyAvailable(CNContactOrganizationNameKey) { name = contact.organizationName }
        let number = (contactProperty.value as? CNPhoneNumber)?.stringValue ?? ""
        let onPick = self.onPick
        DispatchQueue.main.async { onPick(name, number) }
    }
}

// MARK: - Карточки, которые используют другие экраны

/// Строка‑ссылка в списках: объёмная плитка, название, польза, стрелка. Палитра — по смыслу значка.
struct AppTabRow: View {
    let icon: String
    let title: String
    let subtitle: String
    var palette: IconPalette? = nil

    var body: some View {
        HStack(spacing: 14) {
            GradientIconTile(icon, palette: palette ?? IconPalette.forSymbol(icon), size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                Text(subtitle.tr).font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
        }
        .padding(14)
        .panelCard(Theme.Radius.card)
    }
}
