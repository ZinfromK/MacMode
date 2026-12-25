<p align="center"><img src="MacMode.png" width="106" alt="MacMode"></p>
<h1 align="center">MacMode</h1>
<p align="center"><b>Keep your MacBook awake with the lid closed.</b></p>
<p align="center"><a href="https://github.com/ZinfromK/MacMode/releases/latest/download/MacMode.zip"><b>Download for Mac</b></a>　·　<a href="README.md">한국어</a>　·　<a href="https://github.com/ZinfromK/MacMode/issues/new/choose">Give feedback</a></p>

Finish an export or a download with the lid closed. Choose a timer between **5 minutes and 24 hours** or stay awake until you turn it off. When the timer expires, macOS can sleep again.

**Release 2.1.1** targets macOS 13 or later. The universal app contains Apple silicon and Intel binaries. The interface and Bluetooth switching were tested on an Apple silicon MacBook. Intel hardware and lid behavior across OS versions remain unverified.

## Install

1. Download **MacMode.zip** using the link above or from [Releases](https://github.com/ZinfromK/MacMode/releases/latest). The source archives are for developers.
2. Unzip and move **MacMode.app** to **Applications**. Quit the old version before replacing it.
3. Open MacMode. Use **Language** at the bottom to select System, 한국어 or English. The interface updates immediately.

**First launch** — The app in the 2.1.1 release ZIP is signed with Developer ID and notarized by Apple. If macOS asks whether to open an app downloaded from the internet, confirm the source and choose **Open**. If macOS cannot verify the developer or reports damage or malware, stop and check the [latest release](https://github.com/ZinfromK/MacMode/releases/latest). Managed Macs may have additional restrictions. [Apple’s app security guide](https://support.apple.com/en-us/102445)

## Start with five minutes

1. Put your MacBook on a ventilated desk. Start a noncritical task with visible progress.
2. Choose **Closing the lid → 5 min → Start Timer**. Read the prompt and approve the system change as an administrator. Wait for the end time to appear before closing the lid.
3. Open the lid a minute later to check progress. Use **Allow Sleep** to cancel early or check that sleep is allowed again when the timer ends.

| Control | Result |
| --- | --- |
| Start Timer | A system helper restores sleep even if you quit the app. |
| Stay Awake | The change persists after quitting. Turn it off manually. |
| Allow Sleep | Cancels the timer and allows sleep. The Mac may stay awake if another app requires it. |

**Sleep settings change system-wide, on both battery and AC.** Lock your screen manually before stepping away. Watch heat and battery use. Always allow sleep before putting your Mac in a bag. [Apple’s temperature guidance](https://support.apple.com/en-us/102336)

## Optional settings

Skip both features if you only want lid control.

**AirPods.** Click **Choose**, grant Bluetooth access and pick a paired headset. Use the last four characters to distinguish matching names. **Prefer iPhone** disconnects only those headphones from this Mac. Select them on your iPhone in Control Center. Sound can briefly switch to Mac speakers. Returning to **Auto** tries one Mac connection, then leaves switching to macOS. Click **Connect** to retry. If you see **Mac connected** but hear no sound, choose your headphones under **Sound**. **Mac output** means they are the default output. If needed, change Connect to This Mac to Automatically in [Apple’s switching settings](https://support.apple.com/en-us/104988).

**Charging.** [Apple’s charge limit](https://support.apple.com/en-us/102338) requires Apple silicon and macOS 26.4 or later. Skip this feature if Shortcuts does not offer **Set Battery Charge Limit**.

| Exact shortcut name | Limit | Until Tomorrow |
| --- | --- | --- |
| `MacMode 80` | 80% | Off |
| `MacMode 100` | 100% | On |

Create the two shortcuts yourself with only that action. Click **Set Up → Check Names**. The app checks for missing and duplicate names only. **Trip** returns to **Daily** when you unplug and reconnect. If you start on battery, the first connection is for charging before departure. Leave the app running to detect these changes.

## Help and feedback

- If the Mac sleeps, check the displayed setting and timer after approval. Power policies, other utilities and individual apps can affect results. Test your own workload before relying on this.
- If it stays awake, choose **Allow Sleep** and check other sleep utilities and external displays.
- To uninstall, choose **Allow Sleep**. If you used the timer, choose **MacMode → Remove Timer Helper** from the top menu and approve. Quit and move the app to Trash. [Technical notes and recovery](docs/technical.md)
- Click **Feedback** or [open an issue](https://github.com/ZinfromK/MacMode/issues/new/choose) with a GitHub account. Korean and English are welcome. Issues are public. Remove identifying information before submitting.

MacMode has no accounts, ads, analytics or automatic log uploads. It stores preferences and the selected headset name and address locally. Guide and Feedback open GitHub in your browser. Free to download, build and run for personal use.
