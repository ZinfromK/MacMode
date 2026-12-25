# MacMode 2.1.1

[한국어](../README.md) · [English](../README.en.md)

## Build and test

On macOS with recent Xcode Command Line Tools and a macOS SDK that supports both Intel and Apple silicon targets, run the following in the repository root. No external packages are required.

```sh
./test.sh
./build.sh
```

The app is built in `build/MacMode.app` with a local ad-hoc signature. The build combines arm64 and x86_64 slices using lipo. You can inspect the current power state without changing it.

```sh
build/MacMode.app/Contents/MacOS/MacMode --status
build/MacMode.app/Contents/MacOS/MacMode --battery-status
```

Tests use mock power commands and shortcuts in temporary directories. They exercise timer expiry, cancellation and rollback, battery transitions, headset matching, stale command cancellation and reconnect sequencing. A passing test does not prove a particular Mac will remain awake.

## Distribution

See [release instructions](release.md) for Developer ID signing, Apple notarization and verification of the downloadable ZIP. Ordinary builds and tests require no paid account.

## System changes

- MacMode uses the system administrator prompt for `pmset -a disablesleep 1` and `pmset -a disablesleep 0`. These affect AC and battery across the entire system. Allow Sleep sets the override to zero. It does not restore an earlier override from a different utility.
- The timer uses a root-owned queue under `/private/var/db/com.github.zinfromk.MacMode` and a launch daemon at `/Library/LaunchDaemons/com.github.zinfromk.MacMode.restore.plist`. Its worker checks a wall-clock deadline up to every 15 seconds while pending. It can run after quitting the app. A sleeping or powered-off Mac cannot process a deadline until awake. The time may shift if you change the clock.
- **Remove Timer Helper** allows sleep, cancels the deadline, unloads the service and removes the plist. An inactive directory and lock file may remain. A new timed session installs the helper again. The timer needs the system lockf utility.
- **Prefer iPhone** requests Bluetooth access when used. It responds to connections and checks the selected paired headset periodically, with backoff during reconnect loops. The Mac cannot choose an iPhone audio route. Auto retries the Mac connection once on a manual mode transition. The app does not rewrite Apple’s switching preferences.
- The optional charging controls run shortcuts named `MacMode 80` and `MacMode 100`. Verify the actions before enabling them. A completed shortcut is not proof of the system charge limit. The app distinguishes a reported limit from a recent request.

## 잠자기 복구 / Recover sleep

앱을 열 수 없다면 관리자 계정의 터미널에서 아래 명령으로 시스템 잠자기를 다시 허용할 수 있습니다. 전원과 배터리에 모두 적용됩니다. 이 명령은 타이머 도우미를 삭제하지 않아요. 앱을 다시 열 수 있을 때 **MacMode → 타이머 도우미 제거**를 선택하세요.

If the app is unavailable, an administrator can allow sleep again in Terminal. This affects both battery and AC. It does not uninstall the helper. Use **Remove Timer Helper** when the app is available.

```sh
sudo /usr/bin/pmset -a disablesleep 0
/usr/bin/pmset -g
```

## Reporting a problem

Use the [issue forms](https://github.com/ZinfromK/MacMode/issues/new/choose). Include the macOS version, chip family, power source, external display state and a short reproduction. Never share passwords, serial numbers, Bluetooth addresses, personal paths or unredacted logs.
