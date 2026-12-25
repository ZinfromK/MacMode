import AppKit

struct Failure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func run(_ path: String, _ arguments: [String]) throws -> String {
    let task = Process(), pipe = Pipe()
    task.executableURL = URL(fileURLWithPath: path)
    task.arguments = arguments
    task.standardOutput = pipe
    task.standardError = pipe
    try task.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    let output = String(decoding: data, as: UTF8.self)
    guard task.terminationStatus == 0 else { throw Failure(message: output) }
    return output
}

struct PowerState {
    let awake: Bool
    let amphetamineActive: Bool

    init() throws {
        let output = try run("/usr/bin/pmset", ["-g"])
        let lines = output.split(separator: "\n")
        if let line = lines.first(where: { $0.split(whereSeparator: { $0.isWhitespace }).first == "SleepDisabled" }) {
            guard let flag = line.split(whereSeparator: { $0.isWhitespace }).last, flag == "1" || flag == "0" else {
                throw Failure(message: L("잠자기 설정값을 읽을 수 없어요.", "Cannot read the sleep setting."))
            }
            awake = flag == "1"
        } else {
            guard output.contains("System-wide power settings:") else { throw Failure(message: L("전원 설정을 읽을 수 없어요.", "Cannot read power settings.")) }
            awake = false
        }
        amphetamineActive = lines.contains { $0.contains("sleep prevented by") && $0.contains("Amphetamine") }
    }
}

final class MacModeApp: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let battery = BatteryPanel()
    let airPods = AirPodsPanel()
    let priority = NSMenuItem(title: L("AirPods · 아이폰 우선", "AirPods · Prefer iPhone"), action: #selector(togglePriority), keyEquivalent: "")
    private var layout: NSStackView!
    private var fitting = false
    let lidModes = NSSegmentedControl(labels: [L("잠자기 허용", "Allow Sleep"), L("계속 실행", "Stay Awake")], trackingMode: .selectOne, target: nil, action: #selector(selectLidMode))
    let menu = NSMenu()
    var item: NSStatusItem!
    var window: NSWindow!
    private var lidTitle = ""
    let timerText = NSTextField(labelWithString: "")
    let otherApp = NSTextField(labelWithString: "")
    let symbol = NSImageView()
    let duration = NSPopUpButton()
    let keep = NSMenuItem(title: L("시간 제한 없이 계속 실행", "Stay awake until turned off"), action: #selector(keepAwake), keyEquivalent: "")
    let sleep = NSMenuItem(title: L("지금 잠자기 허용", "Allow sleep now"), action: #selector(allowSleep), keyEquivalent: "")
    var poll: Timer?
    private let language = NSPopUpButton()
    private let start = NSButton(title: L("타이머 시작", "Start Timer"), target: nil, action: #selector(startTimer))
    private let tip = NSTextField(wrappingLabelWithString: "")
    private var hardwareOK = false
    private var hasLock = FileManager.default.isExecutableFile(atPath: "/usr/bin/lockf")
    private let setupKey = "guideDismissed"
    private let intro = NSTextField(wrappingLabelWithString: L(
        "먼저 5분 타이머로 확인해 보세요. 관리자 승인을 마치면 덮개를 닫아도 작업을 계속할 수 있어요. 타이머가 끝나면 잠자기를 다시 허용해요.",
        "Try a 5-minute timer first. After administrator approval, close the lid and check your task. When time runs out, macOS can sleep again."))
    private let introClose = NSButton(title: L("알겠어요", "Got it"), target: nil, action: #selector(dismissIntro))
    private var introRow: NSStackView!
    var onLanguageChange: (() -> Void)?

    func stop() {
        poll?.invalidate()
        battery.onUpdate = nil
        airPods.changed = nil
        airPods.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NSStatusBar.system.removeStatusItem(item)
        window.orderOut(nil)
        window.close()
    }

    @objc func switchLanguage() {
        guard AppLanguage.allCases.indices.contains(language.indexOfSelectedItem), !battery.changing else { return }
        let choice = AppLanguage.allCases[language.indexOfSelectedItem]
        guard choice != AppLanguage.current else { return }
        AppLanguage.current = choice
        onLanguageChange?()
    }

    @objc func dismissIntro() {
        UserDefaults.standard.set(true, forKey: setupKey)
        introRow.isHidden = true
        adjustHeight()
    }
    @objc func openGuide() { NSWorkspace.shared.open(URL(string: Links.guide)!) }
    @objc func feedback() { NSWorkspace.shared.open(URL(string: Links.feedback)!) }
    @objc func resetTimer() {
        let a = NSAlert()
        a.messageText = L("타이머 도우미를 제거할까요?", "Remove the timer helper?")
        a.informativeText = L("모든 전원 모드에서 잠자기를 허용하고 타이머를 취소합니다. 다음에 타이머를 쓰면 다시 설치돼요.", "Allow system sleep on all power sources, cancel any timer and remove its launch daemon. Starting a new timer reinstalls it.")
        a.addButton(withTitle: L("잠자기 허용 및 제거", "Allow Sleep and Remove"))
        a.addButton(withTitle: L("취소", "Cancel")).keyEquivalent = "\u{1b}"
        if a.runModal() == .alertFirstButtonReturn { apply(keepAwake: false, minutes: nil, removing: true) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let systemMenu = NSMenu()
        let appEntry = NSMenuItem()
        systemMenu.addItem(appEntry)
        let appMenu = NSMenu(title: "MacMode")
        appEntry.submenu = appMenu
        appMenu.addItem(withTitle: L("MacMode 정보", "About MacMode"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let openWindow = appMenu.addItem(withTitle: L("MacMode 열기", "Open MacMode"), action: #selector(showWindow), keyEquivalent: ",")
        openWindow.target = self
        let close = appMenu.addItem(withTitle: L("창 닫기", "Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        close.target = nil
        appMenu.addItem(withTitle: L("사용법", "User Guide"), action: #selector(openGuide), keyEquivalent: "").target = self
        appMenu.addItem(withTitle: L("피드백 보내기…", "Give Feedback…"), action: #selector(feedback), keyEquivalent: "").target = self
        appMenu.addItem(withTitle: L("타이머 도우미 제거…", "Remove Timer Helper…"), action: #selector(resetTimer), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("MacMode 종료", "Quit MacMode"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        NSApp.mainMenu = systemMenu
        menu.delegate = self
        menu.autoenablesItems = false
        let show = NSMenuItem(title: L("MacMode 열기", "Open MacMode"), action: #selector(showWindow), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        menu.addItem(.separator())
        for entry in [keep, sleep, priority] { entry.target = self; menu.addItem(entry) }
        menu.addItem(.separator())
        let setup = NSMenuItem(title: L("충전 단축어 설정…", "Set up charging…"), action: #selector(BatteryPanel.setupShortcuts), keyEquivalent: "")
        setup.target = battery
        menu.addItem(setup)
        setup.isHidden = !BatteryPanel.supportsLimits
        menu.addItem(withTitle: L("사용법", "User Guide"), action: #selector(openGuide), keyEquivalent: "").target = self
        menu.addItem(withTitle: L("피드백 보내기…", "Give Feedback…"), action: #selector(feedback), keyEquivalent: "").target = self
        let quit = NSMenuItem(title: L("MacMode 종료", "Quit MacMode"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
        item.menu = menu
        createWindow()
        battery.onUpdate = { [weak self] in self?.adjustHeight() }
        battery.startObserving()
        airPods.changed = { [weak self] in self?.updatePriority() }
        airPods.start()
        showWindow()
        poll = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh),
            name: NSWorkspace.didWakeNotification, object: nil)
    }

    func createWindow() {
        let frame = NSRect(x: 0, y: 0, width: Controls.width + 48, height: 400)
        window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "MacMode"
        window.delegate = self
        window.isReleasedWhenClosed = false
        timerText.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        otherApp.font = .systemFont(ofSize: 12)
        otherApp.textColor = .secondaryLabelColor
        otherApp.isHidden = true
        timerText.textColor = .secondaryLabelColor
        timerText.lineBreakMode = .byTruncatingTail
        for minutes in [5, 15, 30] + (1...24).map({ $0 * 60 }) {
            duration.addItem(withTitle: minutes < 60 ? L("\(minutes)분", "\(minutes) min") : L("\(minutes / 60)시간", "\(minutes / 60) hr"))
            duration.lastItem?.tag = minutes
        }
        duration.selectItem(withTag: UserDefaults.standard.bool(forKey: setupKey) ? 120 : 5)
        duration.setAccessibilityLabel(L("계속 실행할 시간", "Stay awake for"))
        start.target = self
        duration.controlSize = .small
        start.controlSize = .small
        lidModes.target = self
        lidModes.setToolTip(L("덮개를 닫았을 때 Mac의 잠자기를 허용해요.", "Allow sleep when the lid closes."), forSegment: 0)
        lidModes.setToolTip(L("덮개를 닫아도 계속 실행해요. 가방에 넣기 전에는 잠자기를 허용하세요.", "Keep running with the lid closed. Allow sleep before packing your Mac."), forSegment: 1)
        let heading = Controls.header("laptopcomputer", L("덮개 동작", "Closing the lid"), .systemOrange, lidModes, symbol: symbol)
        let timedRow = Controls.row([duration, start, Controls.gap(), timerText])
        timerText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        language.addItems(withTitles: [L("시스템 언어", "System"), "한국어", "English"])
        language.selectItem(at: AppLanguage.allCases.firstIndex(of: AppLanguage.current) ?? 0)
        language.setAccessibilityLabel("언어 / Language")
        language.controlSize = .small
        language.target = self
        language.action = #selector(switchLanguage)
        let guide = NSButton(title: L("사용법", "Guide"), target: self, action: #selector(openGuide))
        let contact = NSButton(title: L("피드백", "Feedback"), target: self, action: #selector(feedback))
        contact.toolTip = L("공개 GitHub 이슈 작성 화면을 엽니다. 자동으로 전송하지 않아요.", "Open GitHub’s public issue forms. Nothing is sent automatically.")
        for button in [guide, contact, introClose] { button.controlSize = .small }
        for field in [intro, tip] {
            field.font = .systemFont(ofSize: 12)
            field.textColor = .secondaryLabelColor
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        introClose.target = self
        introClose.setContentCompressionResistancePriority(.required, for: .horizontal)
        intro.preferredMaxLayoutWidth = Controls.width - 90
        tip.preferredMaxLayoutWidth = Controls.width
        introRow = Controls.row([intro, introClose])
        introRow.isHidden = UserDefaults.standard.bool(forKey: setupKey)
        let section = Controls.group([heading, introRow, timedRow, tip, otherApp])
        let footer = Controls.row([Controls.label("Language"), language, Controls.gap(), guide, contact])
        layout = Controls.group([section, Controls.separator(), battery.view, Controls.separator(), airPods.view, Controls.separator(), footer], spacing: 14)
        if let content = window.contentView {
            content.addSubview(layout)
            layout.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                layout.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
                layout.topAnchor.constraint(equalTo: content.topAnchor, constant: 20)
            ])
        }
        adjustHeight()
        window.center()
    }

    private func adjustHeight() {
        guard !fitting, let layout, let content = window.contentView else { return }
        fitting = true
        defer { fitting = false }
        content.layoutSubtreeIfNeeded()
        let height = ceil(layout.fittingSize.height) + 40
        let delta = height - content.bounds.height
        if abs(delta) > 0.5 {
            var frame = window.frame
            frame.size.height += delta
            frame.origin.y -= delta
            window.setFrame(frame, display: true, animate: false)
        }
    }

    @objc private func togglePriority() {
        if !airPods.prefersPhone { NSApp.activate(ignoringOtherApps: true) }
        airPods.toggle()
    }
    private func updatePriority() {
        priority.state = airPods.prefersPhone ? .on : .off
        priority.toolTip = airPods.summary
        item.button?.toolTip = "MacMode · " + lidTitle + " · " + timerText.stringValue + "\nAirPods · " + airPods.summary
        item.button?.image = airPods.prefersPhone ? NSImage(systemSymbolName: "iphone", accessibilityDescription: L("아이폰 우선", "Prefer iPhone")) : nil
        item.button?.imagePosition = airPods.prefersPhone ? .imageLeading : .noImage
    }

    @objc func showWindow() {
        guard window != nil else { return }
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }
    func windowDidBecomeKey(_ notification: Notification) { refresh() }
    func menuNeedsUpdate(_ menu: NSMenu) { refresh() }

    @objc func refresh() {
        battery.refresh()
        let state = try? PowerState()
        let awake = state?.awake
        let end = SleepTimer.deadline
        let title = awake.map { $0 ? L("덮어도 계속 실행", "Stay awake with lid closed") : L("덮으면 잠자기 허용", "Sleep allowed") } ?? L("현재 설정 확인 불가", "Sleep setting unavailable")
        lidModes.selectedSegment = awake.map { $0 ? 1 : 0 } ?? -1
        lidTitle = title
        let icon = awake.map { $0 ? "sun.max.fill" : "moon.fill" } ?? "questionmark.circle"
        symbol.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        symbol.contentTintColor = awake == true ? .systemOrange : .systemIndigo
        if let end {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: L("ko_KR", "en_US"))
            formatter.dateFormat = Calendar.current.isDateInToday(end) ? L("a h:mm", "h:mm a") : L("M월 d일 a h:mm", "MMM d, h:mm a")
            let minutes = max(0, Int(ceil(end.timeIntervalSinceNow / 60)))
            let parts = [minutes >= 60 ? L("\(minutes / 60)시간", "\(minutes / 60) hr") : "", minutes % 60 > 0 ? L("\(minutes % 60)분", "\(minutes % 60) min") : ""].filter { !$0.isEmpty }
            timerText.stringValue = minutes > 0 ? L("\(formatter.string(from: end))까지 · \(parts.joined(separator: " ")) 남음", "Until \(formatter.string(from: end)) · \(parts.joined(separator: " ")) left") : L("예약 시각 도달 · 잠자기 허용 전환 중", "Restoring sleep…")
        } else {
            timerText.stringValue = awake == true ? L("덮어도 계속 실행 · 시간 제한 없음", "Awake until turned off") : title
        }
        otherApp.stringValue = state?.amphetamineActive == true ? L("Amphetamine이 별도로 자동 잠자기를 막고 있어요.", "Amphetamine is also preventing sleep.") : ""
        otherApp.isHidden = otherApp.stringValue.isEmpty
        hardwareOK = battery.hasBattery && state != nil
        language.isEnabled = !battery.changing
        start.isEnabled = hardwareOK && hasLock
        duration.isEnabled = start.isEnabled
        lidModes.setEnabled(hardwareOK, forSegment: 1)
        lidModes.setEnabled(state != nil || end != nil, forSegment: 0)
        introRow.isHidden = !hardwareOK || !hasLock || UserDefaults.standard.bool(forKey: setupKey)
        if !hardwareOK {
            tip.stringValue = L("내장 배터리 또는 전원 설정을 확인할 수 없어 계속 실행을 사용할 수 없어요.", "Stay Awake requires a MacBook with a detected battery and readable power settings.")
        } else if !hasLock {
            tip.stringValue = L("이 Mac은 타이머를 지원하지 않아요. 가방에 넣기 전 잠자기를 허용하세요.", "Timer unavailable on this Mac. Allow sleep before packing.")
        } else if end != nil && awake == false {
            tip.stringValue = L("다른 설정이 바뀌었어요. 잠자기 허용으로 타이머를 취소하세요.", "Sleep is already allowed. Choose Allow Sleep to clear the timer.")
        } else {
            tip.stringValue = L("책상 위에서 사용하고, 가방에 넣기 전에는 잠자기를 허용하세요.", "Use on a ventilated desk. Allow sleep before putting your Mac in a bag.")
        }
        keep.isEnabled = hardwareOK && (awake != true || end != nil)
        sleep.isEnabled = awake != false || end != nil
        keep.state = awake == true && end == nil ? .on : .off
        sleep.state = awake == false ? .on : .off
        item.button?.title = end != nil ? L("덮개 타이머", "Timer") : (awake.map { $0 ? L("덮어도 실행", "Awake") : L("잠자기 허용", "Allow Sleep") } ?? L("덮개 설정", "MacMode"))
        timerText.toolTip = timerText.stringValue
        airPods.check()
        updatePriority()
        adjustHeight()
    }

    @objc func selectLidMode() { apply(keepAwake: lidModes.selectedSegment == 1, minutes: nil) }
    @objc func keepAwake() { apply(keepAwake: true, minutes: nil) }
    @objc func allowSleep() { apply(keepAwake: false, minutes: nil) }
    @objc func startTimer() { apply(keepAwake: true, minutes: duration.selectedTag()) }

    func apply(keepAwake: Bool, minutes: Int?, removing: Bool = false) {
        guard !keepAwake || hardwareOK else { refresh(); return }
        if keepAwake {
            let a = NSAlert()
            a.messageText = minutes == nil ? L("시간 제한 없이 계속 실행할까요?", "Stay awake until turned off?") : L("덮개 타이머를 시작할까요?", "Start the lid timer?")
            let base = L("관리자 승인 후 전원과 배터리 모두에서 Mac 전체의 잠자기를 막습니다. 발열과 배터리 소모에 주의하고, 가방에 넣기 전 잠자기를 허용하세요.", "Administrator approval changes sleep for the entire Mac, on battery and AC. Watch battery and heat. Allow sleep before packing.")
            let detail = minutes.map { L("타이머 도우미를 설치합니다. 앱을 종료해도 \($0)분 후 다시 잠자기를 허용해요.", "A system helper will restore sleep in \($0) minutes, even if you quit.") } ?? L("앱을 종료해도 유지됩니다. ‘잠자기 허용’으로 직접 해제하세요.", "This persists after quitting. Choose Allow Sleep to turn it off.")
            a.informativeText = base + "\n\n" + detail
            a.addButton(withTitle: L("계속", "Continue"))
            a.addButton(withTitle: L("취소", "Cancel")).keyEquivalent = "\u{1b}"
            guard a.runModal() == .alertFirstButtonReturn else { refresh(); return }
        }
        do {
            let command = try SleepTimer.command(keepAwake: keepAwake, minutes: minutes, removing: removing, hasLock: hasLock)
            let script = """
            on run argv
                try
                    do shell script (item 1 of argv) with administrator privileges
                on error number -128
                    return "cancelled"
                end try
            end run
            """
            let result = try run("/usr/bin/osascript", ["-e", script, command])
            if result.trimmingCharacters(in: .whitespacesAndNewlines) != "cancelled" {
                guard try PowerState().awake == keepAwake, (SleepTimer.deadline != nil) == (minutes != nil) else {
                    throw Failure(message: L("설정을 다시 읽었지만 요청한 상태를 확인할 수 없어요.", "Could not verify this change. Check the sleep setting before closing the lid."))
                }
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = L("덮개 설정을 변경할 수 없어요.", "Could not change sleep settings.")
            alert.informativeText = L("관리자 권한과 이 Mac의 전원 설정을 확인하세요. 타이머를 설치할 수 없으면 잠자기 허용을 선택하세요.", "Check administrator access and power settings. Choose Allow Sleep if the timer cannot be installed.") + "\n\n" + String(error.localizedDescription.prefix(260))
            alert.runModal()
        }
        refresh()
    }
}

final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    private var ui: MacModeApp?
    func applicationDidFinishLaunching(_ notification: Notification) { install() }
    private func install() {
        let position = ui?.window.frame
        let minutes = ui?.duration.selectedTag()
        ui?.stop()
        ui = nil
        let next = MacModeApp()
        ui = next
        next.onLanguageChange = { [weak self] in DispatchQueue.main.async { self?.install() } }
        next.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        if let minutes { next.duration.selectItem(withTag: minutes) }
        if let position { next.window.setFrameTopLeftPoint(NSPoint(x: position.minX, y: position.maxY)) }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        ui?.showWindow()
        return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard (try? PowerState().awake) == true, SleepTimer.deadline == nil else { return .terminateNow }
        let a = NSAlert()
        a.messageText = L("잠자기가 계속 차단돼요", "Sleep is still disabled")
        a.informativeText = L("종료해도 설정이 유지돼요. 먼저 잠자기를 허용하려면 돌아가세요.", "Quitting does not restore sleep. Go back to choose Allow Sleep first.")
        a.addButton(withTitle: L("돌아가기", "Go Back"))
        a.addButton(withTitle: L("그대로 종료", "Quit Anyway"))
        if a.runModal() == .alertSecondButtonReturn { return .terminateNow }
        ui?.showWindow()
        return .terminateCancel
    }
}

if CommandLine.arguments.contains("--status") {
    let state = try PowerState()
    print(state.awake ? "SleepDisabled 1" : "SleepDisabled 0")
} else if CommandLine.arguments.contains("--battery-status") {
    print(BatterySample.read()?.summary ?? L("배터리 상태 확인 불가", "Battery status unavailable"))
    print(ChargeLimit.read().summary)
} else {
    let app = NSApplication.shared
    let delegate = ApplicationDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
}
