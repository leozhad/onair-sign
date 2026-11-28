# Call detection on the Mac: when and which platform

Research date: 2026-11-25. Target Mac: Apple silicon, macOS 27.2.1 (build 26B131). Target HA: 2026.10.4 in Docker on the home LAN.

Anything I could not confirm from a source or a local test is marked **UNVERIFIED**.

## Bottom line

1. **Primary signal: Core Audio process objects.** A small helper can read which bundle IDs are capturing the mic right now. I compiled and ran a 30-line Swift probe on this Mac (macOS 27.2.1). It listed 54 audio process objects with readable bundle IDs, and macOS showed no permission prompt. The only active process at the time was `com.rode.rodecastercomp` (output only). The HA Companion app reports only *device* names, never the app.
2. **Mic state is not enough on its own.** Muted calls, calls with the mic off, and browser calls that drop the mic when muted all need a second signal per platform: Zoom's `CptHost` process, Teams log lines, the Chrome tab URL, and the Slack `huddle_state` field.
3. **Push to HA with a webhook trigger feeding a trigger-based template entity.** It needs no token and no broker, and it stays LAN-only by default. Use MQTT only if a broker already exists and you want Last Will "unavailable" handling.

## Bundle IDs installed on this Mac (read locally from each app's Info.plist)

| App | Version | Main bundle ID | Helper bundle IDs seen |
|---|---|---|---|
| Zoom | 7.2.5 (90525) | `us.zoom.xos` | `us.zoom.CptHost`, `us.zoom.ZoomMeeting`, `us.zoom.ZoomCefHelper.*`, `us.zoom.airhost`, … |
| Microsoft Teams (new) | 26289.204.5281.6363 | `com.microsoft.teams2` | `com.microsoft.teams2.helper` (WebView), `com.microsoft.teams2.modulehost` |
| Slack | 4.53.287 | `com.tinyspeck.slackmacgap` | `com.tinyspeck.slackmacgap.helper` (all Electron helpers) |
| Google Chrome | 158.0.8127.38 | `com.google.Chrome` | `com.google.Chrome.helper`, `com.google.Chrome.helper.renderer` |
| Amazon Chime | 5.23.22488 | `com.amazon.Amazon-Chime` | `com.amazon.Amazon-Chime.helper` |
| Meeting Maid (a meeting recorder, also installed) | – | `com.meetingmaid.app` | – |
| Home Assistant Companion | **not installed** in /Applications | – | – |

Electron and Chromium apps capture the mic in helper processes, so match bundle IDs by prefix. Omi measured a Discord call holding the mic in `com.hnc.Discord.helper.Renderer` ([Omi ConferencingApps.swift](https://github.com/BasedHardware/omi/blob/main/desktop/macos/Desktop/Sources/ConferencingApps.swift)). Which Zoom process actually holds the mic (`us.zoom.xos` or a helper) is **UNVERIFIED**, so match the `us.zoom.` prefix.

---

## 1. Home Assistant Companion app for macOS

Source: [companion.home-assistant.io sensors doc](https://companion.home-assistant.io/docs/core/sensors) and [docs source on GitHub](https://github.com/home-assistant/companion.home-assistant/blob/master/docs/core/sensors.md).

macOS-specific sensors (entity IDs as documented):

| Entity | Attributes | Notes |
|---|---|---|
| `binary_sensor.audio_input_in_use` ("Audio Input In Use") | none | Whether any mic is in use |
| `sensor.active_audio_input` ("Active Audio Input") | `All Audio Input`, `Active Audio Input` | **Device name** of the active mic, or `Inactive` |
| `binary_sensor.camera_in_use` ("Camera In Use") | none | Any camera in use |
| `sensor.active_camera` | `All`, `Active` | Camera **device name** |
| `binary_sensor.audio_output_in_use`, `sensor.active_audio_output` | same pattern | 2021.12+ |
| `sensor.frontmost_app` | `Bundle Identifier`, `Is Hidden`, `Launch Date`, `Owns Menu Bar` | Updates immediately when the frontmost app changes |
| `binary_sensor.active` | `Idle`, `Screensaver`, `Locked`, `Screen Off`, `Fast User Switched`, `Sleeping`, `Terminating` | Idle duration is configurable |
| `binary_sensor.focus` | none | Shared iOS/macOS sensor. Doesn't work if HA is in the Focus "Allowed Notifications" list |

- **Does it say which app is using the mic or camera? No.** The source builds the attributes from device names only. `InputOutputDeviceSensor.swift` fills `All <name>` / `Active <name>` with `$0.name` of devices ([source](https://github.com/home-assistant/iOS/blob/main/Sources/Shared/API/Webhook/Sensors/InputOutputDeviceSensor.swift)). The app does read per-process Core Audio objects internally (`HACoreAudioObjectProcess.swift`), but only to work out *direction* (input vs. output), not to report the app ([source](https://github.com/home-assistant/iOS/blob/main/Sources/Shared/API/Webhook/Sensors/CoreMedia%20and%20CoreAudio%20Helpers/HACoreAudioObjectProcess.swift)). The only app identity it exposes is `sensor.frontmost_app`, which shows the focused app, not the one on the call.
- **Latency:** the docs say macOS sensors update in the same situations as iOS "as well as immediately when some sensors change" ([doc](https://companion.home-assistant.io/docs/core/sensors#when-sensors-update)). The app installs Core Audio property listeners on devices and on `kAudioHardwarePropertyProcessObjectList`, so mic changes are event-driven ([source, lines 126-134](https://github.com/home-assistant/iOS/blob/main/Sources/Shared/API/Webhook/Sensors/InputOutputDeviceSensor.swift)). Exact end-to-end seconds: **UNVERIFIED**.
- **Important bug fix:** [PR #5757](https://github.com/home-assistant/iOS/pull/5757), "Fix macOS audio in-use sensors never activating", merged 2026-09-12. Before it, `Audio Input In Use` never activated (issue #5635) because listeners were registered in the wrong scope. It also stopped a USB headset playing music from reading as "mic in use". Using `gh api compare`, the fix is **not** in 2026.9.2 and **is** in 2026.9.3 (released 2026-09-30) and later. The latest release is 2026.10.3, from 2026-10-29 ([releases](https://github.com/home-assistant/iOS/releases)).
- **Earlier Bluetooth failures:** issues [#1984](https://github.com/home-assistant/iOS/issues/1984), [#2166](https://github.com/home-assistant/iOS/issues/2166), and [#2305](https://github.com/home-assistant/iOS/issues/2305) report the mic sensor not seeing Bluetooth headsets (AirPods, Jabra) during Teams/Meet calls. Issue [#3091](https://github.com/home-assistant/iOS/issues/3091) reports USB headset playback falsely setting "Audio Input In Use". Whether the 2026.9.3 process-based fix resolves the Bluetooth cases is **UNVERIFIED**.
- **Mac App Store:** yes. The same app, id1099568401, lists "Mac, Apple Watch, iPhone, iPad". The Mac listing says "macOS 13.3 or later" and the app is free ([App Store](https://apps.apple.com/us/app/home-assistant/id1099568401?platform=mac)). From 2026.8.0 the app dropped macOS 11 ([HA blog, 2026-07-07](https://www.home-assistant.io/blog/2026/07/07/companion-app-changing-support-for-apple-platforms/)). Whether Amazon's managed Mac allows installing it from the App Store: **UNVERIFIED**.

**Verdict:** the Companion app is a usable "mic or camera busy" fallback. It cannot tell you which platform you're on, and it sees nothing in a meeting where the mic and camera are both off.

## 2. Core Audio process objects

- **What the API gives you:** the macOS SDK header on this Mac (`AudioHardware.h` in Xcode's MacOSX.sdk) defines:
  - `kAudioHardwarePropertyProcessObjectList = 'prs#'` and `kAudioHardwarePropertyTranslatePIDToProcessObject = 'id2p'` on the system object;
  - the Process class properties `kAudioProcessPropertyPID 'ppid'`, `kAudioProcessPropertyBundleID 'pbid'` (CFString), `kAudioProcessPropertyDevices 'pdv#'`, `kAudioProcessPropertyIsRunning 'pir?'`, `kAudioProcessPropertyIsRunningInput 'piri'`, and `kAudioProcessPropertyIsRunningOutput 'piro'`.
  
  The header comment says `IsRunningInput` is 1 when "the process is running IO and there is at least one active input stream." Apple's doc pages exist ([IsRunningInput](https://developer.apple.com/documentation/coreaudio/kaudioprocesspropertyisrunninginput), [ProcessObjectList](https://developer.apple.com/documentation/coreaudio/kaudiohardwarepropertyprocessobjectlist), [BundleID](https://developer.apple.com/documentation/coreaudio/kaudioprocesspropertybundleid)), but their JSON gives no introduced-in version.
- **Minimum macOS version:** sources disagree. Cicada's comment says 14.2+ ([MicUsers.swift](https://github.com/wquguru/cicada/blob/main/Sources/Cicada/MicUsers.swift)). Omi marks its functions `@available(macOS 14.4, *)` ([ConferencingApps.swift](https://github.com/BasedHardware/omi/blob/main/desktop/macos/Desktop/Sources/ConferencingApps.swift)). This doesn't matter here: the API works on 27.2.1.
- **Local test on this Mac:** I compiled a 30-line Swift probe with `swiftc` in my session scratch directory and ran it. Nothing was installed. It walks `kAudioHardwarePropertyProcessObjectList` and reads PID, BundleID, IsRunningInput, and IsRunningOutput for each process. Result: 54 process objects, bundle IDs readable, no TCC prompt. Omi's code comment also says the API needs no permission.
- **Gotchas:**
  - Listeners on `kAudioProcessPropertyIsRunningInput` / `IsRunningOutput` reportedly don't fire, while `kAudioProcessPropertyIsRunning` and `kAudioProcessPropertyDevices` do ([Apple forum 770348](https://developer.apple.com/forums/thread/770348), quoted from the search snippet because the page blocked the fetch). Listen on the process list plus per-process `IsRunning`, then re-read `IsRunningInput`. Or simply poll every 1 s, which is cheap. The HA app observes the process list for this same reason (source comment, lines 130-134).
  - `kAudioProcessPropertyDevices` can return the output device as the input device after a mid-stream mic switch ([Apple forum 748257](https://developer.apple.com/forums/thread/748257)). Use `IsRunningInput`, not the device list.
- **Open-source code that uses these APIs** (from `gh search code kAudioProcessPropertyIsRunningInput`):

| Repo | File | Stars / last push | Notes |
|---|---|---|---|
| [BasedHardware/omi](https://github.com/BasedHardware/omi/blob/main/desktop/macos/Desktop/Sources/ConferencingApps.swift) | `ConferencingApps.swift` | 14,027 / 2026-11-25 | Best reference: bundle allowlist for call apps (Zoom, Teams, Slack, FaceTime, Webex…), browser prefixes, helper prefix matching, and a browser window-title fallback |
| [wquguru/cicada](https://github.com/wquguru/cicada/blob/main/Sources/Cicada/MicUsers.swift) | `MicUsers.swift` | 3,219 / 2026-11-25 | Maps helpers to the owning app by walking up the bundle ID. Excludes Apple system readers |
| [home-assistant/iOS](https://github.com/home-assistant/iOS/tree/main/Sources/Shared/API/Webhook/Sensors/CoreMedia%20and%20CoreAudio%20Helpers) | `HACoreAudioObjectProcess.swift`, `HACoreAudioRunningDevices.swift` | – | Uses direction only |
| [insidegui/AudioCap](https://github.com/insidegui/AudioCap/blob/main/AudioCap/ProcessTap/CoreAudioUtils.swift) | `CoreAudioUtils.swift` | – | Process list, PID-to-object, bundle ID helpers |
| [screenpipe PR #4613](https://github.com/screenpipe/screenpipe/pull/4613) | Rust | merged 2026-07-01 | "Audio-first" meeting start: mic goes active, then the owning process is attributed to a conferencing app or resolved to the meeting site for browsers |
| Others found | rowboatlabs/rowboat `mic-monitor.swift`, stenolabs/stenoai `mic_monitor.swift`, altic-dev/FluidVoice `MeetingAutoDetectSignals.swift`, IncarnaMind `callWatcher/mac.m` | – | Not reviewed in depth |

## 3. Per-platform signals

### Zoom (`us.zoom.xos`)
- **`CptHost` process during meetings.** The local bundle `us.zoom.CptHost` lives inside zoom.us.app. App Auto-Patch 3.7.7 (11-Nov-2026) changed its Zoom "in a call" check. Zoom keeps an `aomhost` process alive while the app is open, so they now treat a meeting as active when **`CptHost` is running, or Zoom has meeting media connections on UDP 8801** ([CHANGELOG](https://github.com/robjschroeder/App-Auto-Patch/blob/main/CHANGELOG.md)). Older sources: [brunerd gist](https://gist.github.com/brunerd/5ca9bf0605e82df1678fab644e50fbaf) (`pgrep CptHost`, 2022) and an [HA community thread (2020)](https://community.home-assistant.io/t/zoom-meeting-monitoring-to-ha/246336) where CptHost carries the meeting key.
- `CptHost` covers muted and mic-off meetings.
- Zoom versions before 5.9.3 held the mic after a meeting ended. That was fixed in 5.9.3 ([Zoom community](https://community.zoom.com/t5/Zoom-Meetings/Why-is-the-Zoom-app-listening-on-my-microphone-when-not-in-a/m-p/73908)).

### Microsoft Teams, new client (`com.microsoft.teams2`)
- **The Teams third-party/local API is not available in the new client.** Microsoft Q&A says the 3rd-party API "is not available on any platform in the new Teams client" ([MS answers](https://answers.microsoft.com/en-us/msteams/forum/all/third-party-app-api-disabled/df024bbc-b51c-4672-8771-2ec372d3c30d)). TEAMS2HA says Microsoft is deprecating the local API and that, as of 2026-07-26, Microsoft no longer exposes mute state ([TEAMS2HA README](https://github.com/jimmyeao/TEAMS2HA)).
- **Log parsing works:** TEAMS2HA v1.3.12 (2026-11-22, has a macOS aarch64 .dmg) reads `~/Library/Group Containers/UBF8T346G9.com.microsoft.teams/Library/Application Support/Logs`. It treats `NotifyCallActive` / `reportCallActive` / `reportCallAccepted` as call start and `NotifyCallEnded` as call end, tracked per call ID so a declined second call doesn't end the meeting ([log_watcher.rs](https://github.com/jimmyeao/TEAMS2HA/blob/master/tauri/src-tauri/src/log_watcher.rs)). Its code notes that macOS may refuse read access to that folder.
- **Older workaround:** [RobertD502/TeamsStatusMacOS](https://github.com/RobertD502/TeamsStatusMacOS) (50 stars, last push 2024-05-20) said new Teams stopped writing state to logs and used `powerd` logs (power assertions) instead. TEAMS2HA's 2026 code says the call lines are present, so the newer source wins. **UNVERIFIED** on this Mac's Teams build.
- **Mic signal:** a process under `com.microsoft.teams2*` with `IsRunningInput=1`. Which Teams process holds the mic is **UNVERIFIED**.

### Google Meet in Chrome (`com.google.Chrome`)
- Chrome captures audio in a helper process, `com.google.Chrome.helper` (found locally; Omi says the same).
- **Tab URL/title via AppleScript:** `tell application "Google Chrome" to get URL of every tab of every window` (patterns in [glallen01 gist](https://gist.github.com/glallen01/5e7602e5f4972c49fd9e8bf4cb0d19ee) and [vitorgalvao gist](https://gist.github.com/vitorgalvao/5392178)). Reading URL/title doesn't need "Allow JavaScript from Apple Events". That setting is only for running JS ([LobeHub skill note](https://lobehub.com/skills/spillwavesolutions-automating-mac-apps-plugin-automating-chrome)).
- The calling process needs Automation (Apple Events) consent for Chrome, which is a one-time prompt. A 2026 Apple discussions thread calls this pane "Privacy & Security > Device Control and Data Access" ([thread](https://discussions.apple.com/thread/256368349)). The macOS 27 pane name and whether Amazon MDM pre-sets or blocks this consent are **UNVERIFIED**.
- **Meeting URL pattern:** `https://meet.google.com/xxx-xxxx-xxx`. Omi says a joined Meet tab is titled `Meet - abc-defg-hij` and matches `^meet\s*[-–]\s*[a-z]{3}-[a-z]{4}-[a-z]{3}` (same Omi file).
- **Mute behavior:** Omi's code comment says "a browser drops mic input when muted, so a muted browser call is detected only via the window-title fallback." So a mic-only rule loses muted Meet calls. Not tested here: **UNVERIFIED** on Chrome 158.

### Slack Huddles (`com.tinyspeck.slackmacgap`)
- **Mic signal:** `com.tinyspeck.slackmacgap.helper` (Electron helper) with `IsRunningInput=1`. Omi lists Slack as a call app whose huddles hold the mic.
- **API signal:** the user object has `huddle_state` with values `default_unset`, `in_a_huddle`, and `available_for_huddle`, plus `huddle_state_call_id`, `huddle_state_channel_id`, and `huddle_state_expiration_ts` ([user object](https://docs.slack.dev/reference/objects/user-object/)).
  - `users.profile.get` needs **`users.profile:read`** (bot or user token), rate limit Tier 4, 100+/min ([method doc](https://docs.slack.dev/reference/methods/users.profile.get/)).
  - The push alternative is the `user_huddle_changed` event, which needs `users:read` (Events API / RTM) ([event doc](https://docs.slack.dev/reference/events/user_huddle_changed/)).
  - On an enterprise Slack workspace, a personal app with that scope probably needs admin approval: **UNVERIFIED**. This is a policy question to check before building it.
- Whether Slack releases the mic when you're muted in a huddle, or never opens it if you join with the mic off: **UNVERIFIED**. No source found. Test it with the probe.

### Amazon Chime (`com.amazon.Amazon-Chime`)
- AWS ended support for the Amazon Chime service on **2026-02-20** ([AWS admin guide](https://docs.aws.amazon.com/chime/latest/ag/amazon-chime-transition-features.html), [Chime support](https://answers.chime.aws/hc/en-us/articles/45510173388443-Support-for-Amazon-Chime-is-ending-February-20-2026)). Extended support ran to **2026-09-29** ([Chime support](https://answers.chime.aws/hc/en-us/articles/53823743261211-Extended-Support-for-Amazon-Chime-is-ending-September-8-2026-now-extended-to-September-29-2026)).
- Chime 5.23 is installed here. Detect it the same way: a process under the `com.amazon.Amazon-Chime` prefix with `IsRunningInput=1`. It's an Electron-style app with `.helper` bundles.

## 4. Existing open-source (and one commercial) tools

Stars and dates come from `gh repo view` / `gh release list` on 2026-11-25.

| Tool | Stars | Last release | Method | Identifies app? | Pushes to |
|---|---|---|---|---|---|
| [MuteDeck](https://mutedeck.com/help/features/integrating-with-home-assistant/) (closed source; free tier "Always free") | n/a | v4.13 blog 2026-10-29 | **UNVERIFIED** (not documented) | **Yes.** Webhook JSON has `call`, `control` (e.g. `google-meet`), `mute`, `video`, `share`, `record`. Supports Zoom, Teams, Meet, Webex, and Slack huddles ([press kit](https://mutedeck.com/press)) | HA webhook. v4.13 adds Shortcuts with the app name passed in ([blog](https://mutedeck.com/blog/2026-10-29-mutedeck-v4-13-your-apps-now-react-to-your-meetings)) |
| [jimmyeao/TEAMS2HA](https://github.com/jimmyeao/TEAMS2HA) | 51 | v1.3.12, 2026-11-22 | Teams logs + hardware signals + UI scraping for mute | Teams only | MQTT discovery with LWT availability |
| [fellowgeek/in-meeting](https://github.com/fellowgeek/in-meeting) | 18 | v1.1.0, 2026-09-12 | `kAudioDevicePropertyDeviceIsRunningSomewhere` + CoreMediaIO listeners | No, device level (per-device exclusions) | HTTP webhooks, `~/.in-meeting` file |
| [objective-see/OverSight](https://objective-see.org/products/oversight.html) | 697 | v2.4.0, 2024-09-24 | Mic/camera monitor | **Yes, process.** The "Action" script is passed device and process parameters ([product page](https://objective-see.org/products/oversight.html)) | Your script (curl to HA) |
| [RobertD502/TeamsStatusMacOS](https://github.com/RobertD502/TeamsStatusMacOS) | 50 | none (push 2024-05-20) | Teams log / `powerd` log, every 2 s | Teams only | HA webhook to `input_text` |
| [uncannyowly/pyTeamsStatus](https://github.com/uncannyowly/pyTeamsStatus) | 14 | v1.0.0, 2026-11-09 | New Teams log parsing | Teams only | HA. macOS support **UNVERIFIED** |
| [kurama/mute](https://github.com/kurama/mute) | 4 | v2.0.2, 2026-08-09 | DeviceIsRunningSomewhere + `AVCaptureDevice.isInUseByAnotherApplication` | No | Focus/DND only |
| [home-assistant-plugins/macos-mqtt](https://github.com/home-assistant-plugins/macos-mqtt) | 7 | v2.1.0, 2026-06-22 | MQTT discovery bridge (volume, media, sensors) | No mic/meeting sensor in README (**UNVERIFIED** that none exists) | MQTT |
| [dennispg/macquitto](https://github.com/dennispg/macquitto) | 1 | v1.0.0, 2026-02-13 | MQTT discovery (volume, lock, focus, battery) | No meeting sensor in README | MQTT |
| [liftedkilt/gonair](https://github.com/liftedkilt/gonair) | 1 | v1.0.0, 2023-08-18 | Webcam via `log stream` | No | MQTT |
| [darrenpmeyer/pyzoomproc](https://github.com/darrenpmeyer/pyzoomproc) | 2 | none (2022-01-31) | Zoom process watch | Zoom only | Scripts |
| [kaledev/on-air](https://github.com/kaledev/on-air), [triblondon/on-air-lights](https://github.com/triblondon/on-air-lights), [tradiff/OnAirLightMacOS](https://github.com/tradiff/OnAirLightMacOS) | 2–3 | none (2021–2024) | Webcam on/off | No | MQTT / Pi |
| HA Companion app (above) | – | 2026.10.3 | Device-level mic/cam + frontmost app | No | mobile_app |

No open-source tool found does what's needed here: identify Zoom, Teams, Meet, Slack, and Chime by bundle ID and push the result to HA. Omi and Cicada contain the right detection code, but they are meeting-recorder apps, not HA publishers.

## 5. False positives and false negatives

| Case | Effect on a mic-only rule | Mitigation | Source |
|---|---|---|---|
| Siri, Dictation, Voice Control, Voice Memos, System Settings Sound meter | False positive | Allowlist call-app bundle IDs. Cicada drops `com.apple.*` except Safari/FaceTime | [Cicada](https://github.com/wquguru/cicada/blob/main/Sources/Cicada/MicUsers.swift), [Apple discussions: Siri shown as mic user](https://discussions.apple.com/thread/254599488) |
| Dictation apps (Whisper-style), meeting recorders (`com.meetingmaid.app` installed here) | FP if not allowlisted. If a recorder records the mic during a call, the call app usually still holds the mic too (**UNVERIFIED** per recorder) | Allowlist only. Omi ranks call surfaces above dictation apps | [Omi](https://github.com/BasedHardware/omi/blob/main/desktop/macos/Desktop/Sources/ConferencingApps.swift) |
| FaceTime | It's a real call, but not on your platform list | Add `com.apple.FaceTime` if you want it | Omi list |
| Browser tab holding the mic for something other than Meet (web softphone, dictation site) | FP for "Meet" | Require Chrome mic **and** a `meet.google.com/xxx-xxxx-xxx` tab | Omi title pattern |
| Muted Meet (Chrome drops mic input) | False negative | Latch on the Meet tab (see logic below) | Omi comment |
| Muted Zoom / Teams (native apps keep the mic open while muted) | Fine | – | Omi comment ("Native call apps keep the mic open even when muted"). Not tested locally |
| Zoom meeting joined with "don't connect audio" / mic off | FN | `CptHost` running | [App Auto-Patch 3.7.7](https://github.com/robjschroeder/App-Auto-Patch/blob/main/CHANGELOG.md) |
| Teams meeting with mic and camera off | FN | Teams log call state | [TeamsStatusMacOS README](https://github.com/RobertD502/TeamsStatusMacOS), [TEAMS2HA](https://github.com/jimmyeao/TEAMS2HA) |
| Slack huddle joined with mic off | FN (**UNVERIFIED** whether Slack opens the mic anyway) | `huddle_state == in_a_huddle` via API, if a token is allowed | [Slack user object](https://docs.slack.dev/reference/objects/user-object/) |
| Bluetooth headsets | Broke the HA *device-level* sensor in 2021–2023. Per-process `IsRunningInput` doesn't depend on the device type, so it should work (inference, **UNVERIFIED**) | Off-delay of about 10 s to ride through HFP/A2DP switching | HA issues [#1984](https://github.com/home-assistant/iOS/issues/1984), [#2166](https://github.com/home-assistant/iOS/issues/2166) |
| USB duplex headset or RODECaster playing music | FP with device-level `DeviceIsRunningSomewhere` | Per-process input direction (what HA 2026.9.3 switched to) | [HA PR #5757](https://github.com/home-assistant/iOS/pull/5757), [#3091](https://github.com/home-assistant/iOS/issues/3091) |
| Mic switched mid-call | Device list may be wrong | Use `IsRunningInput` only | [Apple forum 748257](https://developer.apple.com/forums/thread/748257) |
| Laptop sleeps, leaves the LAN, or the helper crashes mid-call | HA stuck "on" | Heartbeat + `auto_off` (webhook) or MQTT LWT | [HA template auto_off](https://www.home-assistant.io/integrations/template/), [TEAMS2HA LWT](https://github.com/jimmyeao/TEAMS2HA) |

## Proposed detection logic

A small Swift LaunchAgent helper, unsandboxed like in-meeting and Omi. **Building and loading it means installing software on a work laptop. Check your employer's policy first.**

The helper polls once a second, or listens on `kAudioHardwarePropertyProcessObjectList` and per-process `kAudioProcessPropertyIsRunning` and then re-reads the input flag.

```
mic_apps  = { owner(bundleID) for each process where IsRunningInput == 1 }   # prefix-match helpers to the app
out_apps  = { owner(bundleID) for each process where IsRunningOutput == 1 }

zoom  = "us.zoom.xos"               in mic_apps  OR  process named "CptHost" exists
teams = "com.microsoft.teams2"      in mic_apps  OR  teams_log_call_active          # optional log reader
slack = "com.tinyspeck.slackmacgap" in mic_apps  OR  slack_huddle_state == "in_a_huddle"   # optional, needs token
chime = "com.amazon.Amazon-Chime"   in mic_apps
meet  = meet_tab_open AND ( "com.google.Chrome" in mic_apps
                            OR (meet_latched AND "com.google.Chrome" in out_apps) )   # out_apps part UNVERIFIED
        where meet_tab_open = any Chrome tab URL matches ^https://meet\.google\.com/[a-z]{3}-[a-z]{4}-[a-z]{3}
        (AppleScript, run only while Chrome is running, every 5 s)
        meet_latched = Meet started via the mic rule and the Meet tab is still open

in_call  = any(zoom, teams, slack, chime, meet)
platform = the one that turned true most recently (tie-break: zoom > teams > meet > slack > chime)

debounce: report ON after the signal holds 2 s; report OFF after it is absent 10-15 s
ignore:   everything else, including com.apple.* (Siri, dictation), recorders, dictation apps
extras:   camera_on from CoreMediaIO kCMIODevicePropertyDeviceIsRunningSomewhere (device level, not used for identity)
```

Why this order: the Core Audio process list is the only signal that is per-app, needs no permission, and covers all five platforms at once. `CptHost`, the Teams log, the Meet tab, and `huddle_state` exist to catch the muted and mic-off cases that the mic signal misses.

Verify these locally before trusting them (all **UNVERIFIED**):
1. Which Zoom and Teams process holds the mic.
2. Whether a muted Slack huddle keeps `IsRunningInput=1`.
3. Whether Chrome keeps an output stream on a muted Meet.
4. Whether Bluetooth calls register.

Rerun the probe (`$KIROCREW_SCRATCH/micprobe` from this session, or recompile `micprobe.swift`) once during a call on each platform.

## Pushing to Home Assistant

| Option | How | Pros | Cons |
|---|---|---|---|
| **Webhook trigger (recommended)** | `POST http://<ha>:8123/api/webhook/<id>` with JSON. By default it accepts POST/PUT from the local network only (`local_only: true`) ([HA webhook trigger](https://www.home-assistant.io/triggers/webhook/)) | No token on the Mac, LAN-only by default, one HTTP call | The webhook ID is the only secret ("treat it like a password"). Off-LAN updates need Nabu Casa's cloud webhook URL **and** `local_only: false` |
| REST API | `POST /api/states/<entity_id>` with `Authorization: Bearer <long-lived token>` ([HA REST API](https://developers.home-assistant.io/docs/api/rest/)) | Simple | Docs say it only sets a state representation, not a real entity. A long-lived token has full admin rights, so keep it in Keychain |
| MQTT discovery | Publish config to `homeassistant/binary_sensor/<node>/<object>/config` and state to your own topic ([HA MQTT](https://www.home-assistant.io/integrations/mqtt/)) | Real device/entities, retained state, LWT marks the sensor unavailable when the Mac drops off | Needs a broker. HA in Docker has no add-ons, so that means a separate Mosquitto container |

Recommended HA config: a trigger-based template binary sensor fed by the webhook. `auto_off` turns it off if heartbeats stop (laptop asleep or off-LAN). Docs: `auto_off` "requires a trigger" and sets how long until the entity turns off after it rendered on ([template docs](https://www.home-assistant.io/integrations/template/)). Whether each new trigger restarts the `auto_off` timer is **UNVERIFIED**, so test it.

```yaml
template:
  - triggers:
      - trigger: webhook
        webhook_id: !secret mac_call_webhook_id
        allowed_methods: [POST]
        local_only: true
    binary_sensor:
      - name: "Mac on call"
        state: "{{ trigger.json.in_call | bool }}"
        auto_off: "00:03:00"          # helper re-posts every 60 s while in a call
        attributes:
          platform: "{{ trigger.json.platform }}"     # zoom | teams | meet | slack | chime | none
          mic_active: "{{ trigger.json.mic_active }}"
          camera_active: "{{ trigger.json.camera_active }}"
```

Helper payload: `{"in_call": true, "platform": "zoom", "mic_active": true, "camera_active": false}`. Post it on every change and every 60 s while `in_call` is true.

If you'd rather not build anything yet, there are two lower-effort fallbacks:
- **MuteDeck:** has a webhook with an app identity and a free tier. It's closed source, and installing it on the corporate Mac is a policy question.
- **HA Companion app:** `binary_sensor.audio_input_in_use` + `binary_sensor.camera_in_use`, version 2026.9.3 or later. Gives no platform.
