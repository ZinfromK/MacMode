import Foundation
import CoreAudio

enum MacAudio {
    // Only report "playing through Mac" when the chosen device is the default output.
    static func outputMatches(_ id: String, uid: String) -> Bool {
        let compact = uid.uppercased().filter { $0 != ":" && $0 != "-" }
        return Headset.normalized(id) == id && (compact == id || compact == id + "OUTPUT")
    }
    static func isDefault(_ id: String) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var output = AudioDeviceID(0)
        var size = UInt32(MemoryLayout.size(ofValue: output))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                        &size, &output) == noErr, output != 0 else { return false }
        address.mSelector = kAudioDevicePropertyDeviceUID
        var value: Unmanaged<CFString>?
        size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(output, &address, 0, nil, &size, &value) == noErr,
              let uid = value?.takeRetainedValue() else { return false }
        return outputMatches(id, uid: uid as String)
    }
}

// Serialize close and open. A transition invalidates queued work. If a synchronous
// close has already started, the one-shot reconnect runs after it returns.
final class HeadsetOperations {
    private let queue = DispatchQueue(label: "MacMode.Headset", qos: .userInitiated)
    private let lock = NSLock()
    private var revision = 0

    func cancel() { lock.withLock { revision &+= 1 } }
    func run(_ action: @escaping () -> Bool, completion: @escaping (Bool) -> Void) {
        let v = lock.withLock { revision }
        queue.async { [weak self] in
            guard let self, self.lock.withLock({ self.revision == v }) else { return }
            let result = action()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.lock.withLock({ self.revision == v }) else { return }
                completion(result)
            }
        }
    }
}
