import Foundation
struct Failure: Error { let message: String }
let base = CommandLine.arguments[1]
let url = URL(fileURLWithPath: base)
func fixture(_ code: String) -> String {
    code.replacingOccurrences(of: SleepTimer.directory, with: base + "/db")
        .replacingOccurrences(of: SleepTimer.plist, with: base + "/job.plist")
        .replacingOccurrences(of: "/bin/launchctl", with: base + "/launchctl")
        .replacingOccurrences(of: "/usr/bin/pmset", with: base + "/pmset")
}
for (name, awake, minutes) in [("schedule", true, 120 as Int?), ("extend", true, 240), ("allow", false, nil), ("keep", true, nil)] {
    let cmd = try SleepTimer.command(keepAwake: awake, minutes: minutes)
    try fixture(cmd).write(to: url.appendingPathComponent(name), atomically: true, encoding: .utf8)
}
for value in [0, -1, 1441] {
    precondition((try? SleepTimer.command(keepAwake: true, minutes: value)) == nil)
}
precondition((try? SleepTimer.command(keepAwake: true, minutes: 5, hasLock: false)) == nil)
precondition((try? SleepTimer.command(keepAwake: true, minutes: 5, removing: true)) == nil)
let untimed = try SleepTimer.command(keepAwake: false, minutes: nil, hasLock: false)
precondition(!untimed.contains("lockf") && untimed.contains("disablesleep 0"))
let remove = try SleepTimer.command(keepAwake: false, minutes: nil, removing: true)
try fixture(remove).write(to: url.appendingPathComponent("remove"), atomically: true, encoding: .utf8)
let worker = (SleepTimer.job["ProgramArguments"] as! [String])[2]
try fixture(worker).write(to: url.appendingPathComponent("worker"), atomically: true, encoding: .utf8)
