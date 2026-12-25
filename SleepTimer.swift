import Foundation

enum SleepTimer {
    static let label = "com.github.zinfromk.MacMode.restore"
    static let directory = "/private/var/db/com.github.zinfromk.MacMode"
    static let pending = directory + "/pending"
    static let deadlineFile = pending + "/deadline"
    static let lock = directory + "/settings.lock"
    static let plist = "/Library/LaunchDaemons/" + label + ".plist"

    static func quoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static var deadline: Date? {
        guard let text = try? String(contentsOfFile: deadlineFile, encoding: .utf8),
              let seconds = TimeInterval(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    // launchd runs this fixed command only while the root-owned queue contains a deadline.
    static var job: [String: Any] {
        let check = """
        set -eu
        [ -f \(deadlineFile) ] || exit 0
        due=$(/bin/cat \(deadlineFile))
        now=$(/bin/date +%s)
        if [ "$now" -ge "$due" ]; then
          /usr/bin/pmset -a disablesleep 0
          /bin/rm -f \(deadlineFile)
          exit 0
        fi
        left=$((due - now))
        if [ "$left" -gt 15 ]; then left=15; fi
        /bin/echo "$left"
        """
        let worker = """
        set -eu
        while [ -f \(deadlineFile) ]; do
          delay=$(/usr/bin/lockf -k \(lock) /bin/sh -c \(quoted(check)))
          [ -n "$delay" ] || exit 0
          /bin/sleep "$delay"
        done
        """
        return ["Label": label, "ProgramArguments": ["/bin/sh", "-c", worker],
                "QueueDirectories": [pending]]
    }

    static func command(keepAwake: Bool, minutes: Int?, removing: Bool = false,
                        hasLock: Bool = true) throws -> String {
        guard (!removing || (!keepAwake && minutes == nil)), (minutes == nil || (keepAwake && hasLock)) else {
            throw Failure(message: L("유효하지 않은 타이머 설정입니다.", "Invalid timer settings."))
        }
        var steps = ["set -eu"]
        if let minutes {
            guard (1...1440).contains(minutes) else { throw Failure(message: L("최대 24시간까지 설정할 수 있어요.", "Choose a duration up to 24 hours.")) }
            let data = try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
            let xml = String(decoding: data, as: UTF8.self)
            steps.append("""
            /bin/mkdir -p \(pending)
            if [ ! -f '\(plist)' ]; then
              tmp=$(/usr/bin/mktemp '\(plist).XXXXXX')
              trap '/bin/rm -f "$tmp"' EXIT
              /usr/bin/printf '%s' \(quoted(xml)) > "$tmp"
              /bin/chmod 644 "$tmp"
              /bin/mv "$tmp" '\(plist)'
            fi
            if ! /bin/launchctl print system/\(label) >/dev/null 2>&1; then
              /bin/launchctl bootstrap system '\(plist)'
            fi
            due=$(( $(/bin/date +%s) + \(minutes * 60) ))
            /usr/bin/printf '%s\\n' "$due" > \(directory)/next
            previous=""
            if [ -f \(deadlineFile) ]; then previous=$(/bin/cat \(deadlineFile)); fi
            /bin/mv \(directory)/next \(deadlineFile)
            if ! /usr/bin/pmset -a disablesleep 1; then
              if [ -n "$previous" ]; then
                /usr/bin/printf '%s\\n' "$previous" > \(directory)/next
                /bin/mv \(directory)/next \(deadlineFile)
              else
                /bin/rm -f \(deadlineFile)
              fi
              exit 1
            fi
            """)
        } else {
            steps.append("/usr/bin/pmset -a disablesleep " + (keepAwake ? "1" : "0"))
            steps.append("/bin/rm -f " + deadlineFile)
        }
        if removing {
            steps.append("""
            if /bin/launchctl print system/\(label) >/dev/null 2>&1; then
              /bin/launchctl bootout system/\(label)
            fi
            /bin/rm -f '\(plist)'
            """)
        }
        let operation = steps.joined(separator: "\n")
        if !hasLock { return operation }
        return "set -eu\numask 022\n/bin/mkdir -p " + directory
            + "\n/usr/bin/lockf -k " + lock + " /bin/sh -c " + quoted(operation)
    }
}
