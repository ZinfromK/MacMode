import Foundation

// A device is never selected by its name. Use only an explicitly chosen paired address.
struct Headset: Equatable {
    let id: String
    let name: String
    let connected: Bool
    let airPodsName: Bool

    static func normalized(_ address: String) -> String? {
        let id = address.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "").uppercased()
        guard id.utf8.count == 12, id.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) }),
              id != "000000000000", id != "FFFFFFFFFFFF" else { return nil }
        return id
    }

    init?(address: String, name: String, paired: Bool, major: Int, minor: Int, connected: Bool) {
        guard paired, let id = Self.normalized(address) else { return nil }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = clean.lowercased().filter { !$0.isWhitespace }
        let branded = lower.contains("airpods") || lower.contains("에어팟")
        // Bluetooth assigned numbers: 4 = audio, 1/2/6 = headset, handsfree, headphones.
        // Some iCloud paired AirPods are unclassified until their first local connection.
        guard (major == 4 && ([1,2,6].contains(minor) || (minor == 0 && branded))) ||
              ([0,31].contains(major) && branded) else { return nil }
        self.id = id
        self.name = clean.isEmpty ? L("헤드폰", "Headphones") : clean
        self.connected = connected
        self.airPodsName = branded
    }
    var display: String { "\(name)  ·  \(id.suffix(4))" }
}

struct PriorityPolicy {
    private(set) var target: String?
    private(set) var lastAttempt: TimeInterval?
    private var attempts = 0
    private(set) var nextAllowed: TimeInterval = 0

    mutating func select(_ id: String?) {
        target = id.flatMap(Headset.normalized)
        lastAttempt = nil
        attempts = 0
        nextAllowed = 0
    }
    func matches(_ headset: Headset?) -> Bool {
        guard let target, let headset else { return false }
        return headset.id == target && headset.connected
    }
    // Coalesce Bluetooth notifications, wake events and the watchdog. Limit reconnect loops.
    mutating func shouldRelease(_ headset: Headset?, now: TimeInterval) -> Bool {
        guard matches(headset), now >= nextAllowed else { return false }
        if let lastAttempt, now - lastAttempt > 65 { attempts = 0 }
        let delays: [TimeInterval] = [1.5, 3, 6, 15, 30, 60]
        nextAllowed = now + delays[min(attempts, delays.count - 1)]
        lastAttempt = now
        attempts += 1
        return true
    }
}
