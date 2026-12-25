import Foundation
struct Failure: Error { let message: String }
func run(_ path: String, _ args: [String]) throws -> String {
    if path == "/usr/bin/shortcuts" {
        actions.append(args.last!)
        if fail { throw Failure(message: "shortcut failed") }
        limit = args.last == "MacMode 80" ? "chargeSocLimitSoc = 80;" : "No battery level limits set"
    }
    return limit
}
var actions: [String] = []
var limit = ""
var fail = false
func validate(initialAC: Bool, signals: [Bool?], phases: [TripPhase]) {
    var state = TripPhase.start(onAC: initialAC)
    for (power, expected) in zip(signals, phases) {
        state = state.observing(ac: power)
        precondition(state == expected)
        state = TripPhase(rawValue: state.rawValue)! // simulate a relaunch after each step
    }
}
validate(initialAC: true, signals: [true, nil, true, false, false, nil, true],
         phases: [.beforeDeparture,.beforeDeparture,.beforeDeparture,.away,.away,.away,.restoring])
validate(initialAC: false, signals: [false,nil,true,true,false,true],
         phases: [.awaitingFirstAC,.awaitingFirstAC,.beforeDeparture,.beforeDeparture,.away,.restoring])
precondition(TripPhase.home.observing(ac: true) == .home)
precondition(!ChargeLimit("No battery level limits set").matches(100))
precondition(!ChargeLimit("AC Power 100% charged").matches(100))
precondition(ChargeLimit("chargeSocLimitSoc = 80; chargeSocLimitSoc = 80;") == .value(80))
precondition(ChargeLimit("chargeSocLimitSoc = 80; chargeSocLimitSoc = 100;") == .unknown)
try BatteryPanel.execute(target: 80)
try BatteryPanel.execute(target: 100)
try BatteryPanel.execute(target: 80)
precondition(actions == ["MacMode 80","MacMode 100","MacMode 80"])
fail = true
do { try BatteryPanel.execute(target: 100); fatalError("unexpected success") } catch {}
print("PASS battery state transitions, restoration, restart, system-limit parsing, command selection, missing shortcut")

// A connected adapter may coexist with battery power. That is not a departure.
let wall = BatterySample(percent: 100, onAC: true, adapterConnected: true, isCharging: false)
let hybrid = BatterySample(percent: 99, onAC: false, adapterConnected: true, isCharging: false)
precondition(TripPhase.beforeDeparture.observing(ac: hybrid.adapterConnected) == .beforeDeparture)
precondition(hybrid.summary.contains(L("어댑터 연결 · 배터리 사용 · 충전 안 함", "Plugged in · Battery power · Not charging")))
precondition(AppLanguage.system.usesKorean(["ko-KR","en"]) && !AppLanguage.system.usesKorean(["en","ko-KR"]))
precondition(AppLanguage.korean.usesKorean([]) && !AppLanguage.english.usesKorean(["ko"]))
precondition(BatteryPanel.missingShortcuts(in: "MacMode 80\nMacMode 100\n").isEmpty)
precondition(BatteryPanel.missingShortcuts(in: "MacMode 80\nMacMode 80\nMacMode 100") == ["MacMode 80"])
precondition(BatteryPanel.missingShortcuts(in: "MacMode 80").count == 1)
let base = Date()
var observation = PluggedInObservation()
precondition(observation.description(for: wall, limit: .unrestricted, now: base).isEmpty)
precondition(observation.description(for: wall, limit: .value(80), now: base).contains("100% → 100%"))
precondition(observation.description(for: hybrid, limit: .value(80), now: base.addingTimeInterval(5)).contains("100% → 99%"))
precondition(observation.description(for: hybrid, limit: .value(80), now: base.addingTimeInterval(90)).contains("99% → 99%"))
precondition(observation.description(for: nil, limit: .value(80)).isEmpty)
print("PASS adapter/source distinction, unknown readings, above-limit observations and sample gaps")
