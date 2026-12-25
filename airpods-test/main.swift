import Foundation

let requested = "AA-BB-CC-11-22-33"
let other = "AA-BB-CC-11-22-44"
func phone(_ id: String = requested, _ connected: Bool = true, paired: Bool = true, major: Int = 4, minor: Int = 6, name: String = "테스트 AirPods") -> Headset? {
    Headset(address: id, name: name, paired: paired, major: major, minor: minor, connected: connected)
}
let headphones = phone()!
precondition(headphones.id == "AABBCC112233")
precondition(Headset.normalized("aa:bb:cc:11:22:33") == headphones.id)
for bad in ["", "00:00:00:00:00:00", "FF:FF:FF:FF:FF:FF", "notbluetooth", "12345", "1234567890123"] {
    precondition(phone(bad) == nil)
}
precondition(phone(paired: false) == nil)
precondition(phone(major: 5, minor: 1) == nil)
precondition(phone(major: 2, minor: 0) == nil)
precondition(phone(minor: 5, name: "Conference speaker") == nil)
precondition(phone(minor: 1, name: "이어폰") != nil)
precondition(phone(major: 0, minor: 0, name: "에어팟 프로") != nil)
precondition(phone(major: 0, minor: 0, name: "Unknown") == nil)
var mode = PriorityPolicy()
precondition(!mode.shouldRelease(headphones, now: 1))
mode.select(requested)
precondition(!mode.shouldRelease(nil, now: 2))
precondition(!mode.shouldRelease(phone(other), now: 2)) // identical names
precondition(!mode.shouldRelease(phone(requested, false), now: 2))
precondition(mode.shouldRelease(headphones, now: 2))
precondition(!mode.shouldRelease(headphones, now: 2.25))
precondition(mode.shouldRelease(headphones, now: 4))
precondition(!mode.shouldRelease(headphones, now: 5))
precondition(mode.shouldRelease(headphones, now: 72))
mode.select(other)
precondition(!mode.shouldRelease(headphones, now: 72))
precondition(mode.shouldRelease(phone(other), now: 72))
mode.select(nil)
precondition(!mode.shouldRelease(phone(other), now: 600))
mode.select("invalid")
precondition(!mode.shouldRelease(nil, now: 601))
print("PASS automatic, address filtering, identical names, renamed headphones, paired devices, retry limits, retarget and stop")

precondition(MacAudio.outputMatches(headphones.id, uid: "aa-bb-cc-11-22-33:output"))
precondition(!MacAudio.outputMatches(headphones.id, uid: "aa-bb-cc-11-22-44:output"))
precondition(!MacAudio.outputMatches(headphones.id, uid: "BuiltInSpeakerDevice"))
let queue = HeadsetOperations()
let started = DispatchSemaphore(value: 0)
let finish = DispatchSemaphore(value: 0)
var order: [String] = []
var completed = false
queue.run({
    started.signal()
    finish.wait()
    order.append("old close")
    return true
}) { _ in fatalError("stale close result") }
precondition(started.wait(timeout: .now()+2) == .success)
queue.run({ fatalError("stale close must not run") }) { _ in fatalError("stale completion") }
queue.cancel()
queue.run({
    order.append("one reconnect")
    return true
}) { success in completed = success }
finish.signal()
let deadline = Date().addingTimeInterval(3)
while !completed && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
precondition(completed && order == ["old close", "one reconnect"])
print("PASS rapid Auto transition, stale command cancellation, one-shot reconnect ordering, output identity")
