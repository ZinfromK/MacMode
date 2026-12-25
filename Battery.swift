import AppKit
import IOKit.ps
import IOKit.pwr_mgt

struct BatterySample {
    let percent: Int
    let onAC: Bool
    let adapterConnected: Bool?
    let isCharging: Bool?

    static func adapterConnection(usingAC: Bool) -> Bool? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMPowerSource"))
        if service != 0 {
            defer { IOObjectRelease(service) }
            if let connected = IORegistryEntryCreateCFProperty(service, kIOPMPSExternalConnectedKey as CFString,
                    kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool {
                return connected || usingAC
            }
        }
        // A missing adapter dictionary can mean a read error, so never infer unplugging from it.
        if usingAC || IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() != nil { return true }
        return nil
    }

    static func read() -> Self? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let level = d[kIOPSCurrentCapacityKey] as? Int,
                  let maxLevel = d[kIOPSMaxCapacityKey] as? Int, maxLevel > 0,
                  let power = d[kIOPSPowerSourceStateKey] as? String,
                  [kIOPSACPowerValue, kIOPSBatteryPowerValue].contains(power) else { continue }
            let report = (try? run("/usr/bin/pmset", ["-g", "batt"])) ?? ""
            let sourceLine = report.components(separatedBy: .newlines).first ?? ""
            let ac = sourceLine.contains("'AC Power'") || (!sourceLine.contains("'Battery Power'") && power == kIOPSACPowerValue)
            let percent = min(100, max(0, 100 * level / maxLevel))
            return Self(percent: percent, onAC: ac, adapterConnected: adapterConnection(usingAC: ac),
                        isCharging: d[kIOPSIsChargingKey] as? Bool)
        }
        return nil
    }
    var summary: String {
        let adapter = adapterConnected.map { $0 ? L("어댑터 연결", "Plugged in") : L("어댑터 분리", "Unplugged") } ?? L("어댑터 확인 불가", "Adapter unknown")
        let charging = isCharging.map { $0 ? L("충전 중", "Charging") : L("충전 안 함", "Not charging") } ?? L("충전 상태 확인 불가", "Charging unknown")
        return "\(percent)% · \(adapter) · \(onAC ? L("AC 전원 사용", "AC power") : L("배터리 사용", "Battery power")) · \(charging)"
    }
}

struct PluggedInObservation {
    private var startPercent: Int?
    private var startTime = Date.distantPast
    private var lastSample = Date.distantPast

    mutating func description(for sample: BatterySample?, limit: ChargeLimit, now: Date = Date()) -> String {
        guard limit == .value(80), let sample, sample.adapterConnected == true else {
            startPercent = nil
            return ""
        }
        let gap = now.timeIntervalSince(lastSample)
        if startPercent == nil || gap > 25 || gap < 0 {
            startPercent = sample.percent
            startTime = now
        }
        lastSample = now
        let minutes = Int(now.timeIntervalSince(startTime) / 60)
        let period = minutes > 0 ? L("최근 \(minutes)분", "\(minutes) min") : L("1분 미만", "< 1 min")
        return L("80% 한도 적용 후 연결 중 관측 (\(period)) · \(startPercent ?? sample.percent)% → \(sample.percent)%", "Plugged in (\(period)) · \(startPercent ?? sample.percent)% → \(sample.percent)%")
    }
}

enum ChargeLimit: Equatable {
    case value(Int), unrestricted, unknown
    init(_ output: String) {
        if output.trimmingCharacters(in: .whitespacesAndNewlines) == "No battery level limits set" {
            self = .unrestricted
            return
        }
        let entries = output.components(separatedBy: "chargeSocLimitSoc").dropFirst()
        let numbers = entries.compactMap { entry -> Int? in
            let trimmed = entry.trimmingCharacters(in: CharacterSet(charactersIn: " =:\"\t\r\n"))
            return Int(trimmed.prefix(while: { $0.isNumber }))
        }
        if let n = numbers.first, (80...100).contains(n), numbers.count == entries.count,
           numbers.allSatisfy({ $0 == n }) { self = .value(n) } else { self = .unknown }
    }
    static func read() -> Self { Self((try? run("/usr/bin/pmset", ["-g", "battlimit"])) ?? "") }
    func matches(_ target: Int) -> Bool { self == .value(target) }
    var summary: String {
        switch self {
        case .value(let n): return L("시스템 충전 한도 \(n)%", "System limit \(n)%")
        case .unrestricted: return L("충전 한도는 시스템 설정에서 확인", "Check the limit in System Settings")
        case .unknown: return L("시스템 충전 한도 확인 불가", "Charge limit unavailable")
        }
    }
}

// On battery at selection, the first connection is for pre-trip charging.
// Only a subsequent unplug and reconnect completes the trip.
enum TripPhase: String {
    case home, awaitingFirstAC, beforeDeparture, away, restoring
    static func start(onAC: Bool) -> Self { onAC ? .beforeDeparture : .awaitingFirstAC }
    func observing(ac: Bool?) -> Self {
        switch (self, ac) {
        case (.awaitingFirstAC, true): return .beforeDeparture
        case (.beforeDeparture, false): return .away
        case (.away, true): return .restoring
        default: return self
        }
    }
    var detail: String {
        switch self {
        case .home: return ""
        case .awaitingFirstAC: return L("외출 준비 · 첫 충전 연결 대기", "Waiting for first charge")
        case .beforeDeparture: return L("외출 준비 · 충전기 분리 대기", "Ready to unplug")
        case .away: return L("외출 중 · 다시 연결하면 80%로 복귀", "Reconnect to return to 80%")
        case .restoring: return L("평소 모드 80%로 복귀 대기", "Waiting to restore 80%")
        }
    }
}

final class BatteryPanel: NSObject {
    static let homeName = "MacMode 80"
    static let tripName = "MacMode 100"
    static let phaseKey = "batteryTripPhase.v1"
    let title = NSTextField(labelWithString: "")
    let limitLabel = NSTextField(labelWithString: "")
    let message = NSTextField(wrappingLabelWithString: "")
    let behavior = L("외출 후 충전기를 다시 연결하면 80%로 돌아와요.", "Plug back in after your trip to return to 80%.")
    let observed = NSTextField(labelWithString: "")
    private var observation = PluggedInObservation()
    private let modes = NSSegmentedControl(labels: [L("평소  80%", "Daily  80%"), L("외출  100%", "Trip  100%")], trackingMode: .selectOne, target: nil, action: #selector(selectMode))
    private let lastTargetKey = "batteryLastRequested.v1"
    private let tripDateKey = "batteryTripSelected.v1"
    private var lastTarget: Int { UserDefaults.standard.integer(forKey: lastTargetKey) }
    private(set) var changing = false
    private(set) var hasBattery = false
    static var supportsLimits: Bool {
        #if arch(arm64)
        if #available(macOS 26.4, *) { return true }
        #endif
        return false
    }
    static let readyKey = "chargeSetupConfirmed"
    private var ready: Bool { UserDefaults.standard.bool(forKey: Self.readyKey) }
    private let setup = NSButton(title: L("단축어 설정…", "Set Up…"), target: nil, action: #selector(setupShortcuts))
    private let setupHint = Controls.label("")
    private var retryAfter = Date.distantPast
    private var phase = TripPhase(rawValue: UserDefaults.standard.string(forKey: phaseKey) ?? "") ?? .home {
        didSet { if phase != oldValue { UserDefaults.standard.set(phase.rawValue, forKey: Self.phaseKey) } }
    }
    private var source: CFRunLoopSource?
    private var note = ""
    private(set) var view = NSStackView()
    var onUpdate: (() -> Void)?
    override init() {
        super.init()
        title.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        message.textColor = .secondaryLabelColor
        message.font = .systemFont(ofSize: 12)
        message.preferredMaxLayoutWidth = Controls.width
        message.maximumNumberOfLines = 2
        message.isHidden = true
        modes.target = self
        modes.setToolTip(L("충전 한도를 80%로 설정해요. 이미 충전된 잔량은 더 높을 수 있어요.", "Set an 80% charging limit. An existing charge may be higher."), forSegment: 0)
        modes.setToolTip(L("외출을 위해 한 번만 100%까지 충전해요.", "Temporarily charge to 100% for a trip."), forSegment: 1)
        observed.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        observed.textColor = .secondaryLabelColor
        observed.isHidden = true
        limitLabel.font = .systemFont(ofSize: 12)
        limitLabel.textColor = .secondaryLabelColor
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let heading = Controls.header("battery.75percent", L("충전 모드", "Charging"), .systemGreen, modes)
        setup.controlSize = .small
        setup.target = self
        setup.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = Controls.row([setupHint, Controls.gap(), setup])
        setup.isHidden = !Self.supportsLimits
        view = Controls.group([heading, title, row, limitLabel, observed, message], spacing: 6)
    }

    func startObserving() {
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<BatteryPanel>.fromOpaque(context).takeUnretainedValue().refresh()
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    }
    deinit { if let source { CFRunLoopSourceInvalidate(source) } }

    func refresh() {
        let sample = BatterySample.read()
        let limit = Self.supportsLimits && sample != nil ? ChargeLimit.read() : .unknown
        hasBattery = sample != nil
        let available = sample != nil && Self.supportsLimits
        setup.isHidden = !available
        setup.isEnabled = !changing
        if sample == nil { setupHint.stringValue = L("내장 배터리를 찾을 수 없어요.", "No built-in battery detected.") }
        else if !available {
            setupHint.stringValue = L("충전 한도는 Apple Silicon과 macOS 26.4 이상이 필요해요.", "Charge limits require Apple silicon and macOS 26.4 or later.")
        } else if !ready {
            setupHint.stringValue = L("선택 기능 · 단축어 두 개를 설정하세요.", "Optional · Set up two shortcuts to enable charging controls.")
        } else { setupHint.stringValue = limit.summary }
        title.isHidden = sample == nil
        limitLabel.isHidden = !available || !ready
        title.stringValue = sample?.summary ?? L("배터리 상태 확인 불가", "Battery status unavailable")
        let travelExpired = (UserDefaults.standard.object(forKey: tripDateKey) as? Date).map { !Calendar.current.isDateInToday($0) } ?? false
        if !changing && phase != .home && travelExpired { phase = .restoring }
        observed.stringValue = observation.description(for: sample, limit: limit)
        observed.isHidden = !available || !ready || observed.stringValue.isEmpty
        phase = phase.observing(ac: sample?.adapterConnected)
        if !changing && phase != .home && limit == .value(80) {
            phase = .home
            note = L("평소 충전 한도 80% 확인됨", "Verified the 80% limit")
        }
        let modeText: String
        if case .value = limit { modeText = "" }
        else { modeText = lastTarget == 0 ? "" : L("최근 실행  ", "Last request  ") + (lastTarget == 80 ? L("평소 80%", "Daily 80%") : L("외출 100%", "Trip 100%")) }
        limitLabel.toolTip = limit.summary + " · " + behavior
        title.toolTip = title.stringValue
        limitLabel.stringValue = [modeText, phase == .home && lastTarget == 80 ? L("외출 후 재연결 시 80% 복귀", "Restore 80% on return") : phase.detail].filter { !$0.isEmpty }.joined(separator: "  ·  ")
        if limitLabel.stringValue.isEmpty { limitLabel.isHidden = true }
        message.stringValue = note
        message.isHidden = note.isEmpty
        if case .value(let value) = limit {
            modes.selectedSegment = value == 80 ? 0 : value == 100 ? 1 : -1
        } else {
            modes.selectedSegment = lastTarget == 80 ? 0 : lastTarget == 100 ? 1 : -1
        }
        modes.isEnabled = available && ready && !changing
        modes.setEnabled(sample?.adapterConnected != nil, forSegment: 1)
        onUpdate?()
        if available && ready && !changing && phase == .restoring && sample?.adapterConnected == true && Date() >= retryAfter {
            apply(travel: false)
        }
    }

    @objc func selectMode() { apply(travel: modes.selectedSegment == 1) }

    private func apply(travel: Bool) {
        guard Self.supportsLimits, ready, !changing, let sample = BatterySample.read() else { return }
        changing = true
        let previousPhase = phase
        let needsBaseline = travel && ChargeLimit.read() != .value(80)
        if travel {
            guard let connected = sample.adapterConnected else { changing = false; return }
            phase = .start(onAC: connected)
        }
        note = travel ? L("외출용 충전 한도 설정 중…", "Setting trip limit…") : L("평소 충전 한도 설정 중…", "Setting daily limit…")
        refresh()
        DispatchQueue.global(qos: .userInitiated).async {
            var appliedBaseline = false
            let result = Result {
                // Apple's temporary action restores the previous setting tomorrow.
                if needsBaseline { try Self.execute(target: 80); appliedBaseline = true }
                try Self.execute(target: travel ? 100 : 80)
            }
            let baselineCompleted = appliedBaseline
            DispatchQueue.main.async {
                switch result {
                case .success:
                    UserDefaults.standard.set(travel ? 100 : 80, forKey: self.lastTargetKey)
                    if travel { UserDefaults.standard.set(Date(), forKey: self.tripDateKey) }
                    else { self.phase = .home }
                    self.note = travel ? L("내일까지 임시 적용 · 재연결 시 더 일찍 80%로 복귀", "Temporary until tomorrow or until you plug back in") : L("평소 80% 단축어 실행 완료", "Ran the 80% shortcut")
                case .failure(let error):
                    self.note = error.localizedDescription
                    if self.phase == .restoring { self.retryAfter = Date().addingTimeInterval(300) }
                    if travel {
                        self.phase = baselineCompleted ? .home : previousPhase
                        if baselineCompleted { UserDefaults.standard.set(80, forKey: self.lastTargetKey) }
                    }
                }
                self.changing = false
                self.refresh()
            }
        }
    }

    static func execute(target: Int) throws {
        let name = target == 80 ? homeName : tripName
        do { _ = try run("/usr/bin/shortcuts", ["run", name]) }
        catch { throw Failure(message: L("‘\(name)’ 실행 실패. ‘단축어 설정…’에서 이름과 동작을 확인하세요.", "Could not run \(name). Check its name and action in Shortcuts.")) }
        // A successful Apple shortcut can change the Settings slider even when
        // pmset has no entries. Report completion separately from a limit readback.
    }

    static func missingShortcuts(in names: String) -> [String] {
        let lines = names.components(separatedBy: .newlines)
        return [homeName, tripName].filter { name in lines.filter { $0 == name }.count != 1 }
    }

    @objc func setupShortcuts() {
        guard Self.supportsLimits, !changing else { return }
        let a = NSAlert()
        a.messageText = L("충전 단축어 연결", "Set up charging")
        a.informativeText = L("""
        단축어 앱에서 ‘배터리 충전 한도 설정’ 동작으로 아래 두 개를 만든 뒤 이름 확인을 누르세요.

        MacMode 80  →  80%, ‘내일까지 설정’ 끔
        MacMode 100  →  100%, ‘내일까지 설정’ 켬

        직접 만든 단축어의 동작도 확인하세요. 앱은 이름만 검사해요. 이 동작이 없으면 충전 기능을 건너뛰세요.
        """, """
        In Shortcuts, create two shortcuts with the Set Battery Charge Limit action, then click Check Names.

        MacMode 80  →  80%, Until Tomorrow off
        MacMode 100  →  100%, Until Tomorrow on

        Check the actions yourself. MacMode only verifies names. Skip this feature if the action is missing.
        """)
        a.addButton(withTitle: L("단축어 열기", "Open Shortcuts"))
        a.addButton(withTitle: L("이름 확인", "Check Names"))
        a.addButton(withTitle: L("닫기", "Close")).keyEquivalent = "\u{1b}"
        switch a.runModal() {
        case .alertFirstButtonReturn:
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Shortcuts.app"))
        case .alertSecondButtonReturn:
            changing = true
            note = L("이름 확인 중…", "Checking names…")
            refresh()
            DispatchQueue.global(qos: .userInitiated).async {
                let missing = (try? run("/usr/bin/shortcuts", ["list"])).map(Self.missingShortcuts)
                DispatchQueue.main.async {
                    let ready = missing?.isEmpty == true
                    UserDefaults.standard.set(ready, forKey: Self.readyKey)
                    if let missing {
                        self.note = ready ? L("두 이름을 확인했어요.", "Both names found.") :
                            L("누락 또는 중복 · ", "Missing or duplicate · ") + missing.joined(separator: ", ")
                    } else {
                        self.note = L("단축어 목록을 확인할 수 없어요.", "Could not read the shortcut list.")
                    }
                    self.changing = false
                    self.refresh()
                }
            }
        default: break
        }
    }
}
