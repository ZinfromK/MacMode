#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
base="$(mktemp -d /tmp/macmode-test.XXXXXXXX)"
trap 'rm -rf "$base"' EXIT
cache="${1:-$base/cache}"
swiftc -module-cache-path "$cache" Language.swift HeadsetPolicy.swift Route.swift airpods-test/main.swift -o "$base/audio"
"$base/audio"
swiftc -module-cache-path "$cache" Language.swift Battery.swift Controls.swift battery-test/main.swift -o "$base/battery"
"$base/battery"
swiftc -module-cache-path "$cache" Language.swift SleepTimer.swift timer-test/main.swift -o "$base/timer"
"$base/timer" "$base"
cd "$base"
printf '#!/bin/sh\nexit 0\n' >launchctl
cat >pmset <<'END'
#!/bin/sh
echo "$@" >> actions
test ! -f simulateFailure
END
chmod +x pmset launchctl
for script in schedule extend allow keep remove worker; do
    /bin/sh -n "$script"
    # Only run fixtures with all privileged destinations and commands replaced.
    ! grep -Eq '/usr/bin/pmset|/Library/LaunchDaemons/|/bin/launchctl|/private/var/db/' "$script" || exit 1
done
/bin/sh schedule
first=$(cat db/pending/deadline)
test $((first - $(date +%s))) -ge 7190
plutil -lint job.plist
/bin/sh extend
test $(cat db/pending/deadline) -gt "$first"
touch simulateFailure
if /bin/sh schedule; then exit 1; fi
test $(cat db/pending/deadline) -gt "$first"
rm simulateFailure
/bin/sh allow
test ! -e db/pending/deadline
test "$(tail -1 actions)" = '-a disablesleep 0'
/bin/sh keep
test ! -e db/pending/deadline
test "$(tail -1 actions)" = '-a disablesleep 1'
echo "PASS simulated timer, extension, failed change rollback, allow sleep, indefinite awake"
echo 1 > db/pending/deadline
/bin/sh worker
test "$(tail -1 actions)" = '-a disablesleep 0'
test ! -e db/pending/deadline
/bin/sh schedule
/bin/sh remove
test ! -e db/pending/deadline
test ! -e job.plist
test "$(tail -1 actions)" = '-a disablesleep 0'
echo "PASS timer expiry and removal"
