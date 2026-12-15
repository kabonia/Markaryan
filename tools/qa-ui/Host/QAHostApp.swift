import SwiftUI

/// Пустое приложение‑носитель: XCUITest требует цель‑приложение, а проверяем мы установленный «СтройПлан 3D».
@main struct QAHostApp: App {
    var body: some Scene { WindowGroup { Text(verbatim: "QA host") } }
}
