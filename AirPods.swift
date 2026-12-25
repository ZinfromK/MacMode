import AppKit
import CoreBluetooth
import IOBluetooth

private extension IOBluetoothDevice {
    var asHeadset: Headset? {
        Headset(address: addressString ?? "", name: name ?? "", paired: isPaired(),
                major: Int(deviceClassMajor), minor: Int(deviceClassMinor), connected: isConnected())
    }
    static func headphones() -> [(Headset, IOBluetoothDevice)] {
        let all = (pairedDevices() as? [IOBluetoothDevice]) ?? []
        return all.compactMap { device in
            guard let value = device.asHeadset else { return nil }
            return (value, device)
        }.sorted {
            if $0.0.airPodsName != $1.0.airPodsName { return $0.0.airPodsName }
            return $0.0.display.localizedStandardCompare($1.0.display) == .orderedAscending
        }
    }
}

// Accessed on the main thread except for the synchronous release call and the generation lock.
final class AirPodsPanel: NSObject, CBCentralManagerDelegate {
    private let key = "macmode.headset.id"
    private let modeKey = "macmode.headset.preferPhone"
    private let defaults = UserDefaults.standard
    private let modes = NSSegmentedControl(labels: [L("자동", "Auto"), L("아이폰 우선", "Prefer iPhone")], trackingMode: .selectOne,
                                           target: nil, action: #selector(changeMode))
    private let choose = NSButton(title: L("기기 선택…", "Choose…"), target: nil, action: #selector(chooseDevice))
    private let detail = Controls.label("")
    private let help = NSButton(title: "", target: nil, action: #selector(showHelp))
    private(set) var view = NSStackView()
    private var manager: CBCentralManager?
    private var watcher: IOBluetoothUserNotification?
    private var policy = PriorityPolicy()
    private var activeID: String? { policy.target }
    private var savedID: String? { defaults.string(forKey: key).flatMap(Headset.normalized) }
    private var awaiting: Request?
    private var isShowingPicker = false
    private var isClosing = false
    private var lastCloseSucceeded: Bool?
    private var generation = 0
    private let operations = HeadsetOperations()
    private var reconnecting = false
    private var retrySuggested = false
    private var showSound = false
    private let reconnect = NSButton(title: L("Mac 연결", "Connect"), target: nil, action: #selector(retry))
    private var denied = false
    private var deviceMissing = false
    private var releasedName: String?
    private enum Request { case choose, enable, resume, connect }
    var prefersPhone: Bool { activeID != nil }
    var changed: (() -> Void)?
    var summary: String { detail.stringValue }

    override init() {
        super.init()
        modes.target = self
        modes.setToolTip(L("아이폰 우선에서 돌아올 때 한 번 연결을 시도한 뒤 macOS에 맡겨요.", "Reconnect once when leaving Prefer iPhone, then let macOS manage switching."), forSegment: 0)
        modes.setToolTip(L("선택한 기기가 이 Mac에 연결되면 연결을 해제해요.", "Disconnect the selected device when it connects to this Mac."), forSegment: 1)
        reconnect.target = self
        reconnect.controlSize = .small
        reconnect.setContentCompressionResistancePriority(.required, for: .horizontal)
        reconnect.toolTip = L("이 Mac과 다시 연결하거나 사운드 설정을 엽니다.", "Reconnect to this Mac or open Sound settings.")
        choose.target = self
        choose.controlSize = .small
        choose.setContentCompressionResistancePriority(.required, for: .horizontal)
        help.target = self
        help.bezelStyle = .helpButton
        help.setAccessibilityLabel(L("AirPods 연결 도움말", "AirPods help"))
        help.toolTip = L("AirPods 연결 도움말", "AirPods help")
        let heading = Controls.header("airpodspro", "AirPods", .systemBlue, modes)
        view = Controls.group([heading, Controls.row([detail, Controls.gap(), reconnect, choose, help], spacing: 6)])
        resetDescription()
    }

    private func show(_ text: String, warning: Bool = false) {
        detail.stringValue = text
        detail.toolTip = text
        detail.textColor = warning ? .systemOrange : .secondaryLabelColor
        modes.selectedSegment = prefersPhone ? 1 : 0
        choose.title = denied ? L("권한 설정…", "Permissions…") : deviceMissing ? L("다시 찾기…", "Retry…") : savedID == nil ? L("기기 선택…", "Choose…") : L("기기 변경…", "Change…")
        reconnect.isHidden = prefersPhone || savedID == nil || denied || deviceMissing
        reconnect.isEnabled = !reconnecting
        reconnect.title = showSound ? L("사운드", "Sound") : L("Mac 연결", "Connect")
        changed?()
    }

    private func resetDescription() {
        if prefersPhone { show(L("선택한 AirPods 확인 중…", "Checking headphones…")) }
        else if savedID != nil && CBManager.authorization == .allowedAlways {
            updateAutomatic()
        } else if let id = savedID, let name = defaults.string(forKey: key + ".name") {
            show(L("\(name) · \(id.suffix(4))  ·  시스템 설정에 따름", "\(name) · \(id.suffix(4))  ·  System settings"))
        } else {
            show(L("아이폰 우선으로 쓰려면 기기를 선택하세요.", "Choose headphones to use Prefer iPhone."))
        }
    }

    func start() {
        guard defaults.bool(forKey: modeKey), let id = savedID else { return }
        policy.select(id)
        resetDescription()
        request(.resume)
    }

    private func invalidatePending() {
        generation &+= 1
        operations.cancel()
        reconnecting = false
        isClosing = false
        retrySuggested = false
        showSound = false
        lastCloseSucceeded = nil
        releasedName = nil
    }

    func stop() {
        invalidatePending()
        watcher?.unregister()
        watcher = nil
        manager?.delegate = nil
        manager = nil
    }

    private func useAutomatic(connectOnce: Bool = true) {
        let returning = prefersPhone
        invalidatePending()
        awaiting = nil
        watcher?.unregister()
        watcher = nil
        policy.select(nil)
        defaults.set(false, forKey: modeKey)
        denied = false
        deviceMissing = false
        if returning && connectOnce && savedID != nil {
            request(.connect)
        } else { resetDescription() }
    }

    @objc private func retry() {
        guard !prefersPhone, !reconnecting else { return }
        if showSound {
            if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
        } else { request(.connect) }
    }

    private func updateAutomatic() {
        guard !prefersPhone, !reconnecting, !isShowingPicker, !denied, let id = savedID,
              CBManager.authorization == .allowedAlways else { return }
        if let manager, manager.state != .poweredOn { return }
        guard let (headset, _) = IOBluetoothDevice.headphones().first(where: { $0.0.id == id }) else {
            deviceMissing = true
            show(L("기기를 찾을 수 없어요. 다시 선택하세요.", "Headphones missing. Choose again."), warning: true)
            return
        }
        deviceMissing = false
        showSound = headset.connected
        if headset.connected {
            retrySuggested = false
            let status = MacAudio.isDefault(id) ? L("Mac 출력", "Mac output") : L("Mac 연결됨", "Mac connected")
            show("\(headset.name) · \(status)")
        } else if retrySuggested {
            show(L("연결 안 됨 · ‘Mac 연결’로 재시도", "Offline · Click Connect to retry"), warning: true)
        } else { show("\(headset.name) · " + L("Mac 연결 대기", "Not connected")) }
    }

    private func connectOnce() {
        guard !prefersPhone, !reconnecting, let id = savedID,
              let (_, device) = IOBluetoothDevice.headphones().first(where: { $0.0.id == id }) else {
            updateAutomatic()
            return
        }
        reconnecting = true
        showSound = false
        show(L("Mac에 다시 연결하는 중…", "Reconnecting to Mac…"))
        operations.run({
            guard CBManager.authorization == .allowedAlways, let current = device.asHeadset, current.id == id else { return false }
            if current.connected { return true }
            _ = device.openConnection(nil, withPageTimeout: 0x2000, authenticationRequired: true)
            return device.isConnected()
        }) { [weak self] success in
            guard let self else { return }
            self.reconnecting = false
            self.retrySuggested = !success
            self.updateAutomatic()
            self.recheck(after: 1.2)
        }
    }

    @objc func toggle() {
        if prefersPhone { useAutomatic() }
        else { request(.enable) }
    }
    @objc private func changeMode() {
        if modes.selectedSegment == 0 { useAutomatic() }
        else if !prefersPhone { request(.enable) }
        else { check() }
    }
    @objc private func chooseDevice() {
        if denied, [.denied, .restricted].contains(CBManager.authorization) {
            openSettings(privacy: true)
        } else { request(.choose) }
    }
    private func openSettings(privacy: Bool) {
        let pane = privacy ? "com.apple.preference.security?Privacy_Bluetooth" : "com.apple.BluetoothSettings"
        if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
    }
    @objc private func showHelp() {
        let alert = NSAlert()
        alert.messageText = L("아이폰에서 계속 듣기", "Keep listening on iPhone")
        alert.informativeText = L("""
        ‘아이폰 우선’은 선택한 헤드폰이 Mac에 연결될 때마다 연결을 해제해요. 아이폰의 제어 센터에서 AirPods을 선택하세요. 소리가 잠시 Mac 스피커로 나올 수 있어요.

        전환을 줄이려면 Bluetooth 설정에서 AirPods ⓘ → 이 Mac에 연결 → 마지막 연결 기기가 이 Mac인 경우를 선택하세요.

        ‘자동’으로 돌아가면 Mac 연결을 한 번 시도해요. 이후의 전환은 macOS 설정을 따라요. 연결 후 소리가 안 들리면 사운드에서 출력을 선택하세요.
        """, """
        Prefer iPhone disconnects the selected headphones when they connect to this Mac. Select them in Control Center on your iPhone. Sound may briefly play through Mac speakers.

        To reduce switching, open Bluetooth settings → AirPods ⓘ → Connect to This Mac → When Last Connected to This Mac.

        Returning to Auto attempts one Mac connection. After that macOS controls switching. Check Sound settings if the output did not change.
        """)
        alert.addButton(withTitle: L("확인", "OK"))
        alert.addButton(withTitle: L("Bluetooth 설정 열기", "Bluetooth Settings"))
        if alert.runModal() == .alertSecondButtonReturn { openSettings(privacy: false) }
    }

    private func request(_ action: Request) {
        guard !isShowingPicker else { return }
        awaiting = action
        denied = false
        deviceMissing = false
        if [.denied, .restricted].contains(CBManager.authorization) { permissionDenied(); return }
        if manager == nil {
            show(L("Bluetooth 권한과 연결 상태 확인 중…", "Checking Bluetooth access…"))
            manager = CBCentralManager(delegate: self, queue: .main,
                options: [CBCentralManagerOptionShowPowerAlertKey: false])
        } else if let manager { centralManagerDidUpdateState(manager) }
    }

    private func permissionDenied() {
        awaiting = nil
        if prefersPhone { useAutomatic(connectOnce: false) }
        denied = true
        show(L("Bluetooth 접근을 허용한 뒤 다시 선택하세요.", "Allow Bluetooth access, then try again."), warning: true)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === manager else { return }
        switch central.state {
        case .unauthorized: permissionDenied()
        case .poweredOff:
            awaiting = nil
            show(L("Bluetooth가 꺼져 있어요. 연결 감지 대기 중.", "Bluetooth is off. Waiting for it to turn on."))
        case .unsupported:
            awaiting = nil
            show(L("이 Mac에서 Bluetooth를 사용할 수 없어요.", "Bluetooth is unavailable on this Mac."), warning: true)
        case .poweredOn:
            let pending = awaiting
            awaiting = nil
            if pending == .connect && !prefersPhone { connectOnce() }
            else if pending == .choose || (pending == .enable && savedID == nil) {
                pick(activate: pending == .enable || prefersPhone)
            } else if pending == .enable, let id = savedID {
                if IOBluetoothDevice.headphones().contains(where: { $0.0.id == id }) { enable(id) }
                else { pick(activate: true) }
            } else if prefersPhone {
                observe()
                check()
            } else { resetDescription() }
        default:
            show(L("Bluetooth 준비 중…", "Waiting for Bluetooth…"))
        }
    }

    private func pick(activate: Bool) {
        guard !isShowingPicker else { return }
        isShowingPicker = true
        defer { isShowingPicker = false; if !prefersPhone && !deviceMissing { resetDescription() } }
        let all = IOBluetoothDevice.headphones().map(\.0)
        guard !all.isEmpty else {
            deviceMissing = true
            show(L("먼저 AirPods을 이 Mac과 페어링하세요.", "Pair your headphones with this Mac first."), warning: true)
            let alert = NSAlert()
            alert.messageText = L("등록된 헤드폰이 없어요", "No paired headphones")
            alert.informativeText = L("Bluetooth 설정에서 AirPods을 이 Mac에 한 번 연결한 뒤 ‘다시 찾기’를 눌러 주세요.", "Connect your headphones once in Bluetooth settings, then click Retry.")
            alert.addButton(withTitle: L("Bluetooth 설정 열기", "Bluetooth Settings"))
            alert.addButton(withTitle: L("닫기", "Close"))
            if alert.runModal() == .alertFirstButtonReturn { openSettings(privacy: false) }
            return
        }
        let alert = NSAlert()
        alert.messageText = L("AirPods 선택", "Choose headphones")
        alert.informativeText = activate
            ? L("선택한 기기가 이 Mac에 연결되면 연결을 해제해요. 재생 중인 소리가 Mac 스피커로 바뀔 수 있어요.", "MacMode will disconnect these headphones from this Mac. Audio may switch to the Mac speakers.")
            : L("‘아이폰 우선’에서 사용할 기기를 골라 주세요. 지금은 연결을 변경하지 않아요.", "Choose the headphones for Prefer iPhone. This will not change the current connection.")
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 295, height: 28), pullsDown: false)
        popup.setAccessibilityLabel(L("페어링된 헤드폰", "Paired headphones"))
        for (index, headset) in all.enumerated() {
            popup.menu?.addItem(NSMenuItem(title: headset.display + (headset.connected ? L("  ·  Mac 연결됨", "  ·  Connected to Mac") : ""),
                                          action: nil, keyEquivalent: ""))
            popup.lastItem?.tag = index
        }
        popup.selectItem(at: all.firstIndex(where: { $0.id == savedID }) ?? 0)
        alert.accessoryView = popup
        alert.addButton(withTitle: activate ? L("아이폰 우선 켜기", "Enable Prefer iPhone") : L("선택", "Select"))
        alert.addButton(withTitle: L("취소", "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn, all.indices.contains(popup.indexOfSelectedItem) else {
            if prefersPhone { check() } else { resetDescription() }
            return
        }
        let selected = all[popup.indexOfSelectedItem]
        defaults.set(selected.id, forKey: key)
        defaults.set(selected.name, forKey: key + ".name")
        if activate { enable(selected.id) } else { invalidatePending(); resetDescription() }
    }

    private func enable(_ id: String) {
        guard manager?.state == .poweredOn else { show(L("Bluetooth 상태를 확인하세요.", "Check Bluetooth settings."), warning: true); return }
        invalidatePending()
        policy.select(id)
        defaults.set(true, forKey: modeKey)
        observe()
        check()
    }

    private func observe() {
        if watcher == nil {
            watcher = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(didConnect(_:device:)))
        }
    }
    @objc private func didConnect(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let id = self.activeID, Headset.normalized(device.addressString ?? "") == id else { return }
            self.check()
            self.recheck(after: 0.45)
        }
    }

    private func recheck(after delay: TimeInterval) {
        let current = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, current == self.generation else { return }
            self.check()
        }
    }

    // Called by the app's existing timer as a fallback if a connection notification is missed.
    func check() {
        guard prefersPhone else { updateAutomatic(); return }
        guard let id = activeID, !isClosing, manager?.state == .poweredOn else { return }
        guard CBManager.authorization == .allowedAlways else { permissionDenied(); return }
        guard let (headset, device) = IOBluetoothDevice.headphones().first(where: { $0.0.id == id }) else {
            deviceMissing = true
            show(L("선택한 기기를 찾을 수 없어요. 페어링을 확인하세요.", "Headphones not found. Check pairing."), warning: true)
            return
        }
        deviceMissing = false
        guard headset.connected else {
            if lastCloseSucceeded != nil { releasedName = headset.name }
            lastCloseSucceeded = nil
            show(releasedName == nil ? L("\(headset.name)  ·  Mac 연결 감지 중", "\(headset.name)  ·  Watching for connections") : L("\(headset.name)  ·  Mac 연결 해제됨", "\(headset.name)  ·  Disconnected from Mac"))
            return
        }
        guard policy.shouldRelease(headset, now: ProcessInfo.processInfo.systemUptime) else {
            if lastCloseSucceeded == false { show(L("연결 해제 실패 · 잠시 후 다시 시도해요.", "Could not disconnect. Retrying soon."), warning: true) }
            else { show(L("Mac 연결 해제 확인 중…", "Checking disconnection…")) }
            return
        }
        isClosing = true
        show(L("\(headset.name)  ·  Mac 연결 해제 중…", "\(headset.name)  ·  Disconnecting…"))
        let snapshot = policy
        operations.run({
            guard CBManager.authorization == .allowedAlways, snapshot.matches(device.asHeadset) else { return false }
            return device.closeConnection() == kIOReturnSuccess
        }) { [weak self] success in
            guard let self else { return }
            self.isClosing = false
            self.lastCloseSucceeded = success
            self.recheck(after: 0.35)
        }
    }
    deinit { watcher?.unregister() }
}
