import Foundation
import QuartzCore

/// Замеры скорости для UI‑прогона (workflow qa-launch.yml): только с аргументом запуска `-qaPerf YES` (его передаёт
/// UI‑тест; в обычном запуске флага нет, и функции сразу выходят). Работает и в Release — скорость меряем там.
/// То же для снимков экранов (`-screenshotRoute`, только отладка): итог — Documents/launch-times.txt, запуски подряд.
/// Порядок запуска: app_init → delegate_launch → launch splash → splash_shown (кадр на экране) → store_init →
/// launch route или launch main (собрано под заставкой) → app_ready → app_opens.
/// Пишет в tmp контейнера приложения файл qa-perf.log (время — секунды от 1970, как в steps.tsv теста):
///   launch <экран> <секунды от старта процесса> — первый кадр заставки, знакомства, главной;
///   mark <этап> <секунды от старта процесса> — этапы запуска (init приложения, AppDelegate, AppStore);
///   step <имя> <секунды> — работа главного потока на переход (смена вкладки, открытие Ники): от изменения до
///                          следующего витка главного цикла, когда SwiftUI уже пересчитал экран;
///   hang <секунды> — главный поток не отвечал дольше 100 мс (сторож из фонового потока);
///   hang-start 2.0 — главный поток не отвечает уже 2 с (пишется сразу, пока зависание идёт).
enum QAPerf {
    private static let forTour = UserDefaults.standard.bool(forKey: "qaPerf")
    private static let enabled = forTour || ScreenshotMode.active
    private static let lock = NSLock()
    private static var logged: Set<String> = []
    private static let file: URL = {
        let manager = FileManager.default
        guard !forTour, let folder = manager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return manager.temporaryDirectory.appendingPathComponent("qa-perf.log")
        }
        return folder.appendingPathComponent("launch-times.txt")
    }()

    /// Время старта процесса (а не первого кода Swift): из таблицы процессов ядра.
    private static let processStart: TimeInterval = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return Date().timeIntervalSince1970 }
        let t = info.kp_proc.p_un.__p_starttime
        return TimeInterval(t.tv_sec) + TimeInterval(t.tv_usec) / 1_000_000
    }()

    private static func write(_ line: String) {
        let text = String(format: "%.3f ", Date().timeIntervalSince1970) + line + "\n"
        NSLog("QA-PERF %@", line)
        lock.lock(); defer { lock.unlock() }
        if let h = try? FileHandle(forWritingTo: file) {
            h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close()
        } else {
            try? Data(text.utf8).write(to: file)
        }
    }

    /// Ответ главного потока сторожу (флаг под замком: его читают из фонового потока).
    private final class Ping: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func answer() { lock.lock(); done = true; lock.unlock() }
        var answered: Bool { lock.lock(); defer { lock.unlock() }; return done }
    }

    /// Включить сторож главного потока (раз за запуск).
    static func start() {
        guard enabled else { return }
        if let route = UserDefaults.standard.string(forKey: "screenshotRoute") { write("маршрут " + route) }
        write(String(format: "start %.3f", Date().timeIntervalSince1970 - processStart))
        let thread = Thread {
            while true {
                let ping = Ping()
                let sent = CACurrentMediaTime()
                DispatchQueue.main.async { ping.answer() }
                var reported = false
                while !ping.answered {
                    usleep(5_000)
                    // Зависание ещё идёт — сказать сразу (workflow снимет стек главного потока, пока он висит).
                    if !reported, CACurrentMediaTime() - sent > 2 {
                        reported = true
                        write("hang-start 2.0")
                    }
                }
                let stall = CACurrentMediaTime() - sent
                if stall > 0.1 { write(String(format: "hang %.3f", stall)) }
                usleep(40_000)
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Этап запуска: секунды от старта процесса (сразу, без ожидания кадра).
    static func mark(_ stage: String) {
        guard enabled else { return }
        write(String(format: "mark %@ %.3f", stage, Date().timeIntervalSince1970 - processStart))
    }

    /// Первый кадр экрана после запуска (один раз на экран).
    static func firstFrame(_ screen: String) {
        guard enabled else { return }
        DispatchQueue.main.async {
            lock.lock(); let fresh = logged.insert("launch " + screen).inserted; lock.unlock()
            guard fresh else { return }
            write(String(format: "launch %@ %.3f", screen, Date().timeIntervalSince1970 - processStart))
        }
        }

    /// Переход: сколько главный поток считал новый экран (до следующего витка главного цикла).
    static func step(_ name: String) {
            guard enabled else { return }
        let begin = CACurrentMediaTime()
        DispatchQueue.main.async { write(String(format: "step %@ %.3f", name.replacingOccurrences(of: " ", with: "_"), CACurrentMediaTime() - begin)) }
        }
}
