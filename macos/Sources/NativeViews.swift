import AppKit
import SwiftUI

private let graphite = Mono.ink
private let secondaryInk = Mono.secondary
private let separator = Mono.line

struct WelcomeView: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var demoStage = 0
    let close: () -> Void
    let settings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 16) {
                AppMark(size: 40)
                VStack(alignment: .leading, spacing: 8) {
                Text(model.text("Welcome to MultiShift"))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(graphite)
                Text(model.language == "ru" ? "меняйте формат и редактируйте копии прямо в Finder" : "convert files and edit copies right in Finder")
                    .font(.system(size: 12))
                    .foregroundStyle(secondaryInk)
            }
                }
            HStack(alignment: .top, spacing: 12) {
                MultiInstructionCard(
                    number: "1",
                    title: model.language == "ru" ? "перетащите файл" : "drag a file",
                    detail: model.language == "ru" ? "из finder или с рабочего стола" : "from finder or the desktop",
                    symbol: "doc.on.doc",
                    iconOpacity: demoStage >= 1 ? 1 : 0.35,
                    reduceMotion: reduceMotion
                )
                MultiInstructionCard(
                    number: "2",
                    title: (model.language == "ru" ? "удерживайте " : "hold ") + (model.trigger == "ctrl" ? "control" : model.trigger == "alt" ? "option" : "shift"),
                    detail: model.language == "ru"
                        ? "откроется круговое меню. нажмите эту клавишу ещё раз, чтобы сменить режим."
                        : "the radial menu opens. press the key again to switch modes.",
                    symbol: "shift",
                    iconOpacity: demoStage >= 2 ? 1 : 0.35,
                    reduceMotion: reduceMotion,
                    keyLabel: model.trigger == "ctrl" ? "⌃" : model.trigger == "alt" ? "⌥" : "⇧"
                )
                MultiInstructionCard(
                    number: "3",
                    title: model.language == "ru" ? "выберите действие" : "choose an action",
                    detail: model.language == "ru"
                        ? "результат сохранится в новой копии. исходный файл останется на месте."
                        : "the result is saved as a copy. the original stays in place.",
                    symbol: "circle.grid.2x2",
                    iconOpacity: demoStage >= 3 ? 1 : 0.35,
                    reduceMotion: reduceMotion
                )
            }
            .frame(height: 180)
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                Button(model.text("Settings"), action: settings)
                    .buttonStyle(MonoButtonStyle())
                    .keyboardShortcut(",", modifiers: .command)
                Spacer()
                Button(model.text("Start using MultiShift"), action: close)
                    .buttonStyle(MonoButtonStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 600, height: 340)
        .background(Mono.canvas)

        .onAppear {
            if model.welcomeDemoPlayed || reduceMotion {
                demoStage = 3
                model.markWelcomeDemoPlayed()
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                withAnimation(Mono.animation(reduceMotion: reduceMotion)) { demoStage = 1 }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) {
                withAnimation(Mono.animation(reduceMotion: reduceMotion)) { demoStage = 2 }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.72) {
                withAnimation(Mono.animation(reduceMotion: reduceMotion)) { demoStage = 3 }
                model.markWelcomeDemoPlayed()
            }
        }
    }
}


struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var section = SettingsSection.general
    @State private var askBeforeDeleting = MultiDeletionConfirmation.isEnabled(AppModel.defaults)
    @AppStorage("ecosystem.sidebarCollapsed", store: AppModel.defaults) private var sidebarCollapsed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var direction: CGFloat = 1
    @State private var animateSection = false
    @State private var historyQuery = ""
    @FocusState private var historySearchFocused: Bool

    private enum SettingsSection: String, CaseIterable, Identifiable {
        case general = "General", files = "Files", appearance = "Appearance", notifications = "Notifications", history = "History", about = "About"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .general: return "slider.horizontal.3"
            case .files: return "doc.on.doc"
            case .appearance: return "circle.lefthalf.filled"
            case .notifications: return "bell"
            case .history: return "clock.arrow.circlepath"
            case .about: return "info.circle"
            }
        }
    }

    var body: some View {
        ShiftSettingsSidebar(
            items: SettingsSection.allCases.map { MultiNavigationItem(id: $0.rawValue, title: model.text($0.rawValue), symbol: $0.symbol) },
            selected: section.rawValue, collapsed: sidebarCollapsed, animate: animateSection && !reduceMotion,
            onSelect: { if let next = SettingsSection(rawValue: $0) { navigate(to: next) } }) {
            VStack(alignment: .leading, spacing: MultiInterfaceMetrics.cardSpacing) {
                PaneHeading(model: model, title: model.text(section.rawValue), subtitle: sectionSubtitle)
                    .padding(.horizontal, MultiInterfaceMetrics.pageInset)
                    .padding(.top, MultiInterfaceMetrics.pageInset)
                if let latest = model.recent.first,
                   latest.status == .running || (section != .history && model.showResultBanner && model.dismissedResultID != latest.id.uuidString) {
                    OperationFeedbackStrip(model: model, operation: latest, dismiss: {
                        model.dismissedResultID = latest.id.uuidString
                    })
                    .padding(.horizontal, MultiInterfaceMetrics.pageInset)
                }
                // A fresh scroll position per page, with the heading and active task kept in place.
                ZStack(alignment: .topLeading) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: MultiInterfaceMetrics.cardSpacing) {
                            switch section {
                            case .general: general
                            case .files: files
                            case .appearance: appearance
                            case .notifications: notifications
                            case .history: history
                            case .about: about
                            }
                        }
                        .frame(maxWidth: MultiInterfaceMetrics.settingsMaximum, alignment: .leading)
                        .padding(.horizontal, MultiInterfaceMetrics.pageInset)
                        .padding(.bottom, MultiInterfaceMetrics.pageInset)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .overlayScrollbars()
                    }
                    .id(section)
                    .transition(ShiftMotion.pageTransition(direction: direction, reduced: reduceMotion || !animateSection))
                }
                .animation(reduceMotion || !animateSection ? nil : ShiftMotion.page, value: section)
            }
            .background(Mono.canvas)
            .coordinateSpace(name: "multi-settings")
            .onPreferenceChange(MultiSurfacePreference.self) { frames in
                Task { @MainActor in MultiSurfaceMetrics.frames = frames }
            }
        }
        .tint(Color(nsColor: MultiDesign.accent))
        .onReceive(NotificationCenter.default.publisher(for: .multiSidebarToggle)) { _ in sidebarCollapsed.toggle() }
        .onReceive(NotificationCenter.default.publisher(for: .multiFindOperation)) { _ in
            navigate(to: .history)
            if !model.recent.isEmpty { historySearchFocused = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: .multiOpenHistory)) { _ in navigate(to: .history) }
        .onReceive(NotificationCenter.default.publisher(for: MultiDeletionConfirmation.changed)) { _ in
            askBeforeDeleting = MultiDeletionConfirmation.isEnabled(AppModel.defaults)
        }
        .onChange(of: model.language) { model.saveSettings() }
        .onChange(of: model.appearance) { model.saveSettings() }
        .onChange(of: model.trigger) { model.saveSettings() }
        .onChange(of: model.output) { model.saveSettings() }
        .onChange(of: model.jpgQuality) { model.saveSettings() }
        .onChange(of: model.pdfDPI) { model.saveSettings() }
        .onChange(of: model.loginEnabled) { _, value in model.setLoginItem(value) }
    }

    private static var architecture: String {
        #if arch(arm64)
        "Apple Silicon (arm64)"
        #else
        "Intel (x86_64)"
        #endif
    }
    private func copy(_ ru: String, _ en: String) -> String { model.language == "ru" ? ru : en }
    private func navigate(to next: SettingsSection) {
        let sections = SettingsSection.allCases
        guard next != section, let from = sections.firstIndex(of: section), let to = sections.firstIndex(of: next) else { return }
        animateSection = !reduceMotion && !MultiMotion.keyboard
        direction = to > from ? 1 : -1
        if section == .history { historyQuery = "" }
        section = next
    }

    private var sectionSubtitle: String {
        switch section {
        case .general: return copy("запуск и управление из Finder", "startup and Finder controls")
        case .files: return copy("папка для копий и качество изображений", "output folder and image quality")
        case .appearance: return copy("тема и язык приложения", "app theme and language")
        case .notifications: return copy("баннеры macOS и результаты в окне", "macOS banners and in-app results")
        case .history: return copy("последние операции на этом Mac", "recent operations on this Mac")
        case .about: return copy("версия и обновления MultiShift", "MultiShift version and updates")
        }
    }

    private var general: some View {
        Group {
            SettingsGroup {
                SettingsToggleRow(title: copy("включить multishift", "enable multishift"),
                    detail: copy("перетащите файл на значок в строке меню", "drop a file on the menu bar icon"),
                    isOn: Binding(get: { model.enabled }, set: { model.delegate?.updateEnabled($0) }))
                Divider()
                SettingsToggleRow(title: model.text("Open MultiShift at login"),
                    detail: copy("значок появится в строке меню при входе в macOS", "show the menu bar icon when you sign in"),
                    isOn: $model.loginEnabled)
            }
            SettingsGroup {
                HStack(spacing: 12) {
                    Label(model.text("Open the menu with"), systemImage: "keyboard")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 4)
                    Keycap(text: model.trigger == "ctrl" ? "⌃" : model.trigger == "alt" ? "⌥" : "⇧", active: true)
                        .accessibilityHidden(true)
                    MultiNativePopUp(title: model.text("Open the menu with"), selection: $model.trigger,
                        options: [.init("Shift", "shift"), .init("Control", "ctrl"), .init("Option", "alt")])
                        .frame(width: 108, height: 28)
                }
                Text(copy("при перетаскивании файла удерживайте клавишу, чтобы открыть круговое меню. нажмите её ещё раз для выбора инструментов.",
                          "hold the key while dragging a file to open the radial menu. press it again to switch to tools."))
                    .font(.system(size: 12)).foregroundStyle(secondaryInk).fixedSize(horizontal: false, vertical: true)
            }
            deletionConfirmationCard
            reassurance
        }
    }
    private var files: some View {
        Group {
            SettingsGroup {
                VStack(alignment: .leading, spacing: 10) {
                    Label(model.text("Save results"), systemImage: "folder").font(.system(size: 13, weight: .semibold))
                    MultiNativePopUp(title: model.text("Save results"), selection: $model.output, options: [
                        .init(model.text("Next to the original"), "next"),
                        .init(model.text("In a MultiShift folder"), "folder"),
                        .init(copy("выбранная папка", "chosen folder"), "custom")])
                        .frame(height: 28)
                    Text(model.output == "folder"
                        ? copy("для каждой исходной папки MultiShift создаёт свою подпапку с копиями.", "each source folder gets its own MultiShift subfolder for copies.")
                        : model.output == "next"
                            ? copy("готовые копии сохраняются в той же папке, где находится исходный файл.", "completed copies are saved in the same folder as each original.")
                            : copy("все готовые копии сохраняются в выбранной папке.", "all completed copies are saved in the chosen folder."))
                        .font(.system(size: 12)).foregroundStyle(secondaryInk).fixedSize(horizontal: false, vertical: true)
                    if model.output == "custom" {
                        Text(model.customOutputPath.isEmpty ? copy("папка ещё не выбрана", "no folder selected") : model.customOutputPath)
                            .font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            MultiNativeAction(title: copy("выбрать папку…", "choose folder…"), action: model.chooseOutputFolder)
                            MultiNativeAction(title: copy("открыть в finder", "open in finder"), action: model.showOutputFolder)
                                .disabled(model.customOutputPath.isEmpty)
                        }
                    }

                }
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label(model.text("JPG / WebP quality"), systemImage: "slider.horizontal.3")
                        Spacer()
                        Text("\(model.jpgQuality)%").monospacedDigit().foregroundStyle(secondaryInk)
                    }.font(.system(size: 12))
                    Slider(value: Binding(get: { Double(model.jpgQuality) }, set: { model.jpgQuality = Int($0.rounded()) }), in: 60...100)
                        .accessibilityLabel(model.text("JPG / WebP quality"))
                }
                Divider()
                SettingsRow(model.text("PDF image resolution"), icon: "doc.richtext") {
                    MultiNativePopUp(title: model.text("PDF image resolution"), selection: $model.pdfDPI,
                        options: [.init("150 dpi", 150), .init("200 dpi", 200), .init("300 dpi", 300)])
                        .frame(width: 120, height: 28)
                }
            }
            reassurance
        }
    }
    private var appearance: some View {
        Group {
            SettingsGroup {
                HStack(spacing: 10) {
                    themeOption("system", title: model.text("System"), symbol: "circle.lefthalf.filled")
                    themeOption("light", title: model.text("Light"), symbol: "sun.max")
                    themeOption("dark", title: model.text("Dark"), symbol: "moon")
                }
                Divider()
                SettingsRow(model.text("Language"), icon: "character.bubble") {
                    MultiNativePopUp(title: model.text("Language"), selection: $model.language,
                        options: [.init(model.text("Russian"), "ru"), .init(model.text("English"), "en")])
                        .frame(width: 150, height: 28)
                }
            }
            Text(copy("новый язык окна обновления применяется после перезапуска приложения.", "restart the app to apply the new language to update dialogs."))
                .font(.system(size: 12)).foregroundStyle(secondaryInk).fixedSize(horizontal: false, vertical: true)
            Text(copy("анимации и прозрачность зависят от настроек универсального доступа macOS.", "motion and transparency follow macos accessibility settings."))
                .font(.system(size: 12)).foregroundStyle(secondaryInk).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func themeOption(_ value: String, title: String, symbol: String) -> some View {
        MultiThemeChoiceView(value: value, title: title, selection: $model.appearance)
            .frame(maxWidth: .infinity).frame(height: 98)
    }
    private var notifications: some View {
        Group {
            SettingsGroup {
                SettingsToggleRow(title: copy("показывать уведомления", "show notifications"),
                    detail: copy("системные баннеры о завершении фоновых операций", "system banners when background operations finish"),
                    isOn: $model.notificationsEnabled)
                Divider()
                SettingsValueRow(title: model.text("Permission"), value: model.notificationPermission)
                Divider()
                SettingsValueRow(title: model.text("Last send"), value: model.notificationLastResult.isEmpty ? model.text("Not sent") : model.notificationLastResult)
                Divider()
                HStack(spacing: 8) {
                    MultiNativeAction(title: model.text("Test notification"), action: model.testNotification)
                        .disabled(!model.notificationsEnabled)
                    MultiNativeAction(title: model.text("Open macOS settings"), action: model.openNotificationSettings)
                }
            }
            SettingsGroup {
                SettingsToggleRow(title: copy("показывать результаты в окне", "show results in the window"),
                    detail: copy("карточку готовой операции можно закрыть. история и файлы сохраняются.", "dismiss a finished operation with the close button. history and files are kept."),
                    isOn: $model.showResultBanner)
            }
            Text(model.text("macOS may hide banners during Focus or screen sharing. Operation results remain available in MultiShift."))
                .font(.system(size: 12)).foregroundStyle(secondaryInk).fixedSize(horizontal: false, vertical: true)
        }
    }
    private var about: some View {
        Group {
            SettingsGroup {
                HStack(spacing: 12) {
                    AppMark(size: 40)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("multishift").font(.system(size: 17, weight: .semibold)).tracking(-0.3)
                        Text("\(model.text("Version")) \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))")
                            .font(.system(size: 12)).foregroundStyle(secondaryInk)
                    }
                    Spacer()
                }.padding(.vertical, 2)
                Divider()
                MultiDisclosure(title: copy("техническая информация", "technical information")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(copy("MultiShift обрабатывает файлы на этом Mac и сохраняет результат в новой копии.", "files are processed locally. originals are preserved and results are created as copies."))
                        Text(copy("движок: ", "engine: ") + (Bundle.main.infoDictionary?["MultiShiftEngineVersion"] as? String ?? "—"))
                        Text(copy("система: macOS ", "system: macOS ") + ProcessInfo.processInfo.operatingSystemVersionString)
                        Text(copy("архитектура: ", "architecture: ") + Self.architecture)
                        Text(copy("приложение: ", "application: ") + Bundle.main.bundleURL.path)
                        Text(copy("данные: ", "data: ") + (MultiAuditEnvironment.root?.path ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/MultiShift").path))
                        Text(copy("сборка: ", "build: ") + (Bundle.main.infoDictionary?["MultiShiftBuildID"] as? String ?? "—"))
                            .font(.system(size: 10, design: .monospaced))
                        Text(copy("обновления: Sparkle · установка после подтверждения", "updates: Sparkle · installation requires confirmation"))
                    }.font(.system(size: 12)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                }.font(.system(size: 12)).foregroundStyle(secondaryInk)
            }
            SettingsGroup { UpdateSettingsView(russian: model.language == "ru") }
            reassurance
        }
    }
    private var history: some View {
        let results = model.recent.filter { $0.matchesSearch(historyQuery) }
        return Group {
            if model.recent.isEmpty {
                SettingsGroup {
                    VStack(spacing: 10) {
                        Image(systemName: "clock.arrow.circlepath").font(.system(size: 28))
                            .foregroundStyle(secondaryInk).accessibilityHidden(true)
                        Text(model.text("No recent operations")).font(.system(size: 15, weight: .semibold))
                        Text(copy("выберите файл, чтобы преобразовать его или отредактировать копию.",
                                  "choose a file to convert it or edit a copy."))
                            .font(.system(size: 12)).foregroundStyle(secondaryInk)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        Button(model.text("Open files…")) { model.delegate?.openFiles() }
                            .buttonStyle(MonoButtonStyle(primary: true)).padding(.top, 4)
                    }
                    .padding(.vertical, 16).frame(maxWidth: .infinity)
                }
            } else {
                ShiftSearchField(title: copy("имя файла, действие или статус", "file name, action or status"),
                                 clearTitle: copy("очистить поиск", "clear search"),
                                 query: $historyQuery, focused: $historySearchFocused)
                if results.isEmpty {
                    Text(copy("совпадений нет. измените запрос или очистите поиск.", "no matches. change or clear your search."))
                        .font(.body).foregroundStyle(secondaryInk)
                } else { historyRecords(results) }
                if historyQuery.isEmpty { historyFooter }
            }
        }
    }

    private func historyRecords(_ results: [RecentOperation]) -> some View {
        SettingsGroup {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(results.enumerated()), id: \.element.id) { index, record in
                    if index > 0 { Divider() }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 10) {
                            if record.status == .running {
                                ProgressView().controlSize(.small).padding(.top, 2)
                            } else {
                                Image(systemName: record.status.symbol).font(.system(size: 14)).foregroundStyle(graphite).padding(.top, 1)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text("\(record.actionTitle.lowercased()) · \(record.title.lowercased())")
                                        .font(.system(size: 13, weight: .semibold))
                                    Spacer(minLength: 8)
                                    Text(record.date.formatted(date: .omitted, time: .shortened))
                                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(secondaryInk)
                                }
                                if let firstInput = record.inputNames.first {
                                    let suffix = record.inputNames.count > 1 ? " (+\(record.inputNames.count - 1))" : ""
                                    Text(firstInput + suffix).help(record.inputNames.joined(separator: "\n"))
                                        .font(.system(size: 12)).foregroundStyle(graphite)
                                        .lineLimit(1).truncationMode(.middle)
                                }
                                if !record.detail.isEmpty {
                                    Text(record.detail).help(record.detail)
                                        .font(.system(size: 12)).foregroundStyle(secondaryInk)
                                        .lineLimit(2)
                                }
                            }
                        }
                        HStack(spacing: 8) {
                            if record.status == .running {
                                Button(model.text("Stop")) { model.cancelOperation(id: record.id) }
                                    .buttonStyle(MonoButtonStyle())
                            } else {
                                if let firstOut = record.outputPaths.first {
                                    Button(model.text("Open")) { model.openOutput(at: firstOut) }
                                        .buttonStyle(MonoButtonStyle())
                                    Button(model.text("Show in Finder")) { model.showPathsInFinder(record.outputPaths) }
                                        .buttonStyle(MonoButtonStyle())
                                }
                                if record.canUndo {
                                    Button(model.text("Undo")) { model.undoOperation(id: record.id) }
                                        .buttonStyle(MonoButtonStyle())
                                }
                                Spacer(minLength: 0)
                                Button(copy("подробности", "details")) {
                                    model.delegate?.openOperationDetails(id: record.id)
                                }.buttonStyle(MonoButtonStyle())
                            }
                        }
                    }
                }
            }
        }
    }

    private var historyFooter: some View {
        HStack {
            Text(model.text("Operation history is stored on this Mac."))
                .font(.system(size: 12)).foregroundStyle(secondaryInk)
            Spacer()
            if model.recent.contains(where: \.canDeleteFromHistory) {
                MultiNativeAction(title: model.text("Clear history")) {
                    model.delegate?.clearHistoryWithConfirmation()
                }
            }
        }
    }
    private var deletionConfirmationCard: some View {
            SettingsGroup {
                SettingsToggleRow(
                    title: copy("подтверждать удаление из истории", "confirm removal from history"),
                    detail: copy("удаляется только запись. файлы остаются на месте.",
                                 "only the history entry is removed. files stay in place."),
                    isOn: Binding(
                        get: { askBeforeDeleting },
                        set: { value in
                            askBeforeDeleting = value
                            MultiDeletionConfirmation.setEnabled(value, defaults: AppModel.defaults)
                        }
                    )
                )
            }
    }

    private var reassurance: some View {
        Label(model.text("All operations make a copy. Originals are preserved."), systemImage: "checkmark.shield")
            .font(.system(size: 12)).foregroundStyle(secondaryInk).fixedSize(horizontal: false, vertical: true)
    }
}

private struct SettingsGroup<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: MultiInterfaceMetrics.cardPadding) { content }
            .padding(MultiInterfaceMetrics.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .monoSurface()
            .background {
                if ProcessInfo.processInfo.environment["MULTI_ECOSYSTEM_REVIEW"] != nil {
                    MultiMeasurement(kind: "card", radius: MultiInterfaceMetrics.Radius.lg)
                }
            }
    }
}

/// One native switch row for General and Notifications, including its trailing alignment.
struct SettingsToggleRow: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: $isOn)
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                .accessibilityLabel(title)
        }
    }
}

private struct SettingsRow<Control: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let control: Control
    init(_ title: String, icon: String, @ViewBuilder control: () -> Control) {
        self.title = title; self.icon = icon; self.control = control()
    }
    var body: some View {
        HStack(spacing: 12) {
            Label(title, systemImage: icon).font(.system(size: 12))
            Spacer(minLength: 14)
            control
        }.frame(minHeight: 28)
    }
}

private struct SettingsValueRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
            Spacer(minLength: 12)
            Text(value)
                .foregroundStyle(secondaryInk)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .font(.system(size: 12))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

struct WheelView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var wheel: WheelPresentation
    let geometry: WheelGeometry
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    private var circleInk: Color { Color(nsColor: MultiDesign.ink) }
    private var secondaryInk: Color { Color(nsColor: MultiDesign.secondary) }
    private var lineWidth: CGFloat { model.increaseContrast ? 1.5 : 1 / max(1, displayScale) }
    private var selected: ActionItem? {
        wheel.selectedIndex.flatMap { wheel.items.indices.contains($0) ? wheel.items[$0] : nil }
    }

    var body: some View {
        ZStack {
            Circle()
                // A solid neutral surface keeps small labels readable over every desktop.
                .fill(Color(nsColor: MultiDesign.card))
                .overlay(Circle().strokeBorder(circleInk.opacity(model.increaseContrast ? 0.6 : 0.16), lineWidth: lineWidth))
                .frame(width: geometry.outerRadius * 2, height: geometry.outerRadius * 2)
                .shadow(color: .black.opacity(0.16), radius: 12, x: 0, y: 4)
            ForEach(Array(wheel.items.enumerated()), id: \.element.id) { index, item in
                let angle = geometry.angle(for: index, count: wheel.items.count)
                let halfStep = Double.pi / Double(max(1, wheel.items.count))
                WheelSector(start: angle - halfStep, end: angle + halfStep, geometry: geometry)
                    .fill(circleInk.opacity(wheel.selectedIndex == index ? (model.increaseContrast ? 0.22 : 0.12) : 0))
                    .animation(reduceMotion ? nil : .easeOut(duration: MultiInterfaceMetrics.hoverDuration), value: wheel.selectedIndex)
                Path { path in
                    path.move(to: geometry.point(angle: angle - halfStep, radius: geometry.cancelRadius))
                    path.addLine(to: geometry.point(angle: angle - halfStep, radius: geometry.outerRadius))
                }
                .stroke(circleInk.opacity(model.increaseContrast ? 0.5 : 0.12), lineWidth: lineWidth)
                VStack(spacing: 6) {
                    Image(systemName: item.symbol).font(.system(size: 18, weight: .medium)).frame(height: 22)
                    Text(item.shortTitle.lowercased()).font(.system(size: 11, weight: .medium))
                        .lineLimit(2).multilineTextAlignment(.center)
                }
                .foregroundStyle(wheel.selectedIndex == index ? circleInk : secondaryInk)
                .frame(width: 72, height: 52)
                .position(geometry.point(angle: angle, radius: geometry.labelRadius))
                .accessibilityLabel("\(item.title). \(item.hint)")
                .accessibilityAddTraits(wheel.selectedIndex == index ? .isSelected : [])
            }
            VStack(spacing: 4) {
                Text(wheel.mode == "tools" ? model.text("Tools") : model.text("Formats"))
                    .font(.system(size: 9, weight: .medium)).foregroundStyle(secondaryInk)
                if let selected {
                    Image(systemName: selected.symbol).font(.system(size: 16, weight: .medium))
                    Text(selected.title.lowercased()).font(.system(size: 12, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.85)
                    if !selected.hint.isEmpty {
                        Text(selected.hint.lowercased()).font(.system(size: 9.5))
                            .lineLimit(2).multilineTextAlignment(.center).foregroundStyle(secondaryInk)
                    }
                } else {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .medium))
                    Text(model.language == "ru" ? "отменить" : "cancel").font(.system(size: 11, weight: .medium))
                    if wheel.hasTools {
                        Text("\(wheel.triggerLabel) \(wheel.mode == "tools" ? model.text("Formats") : model.text("Tools"))")
                            .font(.system(size: 9.5)).foregroundStyle(secondaryInk).lineLimit(1)
                    } else {
                        Text("esc").font(.system(size: 9.5)).foregroundStyle(secondaryInk)
                    }
                }
                if wheel.fileCount > 1 {
                    Text(model.language == "ru" ? "\(wheel.fileCount) ф." : "\(wheel.fileCount) files")
                        .font(.system(size: 9, weight: .medium)).monospacedDigit()
                        .foregroundStyle(secondaryInk)
                }
            }
            .padding(.horizontal, 10)
            .foregroundStyle(circleInk)
            .frame(width: geometry.cancelRadius * 2, height: geometry.cancelRadius * 2)
            .background(Color(nsColor: MultiDesign.canvas), in: Circle())
            .overlay(Circle().strokeBorder(circleInk.opacity(model.increaseContrast ? 0.6 : 0.16), lineWidth: lineWidth))
            .position(geometry.center)
            .accessibilityLabel(model.language == "ru" ? "отменить, escape" : "cancel, escape")
        }
        .frame(width: geometry.diameter, height: geometry.diameter)
        .scaleEffect(reduceMotion || wheel.isPresented ? 1 : 0.97)
        .opacity(wheel.isPresented ? 1 : 0)

        .onChange(of: reduceMotion) { _, reduced in
            if reduced { var transaction = Transaction(); transaction.disablesAnimations = true
                withTransaction(transaction) { wheel.isPresented = true }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.text("Choose an action"))
    }
}

private struct WheelSector: Shape {
    let start: Double
    let end: Double
    let geometry: WheelGeometry
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: geometry.point(angle: start, radius: geometry.cancelRadius))
        path.addLine(to: geometry.point(angle: start, radius: geometry.outerRadius))
        path.addArc(center: geometry.center, radius: geometry.outerRadius,
                    startAngle: .radians(start), endAngle: .radians(end), clockwise: false)
        path.addLine(to: geometry.point(angle: end, radius: geometry.cancelRadius))
        path.addArc(center: geometry.center, radius: geometry.cancelRadius,
                    startAngle: .radians(end), endAngle: .radians(start), clockwise: true)
        path.closeSubpath()
        return path
    }
}

struct ActionChooserView: View {
    @ObservedObject var model: AppModel
    let files: [URL]
    let close: () -> Void
    @Namespace private var highlight
    @State private var animateMode = false
    @State private var mode = "convert"
    @State private var query = ""
    @State private var selection = 0
    @FocusState private var chooserFocused: Bool
    @FocusState private var searchFocused: Bool

    private var formatItems: [ActionItem] { model.actions(for: files, mode: nil) }
    private var toolItems: [ActionItem] { model.actions(for: files, mode: "tools") }
    private var hasTools: Bool { !toolItems.isEmpty }
    private var baseItems: [ActionItem] { mode == "tools" && hasTools ? toolItems : formatItems }
    private var items: [ActionItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return baseItems }
        return baseItems.filter {
            $0.title.lowercased().contains(needle) || $0.shortTitle.lowercased().contains(needle) || $0.hint.lowercased().contains(needle)
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var russian: Bool { model.language == "ru" }

    private func actionRow(_ item: ActionItem, at index: Int) -> some View {
        let selected = index == selection
        return Button {
            withAnimation(reduceMotion || MultiMotion.keyboard ? nil : ShiftMotion.selection) {
                selection = index
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: item.symbol).font(.system(size: 16, weight: .medium))
                    .frame(width: 32, height: 32)
                    .foregroundStyle(selected ? Mono.card : graphite)
                    .background(selected ? graphite : Mono.inset,
                                in: RoundedRectangle(cornerRadius: MultiInterfaceMetrics.Radius.sm, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.isTool ? item.title : item.title.uppercased())
                        .font(.system(size: 13, weight: .semibold))
                    if !item.hint.isEmpty {
                        Text(item.hint).font(.system(size: 12)).foregroundStyle(secondaryInk)
                    }
                }
                Spacer()
                Group {
                    if selected {
                        Keycap(text: "↩")
                    } else if query.isEmpty && index < 9 {
                        Text(String(index + 1)).font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(secondaryInk)
                    }
                }
                .frame(width: 28).accessibilityHidden(true)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(ActionRowStyle(selected: selected, highlight: highlight))
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.select(item, files: files); close() })
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.title). \(item.hint)")
        .accessibilityHint(model.text("Press Return or double-click to open."))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var emptyMessage: String {
        if !query.isEmpty {
            return russian ? "совпадений нет. измените запрос или очистите поиск." : "no matches. change or clear your search."
        }
        return model.text("This file type is not supported.") + " " +
            (russian ? "выберите другой файл." : "choose a different file.")
    }

    private var actionList: some View {
        let visible = items
        return ScrollViewReader { proxy in
            ZStack(alignment: .top) {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, item in
                            actionRow(item, at: index).id(item.id)
                        }
                        if visible.isEmpty {
                            Text(emptyMessage).font(.body).foregroundStyle(secondaryInk)
                                .multilineTextAlignment(.center).padding(24)
                        }
                    }.padding(6).overlayScrollbars()
                }
                .id(mode)
                .transition(ShiftMotion.pageTransition(direction: mode == "tools" ? 1 : -1,
                                                       reduced: reduceMotion || !animateMode))
            }
            .animation(reduceMotion || !animateMode ? nil : ShiftMotion.page, value: mode)
            .monoSurface()
            .clipShape(RoundedRectangle(cornerRadius: MultiInterfaceMetrics.Radius.lg, style: .continuous))
            .onChange(of: selection) {
                guard visible.indices.contains(selection) else { return }
                // Never re-center a row under the pointer between clicks.
                withAnimation(nil) { proxy.scrollTo(visible[selection].id) }
            }
            .onChange(of: query) {
                if let first = visible.first { withAnimation(nil) { proxy.scrollTo(first.id, anchor: .top) } }
            }
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                AppMark(size: 38)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.text("Choose an action")).font(.system(size: 22, weight: .semibold)).tracking(-0.45)
                        .accessibilityAddTraits(.isHeader)
                    let fileSummary = files.count > 1
                        ? "\(files.count) · " + files.map(\.lastPathComponent).joined(separator: ", ")
                        : (files.first?.lastPathComponent ?? "")
                    Text(fileSummary)
                        .font(.system(size: 12)).foregroundStyle(secondaryInk).lineLimit(1).truncationMode(.middle)
                        .help(fileSummary)
                }
                Spacer(minLength: 0)
            }
            if hasTools {
                Picker("", selection: Binding(get: { mode }, set: { next in
                    animateMode = !reduceMotion && !MultiMotion.keyboard
                    mode = next
                })) {
                    Text(model.text("Formats")).tag("convert")
                    Text(model.text("Tools")).tag("tools")
                }.pickerStyle(.segmented).labelsHidden().controlSize(.large)
                    .accessibilityLabel(russian ? "группа действий" : "action group")
            }
            if !baseItems.isEmpty {
                ShiftSearchField(title: model.text("Search actions…"),
                                 clearTitle: russian ? "очистить поиск" : "clear search",
                                 query: $query, focused: $searchFocused, submit: openSelection)
            }
            actionList
            HStack(spacing: 5) {
                Keycap(text: "↑"); Keycap(text: "↓")
                Text(russian ? "выбор" : "select").font(.system(size: 11)).foregroundStyle(secondaryInk)
                if hasTools {
                    Keycap(text: "⇥").padding(.leading, 6)
                    Text(russian ? "раздел" : "group").font(.system(size: 11)).foregroundStyle(secondaryInk)
                }
                Spacer()
                Button(model.text("Cancel"), action: close).buttonStyle(MonoButtonStyle()).keyboardShortcut(.cancelAction)
                Button(model.text("Open"), action: openSelection).buttonStyle(MonoButtonStyle(primary: true))
                    .disabled(items.isEmpty).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 520, height: 500)
        .background(Mono.canvas).foregroundStyle(graphite).tint(Color(nsColor: MultiDesign.accent))

        .focusable().focused($chooserFocused)
        .onAppear { chooserFocused = true }
        .onReceive(NotificationCenter.default.publisher(for: .multiFindAction)) { _ in
            if !baseItems.isEmpty { searchFocused = true }
        }
        .onKeyPress(.downArrow) { selection = min(selection + 1, max(0, items.count - 1)); return .handled }
        .onKeyPress(.upArrow) { selection = max(selection - 1, 0); return .handled }
        .onKeyPress(.tab) {
            guard hasTools else { return .ignored }
            animateMode = false
            mode = mode == "convert" ? "tools" : "convert"
            return .handled
        }
        .onKeyPress(.leftArrow) {
            guard !searchFocused, hasTools else { return .ignored }
            animateMode = false
            mode = "convert"; return .handled
        }
        .onKeyPress(.rightArrow) {
            guard !searchFocused, hasTools else { return .ignored }
            animateMode = false
            mode = "tools"; return .handled
        }
        .onKeyPress(.return) { openSelection(); return .handled }
        .onKeyPress(.escape) {
            if !query.isEmpty { query = ""; return .handled }
            close(); return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "123456789")) { press in
            guard !searchFocused, query.isEmpty, let digit = Int(press.characters), digit >= 1, items.indices.contains(digit - 1) else {
                return .ignored
            }
            selection = digit - 1
            openSelection()
            return .handled
        }
        .onChange(of: mode) { selection = 0 }
        .onChange(of: query) { selection = 0 }
    }

    private func openSelection() {
        guard items.indices.contains(selection) else { return }
        model.select(items[selection], files: files); close()
    }

}

struct OperationDetailsView: View {
    @ObservedObject var model: AppModel
    let operation: RecentOperation
    let showInFinder: () -> Void
    let undo: () -> Void
    let delete: () -> Void

    private var current: RecentOperation { model.operation(id: operation.id) ?? operation }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(current.title.lowercased(), systemImage: statusSymbol)
                            .font(.system(.title2, weight: .semibold))
                            .foregroundStyle(graphite)
                        Text(current.actionTitle.lowercased()).font(.system(.body, weight: .medium))
                        Text(detailCopy).font(.body).foregroundStyle(secondaryInk)
                        if let delivery = current.notificationDelivery {
                            Text("\(model.text("Notifications")): \(delivery.lowercased())")
                                .font(.footnote).foregroundStyle(secondaryInk)
                        }
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).monoSurface()
                    VStack(alignment: .leading, spacing: 10) {
                        Text(model.text("Input files")).font(.headline)
                        ForEach(Array(current.inputNames.enumerated()), id: \.offset) { _, name in
                            Label(name, systemImage: "doc")
                                .font(.body)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !current.outputPaths.isEmpty {
                            Text(model.text("Output files")).font(.headline).padding(.top, 8)
                            ForEach(Array(current.outputPaths.enumerated()), id: \.offset) { _, path in
                                Label(URL(fileURLWithPath: path).lastPathComponent, systemImage: "doc.badge.arrow.up")
                                    .font(.body)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .help(path)
                            }
                        }
                        ForEach(Array((current.failures ?? []).enumerated()), id: \.offset) { _, failure in
                            VStack(alignment: .leading, spacing: 3) {
                                Text([failure.fileName, failure.stage, failure.code].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.system(size: 12, weight: .medium)).foregroundStyle(graphite)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(failure.message).font(.system(size: 12)).foregroundStyle(secondaryInk)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).monoSurface()
                }
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .overlayScrollbars()
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Text(model.text("Operation history is stored on this Mac."))
                    .font(.footnote).foregroundStyle(secondaryInk)
                if current.status == .running {
                    Button(model.text("Stop")) { model.cancelOperation(id: current.id) }
                        .buttonStyle(MonoButtonStyle())
                } else if let first = current.outputPaths.first {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            historyActions
                            Spacer(minLength: 0)
                            outputActions(first)
                        }
                        VStack(spacing: 8) {
                            historyActions.frame(maxWidth: .infinity, alignment: .leading)
                            outputActions(first).frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                } else {
                    historyActions
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .frame(minWidth: 520, minHeight: 380)
        .background(Mono.canvas).tint(Color(nsColor: MultiDesign.accent))
    }

    private var historyActions: some View {
        HStack(spacing: 8) {
            Button(model.language == "ru" ? "удалить из истории" : "delete from history", action: delete)
                .buttonStyle(MonoButtonStyle())
                .help(model.language == "ru" ? "файлы сохранятся" : "keeps the files")
            if current.canUndo {
                Button(model.text("Undo"), action: undo)
                    .buttonStyle(MonoButtonStyle())
                    .help(model.language == "ru" ? "переместить результаты в Корзину" : "move output files to Trash")
            }
        }
    }

    private func outputActions(_ first: String) -> some View {
        HStack(spacing: 8) {
            Button(model.text("Show in Finder"), action: showInFinder)
                .buttonStyle(MonoButtonStyle())
            Button(model.text("Open")) { model.openOutput(at: first) }
                .buttonStyle(MonoButtonStyle(primary: true))
                .keyboardShortcut(.defaultAction)
                .help(URL(fileURLWithPath: first).lastPathComponent)
        }
    }

    private var detailCopy: String {
        // Engine diagnostics can contain source paths unavailable in old history
        // records. They are technical data, not owned interface copy.
        if current.status == .failed || current.status == .partial || current.status == .undoFailed {
            return current.detail
        }
        return interfaceCopy(current.detail, preserving: current.inputNames + current.outputPaths
                             + current.outputPaths.map { URL(fileURLWithPath: $0).lastPathComponent })
    }

    private var statusSymbol: String {
        switch current.status {
        case .completed: return "checkmark.circle.fill"
        case .partial: return "exclamationmark.circle.fill"
        case .failed, .undoFailed: return "xmark.circle.fill"
        case .cancelled: return "xmark.circle"
        case .undone: return "arrow.uturn.backward.circle.fill"
        case .running: return "clock"
        }
    }
}

extension Notification.Name {
    static let multiSidebarToggle = Notification.Name("multi.settings.sidebar.toggle")
    static let multiFindAction = Notification.Name("multi.chooser.find")
    static let multiFindOperation = Notification.Name("multi.history.find")
    static let multiOpenHistory = Notification.Name("multi.settings.open.history")
}
