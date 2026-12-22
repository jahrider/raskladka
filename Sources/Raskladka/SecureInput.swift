import AppKit
import Carbon
import Darwin

/// «Защищённый ввод»: пока его держит какая-то программа (поле пароля, терминал с
/// «Безопасным вводом с клавиатуры», менеджер паролей), система не показывает клавиши
/// никому, и автоисправление молчит. Иногда программа забывает его выключить.
enum SecureInput {
    static var isOn: Bool { IsSecureEventInputEnabled() }

    /// Кто включил (имя программы), если система говорит.
    static func ownerName() -> String? {
        guard let pid = ownerPID(), pid > 0 else { return nil }
        if let app = NSRunningApplication(processIdentifier: pid), let name = app.localizedName { return name }
        var buf = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buf, UInt32(buf.count)) > 0 else { return "процесс \(pid)" }
        return String(cString: buf)
    }

    private static func ownerPID() -> pid_t? {
        if let d = CGSessionCopyCurrentDictionary() as? [String: Any],
           let n = d["kCGSSessionSecureInputPID"] as? NSNumber {
            return n.int32Value
        }
        // запасной путь: то же значение есть в выводе ioreg
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        p.arguments = ["-l", "-w", "0", "-d", "1"] // свойства корня, среди них IOConsoleUsers
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let out = String(data: data, encoding: .utf8),
              let r = out.range(of: #""kCGSSessionSecureInputPID"=(\d+)"#, options: .regularExpression) else { return nil }
        let digits = out[r].drop { !$0.isNumber }.prefix { $0.isNumber }
        return pid_t(digits)
    }
}
