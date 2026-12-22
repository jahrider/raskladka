import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers
import RaskladkaCore

enum SettingsTab: Hashable {
    case general, learning, apps, help
}

/// Списки «Не исправлять» / «Всегда исправлять» для интерфейса.
final class LearningModel: ObservableObject {
    let store: LearningStore
    @Published private(set) var never: [LearningStore.Entry] = []
    @Published private(set) var always: [LearningStore.Entry] = []

    init(store: LearningStore) {
        self.store = store
        let previous = store.onChange
        store.onChange = { [weak self] in
            previous?()
            DispatchQueue.main.async { self?.refresh() }
        }
        refresh()
    }

    func refresh() {
        never = store.neverEntries
        always = store.alwaysEntries
    }

    func remove(_ e: LearningStore.Entry, fromNever: Bool) {
        if fromNever { store.setNever(e.text, e.lang, false) } else { store.setAlways(e.text, e.lang, false) }
    }

    /// Добавить слово в «Не исправлять». Язык — по алфавиту слова.
    func addNever(_ word: String) {
        let w = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty, let lang = TextTransforms.dominantScript(w) else { return }
        store.setNever(w, lang, true)
    }
}

final class SettingsNavigation: ObservableObject {
    @Published var tab: SettingsTab = .general
}

final class SettingsWindowController {
    private let controller: AppController
    private let nav = SettingsNavigation()
    private var window: NSWindow?

    init(controller: AppController) {
        self.controller = controller
    }

    func show(tab: SettingsTab) {
        nav.tab = tab
        if window == nil {
            let view = SettingsView(controller: controller, settings: controller.settings,
                                    learning: controller.learningModel, nav: nav)
            let hosting = NSHostingController(rootView: view)
            let w = NSWindow(contentViewController: hosting)
            w.title = "Раскладка — настройки"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 600, height: 520))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    let controller: AppController
    @ObservedObject var settings: SettingsStore
    @ObservedObject var learning: LearningModel
    @ObservedObject var nav: SettingsNavigation

    var body: some View {
        TabView(selection: $nav.tab) {
            GeneralTab(controller: controller, settings: settings)
                .tabItem { Label("Основные", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            LearningTab(learning: learning, settings: settings)
                .tabItem { Label("Обучение", systemImage: "graduationcap") }
                .tag(SettingsTab.learning)
            AppsTab(settings: settings)
                .tabItem { Label("Программы", systemImage: "square.grid.2x2") }
                .tag(SettingsTab.apps)
            HelpTab()
                .tabItem { Label("Справка", systemImage: "questionmark.circle") }
                .tag(SettingsTab.help)
        }
        .padding(16)
        .frame(width: 600, height: 520)
    }
}

// MARK: - Основные

private struct GeneralTab: View {
    let controller: AppController
    @ObservedObject var settings: SettingsStore
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var trusted = Permissions.isTrusted

    private let convertChoices: [ModifierGesture] = [.doubleShift, .doubleOption, .doubleControl, .doubleCommand,
                                                     .rightOption, .rightCommand, .off]
    private let switchChoices: [ModifierGesture] = [.leftOption, .rightOption, .anyCommand, .commandSides,
                                                    .leftCommand, .rightCommand, .singleShift, .off]

    var body: some View {
        Form {
            Section {
                Toggle("Исправлять раскладку при наборе", isOn: $settings.autocorrect)
                Toggle("Исправлять до конца слова (с 5-й буквы)", isOn: $settings.earlyCorrection)
                    .disabled(!settings.autocorrect)
                Toggle("Исправлять однобуквенные слова (z → я, f → а)", isOn: $settings.singleLetters)
                    .disabled(!settings.autocorrect)
            }
            Section {
                Picker("Переключать клавишей", selection: $settings.switchGesture) {
                    ForEach(switchChoices, id: \.self) { Text($0.title).tag($0) }
                }
            } header: {
                Text("Переключение раскладки")
            } footer: {
                Text("Короткое нажатие без других клавиш. Сочетания (⌥-буква, ⌘C, ⌘Tab) работают как обычно.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Горячие клавиши") {
                Picker("Исправить слово / отменить", selection: $settings.convertGesture) {
                    ForEach(convertChoices, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Оба ⇧ вместе — включить/выключить исправление", isOn: $settings.bothShiftsToggle)
                Toggle("⌃⌥R, ⌃⌥C, ⌃⌥T — раскладка, регистр, транслит выделенного", isOn: $settings.selectionHotkeys)
            }
            Section("Обучение") {
                Stepper("Запоминать слово после \(settings.learningThreshold) \(times(settings.learningThreshold))",
                        value: $settings.learningThreshold, in: 1...5)
                Text("Отменили исправление двойным ⇧ (или стёрли и набрали слово заново) — счётчик растёт. Сами исправили слово — запомнится «всегда исправлять».")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Система") {
                Toggle("Запускать при входе в систему", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { on in
                        if !LaunchAtLogin.set(on) { launchAtLogin = LaunchAtLogin.isEnabled }
                    }
                HStack {
                    Image(systemName: trusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(trusted ? Color.green : Color.orange)
                    Text(trusted ? "Доступ «Универсальный доступ» выдан" : "Нет доступа «Универсальный доступ»")
                    Spacer()
                    if !trusted {
                        Button("Открыть настройки…") { controller.requestPermissionAgain() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            trusted = Permissions.isTrusted
            launchAtLogin = LaunchAtLogin.isEnabled
        }
    }

    private func times(_ n: Int) -> String {
        switch n {
        case 1: return "отмены"
        default: return "отмен"
        }
    }
}

// MARK: - Обучение

private struct LearningTab: View {
    @ObservedObject var learning: LearningModel
    @ObservedObject var settings: SettingsStore
    @State private var newWord = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                list("Не исправлять", learning.never, fromNever: true)
                list("Всегда исправлять", learning.always, fromNever: false)
            }
            HStack {
                TextField("Слово, которое не надо исправлять", text: $newWord)
                    .onSubmit(add)
                Button("Добавить", action: add).disabled(newWord.isEmpty)
            }
            Text("Слова хранятся так, как они печатаются в исходной раскладке. Например, «ifconfig» в английской.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func add() {
        learning.addNever(newWord)
        newWord = ""
    }

    private func list(_ title: String, _ items: [LearningStore.Entry], fromNever: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            List {
                if items.isEmpty {
                    Text("пока пусто").foregroundStyle(.secondary)
                }
                ForEach(items, id: \.self) { e in
                    HStack {
                        Text(e.text)
                        Spacer()
                        Text(e.lang.title).font(.caption).foregroundStyle(.secondary)
                        Button {
                            learning.remove(e, fromNever: fromNever)
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("Удалить")
                    }
                }
            }
            .frame(minHeight: 300)
        }
    }
}

// MARK: - Программы

private struct AppsTab: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("В этих программах раскладка сама не исправляется, кроме команд после «/» («/учше» → «/exit»). Горячие клавиши работают везде.")
                .foregroundStyle(.secondary)
            List {
                ForEach(settings.excludedApps, id: \.self) { id in
                    HStack {
                        Text(AppInfo.name(for: id))
                        Text(id).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            settings.setExcluded(id, false)
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            HStack {
                Button("Добавить программу…", action: chooseApp)
                Spacer()
                Text("Быстрее: меню значка → «Исправлять в …»").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier { settings.setExcluded(id, true) }
        }
    }
}

// MARK: - Справка

private struct HelpTab: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Group {
                    Text("Как это работает").font(.headline)
                    Text("Раскладка следит за набором и, если слово набрано не в той раскладке («ghbdtn» вместо «привет»), стирает его, печатает правильно и переключает раскладку. Длинные слова исправляются уже с 5-й буквы, короткие — по пробелу, знаку препинания или Enter (сообщение уйдёт уже исправленным).\nЕсли не исправляет — посмотрите меню значка: там видно, чего не хватает, а «Скопировать диагностику» соберёт отчёт для разработчика.")
                    Text("Горячие клавиши").font(.headline)
                    Text("• Двойной ⇧ — исправить последнее слово; сразу после автоисправления — отменить его. Если выделен текст — перевести выделенное. Знаки тоже: «10%» → «10$», кавычки, скобки. Если исправлять нечего — переключить раскладку.\n• Короткое нажатие левого ⌥ — переключить раскладку (можно выбрать другую клавишу: правый ⌥, любой ⌘, левый ⌘ — английская и правый ⌘ — русская и др.).\n• ⌃⌥R — раскладка выделенного текста, ⌃⌥C — инверсия регистра («пРИВЕТ» → «Привет»), ⌃⌥T — транслит («privet» ↔ «привет»). Без выделения действуют на последнее слово.\n• Оба ⇧ вместе — включить/выключить автоисправление.")
                }
                Group {
                    Text("Обучение").font(.headline)
                    Text("Если программа исправила слово, а вы его вернули (двойной ⇧ или стёрли и набрали заново в той же раскладке) — после нескольких раз слово попадёт в «Не исправлять». И наоборот: слово, которое вы несколько раз исправили сами, начнёт исправляться автоматически.")
                    Text("Приватность").font(.headline)
                    Text("Ничего не записывается и не отправляется в сеть. Помнится только последнее слово, а на диск сохраняются лишь выученные слова (~/Library/Application Support/Raskladka/learning.json). В полях паролей macOS сама скрывает ввод от программ.")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
    }
}
