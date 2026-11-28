# D. Presence ("is HE home, which room") and spoken announcements

Researched 2026-11-25 for: Home Assistant 2026.10.4 in Docker on a Synology NAS (no add-ons), HA iOS Companion app on the owner's iPhone, UniFi Network integration with one AP per room (office, living room, dining room, bedroom), Sonos in office, living room and bedroom, Nabu Casa cloud, Echos not in HA.

Every claim has a source. **UNVERIFIED** marks things I could not confirm from a live source. Community-forum claims are labeled as such.

---

## Bottom line

1. **Home/away for him only:** use his `person` entity with two trackers: the iOS app GPS tracker and the UniFi tracker for *his* iPhone. Set his iPhone's Private Wi-Fi Address for the home SSID to **Fixed** (iOS 18+ default on WPA2/WPA3) or **Off**, so UniFi sees one stable MAC. Leave the UniFi option "Ignore Wi-Fi clients with private (randomized) MAC addresses" **off**, because a Fixed private address is still a locally administered MAC. The person entity prefers the router tracker while home and GPS while away, which suits this use. The spouse's devices never touch this entity.
2. **Which room, cheaply:** read the `ap_mac` attribute on his iPhone's **UniFi** device_tracker. UniFi pushes it server-side, so iOS background limits don't apply, unlike the iOS app's BSSID sensor. Map AP MAC to room in a template sensor. Expect roaming "stickiness" (the phone stays on a farther AP), so treat it as a hint, and use his Mac (file B) as the stronger "he is at the office desk" signal.
3. **Bermuda BLE (HACS) + ESP32 proxies + Private BLE Device (IRK)** gives real per-person room presence for iPhone and Apple Watch with no app. It needs one ESP32 per room, IRK capture, and tuning. iOS has documented BLE advertising gaps. Do this only if the AP-based room hint proves too coarse.
4. **Announcements:** Sonos with `media_player.play_media` + `announce: true` + `extra: volume:` ducks the music and restores it. `tts.speak` already sends `announce: true`, but it can't set a volume, so use the `media-source://tts/...` URL form when you need a fixed volume. Nabu Casa TTS works now. Local Piper is a separate `rhasspy/wyoming-piper` container (amd64/arm64) added through the Wyoming integration.
5. **Echo:** if you want Echo speech with dynamic text, the HA **core "Alexa Devices"** integration (2025.6+) gives `notify.*_speak` / `notify.*_announce` entities that take arbitrary text. It uses Amazon's unofficial API and has had regressions in 2026. The **Nabu Casa Alexa Smart Home** route (a sensor triggers an Alexa Routine) is officially supported, but the routine's announcement is **fixed text** (community-sourced). Alexa Media Player (HACS) is actively maintained (v5.22.1, 2026-11-23) but has a long history of auth breakage.
6. **Automation:** calendar trigger with `offset: -00:03:00`, mode `queued`, conditions `person.<owner> == home`, a time window, and "not already in a call" (file B's sensor). HA reads calendars every 15 minutes, so events created less than about 18 minutes before start may not fire.

---

## 1. Presence

### 1.1 HA iOS app: location and zones

- **When location is sent:** zone enter/exit, iBeacon detected/lost (iOS), app opened, background fetch, a "request location update" push notification, URL handler/X-callback, a significant location change, and manual refresh. `sensor.last_update_trigger` shows the cause of the latest update. [Companion docs: Location](https://companion.home-assistant.io/docs/core/location)
- **Inside HA zones:** the iOS app registers geofences for every HA zone at launch and reports enter/exit. [Companion docs: Location](https://companion.home-assistant.io/docs/core/location)
- **Outside zones:** iOS "significant location change" only. The docs describe roughly one update per cell-tower change, after a couple of hours, or on a connectivity change, and quote Apple's "500 meters or more" figure. [Companion docs: Location](https://companion.home-assistant.io/docs/core/location)
- **Real-world reliability:** a July 2026 forum thread (HA in Docker, permissions "Always", Background App Refresh on) reports a home-zone exit that HA didn't register until the app was opened 17 minutes later. [Community thread, 2026](https://community.home-assistant.io/t/ios-companion-app-only-updates-location-after-opening-app-background-zone-exit-delayed/1017751). Standard checklist: Location "Always", accuracy "Full/Precise", Background Refresh enabled. [Community thread](https://community.home-assistant.io/t/issue-with-iphone-device-trackers-in-home-assistant/594786)
- **"Zone Name Only" mode** sends just zone names, without coordinates. On Core 2026.6+ it reports every matching zone, passive zones included. [Companion docs: Location](https://companion.home-assistant.io/docs/core/location)
- **iBeacon in the iOS app = detection only, for zones.** You add beacon UUID/major/minor to a zone. iOS then uses the beacon for zone **enter** (not exit) triggers. [Companion docs: Location, iBeacons](https://companion.home-assistant.io/docs/core/location)
- Minimum effective geofence radius of about 100 m on iOS: users report that smaller zone radii behave like 100 m. [Community thread](https://community.home-assistant.io/t/help-with-zone-radius/279142). **UNVERIFIED** against Apple or HA docs.

### 1.2 SSID and BSSID sensors on iOS

- `sensor.ssid` and `sensor.bssid` exist. BSSID is "the MAC address of the wireless access point your phone is connected to", and both report `Not Connected` when off Wi-Fi. [Companion docs: Sensors](https://companion.home-assistant.io/docs/core/sensors)
- **Update frequency:** iOS sensors update only on location change, periodically while the app is in the foreground, on pull-to-refresh, "in the background at a rate determined by iOS", or on an Update Sensors shortcut or push. With **Local Push** enabled (Core 2022.6+), periodic updates also happen. [Companion docs: Sensors, "When sensors update"](https://companion.home-assistant.io/docs/core/sensors)
- **Local Push needs an Internal URL and the home SSIDs configured as internal.** It keeps a WebSocket open while the phone is on home Wi-Fi. [Companion docs: Local Push](https://companion.home-assistant.io/docs/notifications/notification-local)
- **AP changes are not reported in real time:** in GitHub issue #4024 (Nov 2025, iPhone 16 Pro Max, iOS 26.1), the BSSID changed in HA only after the app was opened. The app maintainer replied that Local Push is "the only workaround" and is "best effort, not guaranteed", because "iOS just doesn't allow" real-time updates. [home-assistant/iOS #4024](https://github.com/home-assistant/iOS/issues/4024)

### 1.3 UniFi tracking of an iPhone with Private Wi-Fi Address

- **iOS 18+ modes:** Off (hardware MAC), **Fixed** (a private MAC per network that "doesn't rotate, regardless of the network's security or length of time since you last joined"), and Rotating (changes every 2 weeks). Fixed is the default on WPA2-or-stronger networks. Rotating is the default on weak or open networks. [Apple Support 102509](https://support.apple.com/en-us/102509); [Apple Platform Security guide](https://support.apple.com/en-nz/guide/security/sec31e483abf/web)
- **When a Fixed address still changes:** after Erase All Content and Settings or Reset Network Settings, and after "Forget This Network" (unless re-forgotten within 24 h). [Apple Support 102509](https://support.apple.com/en-us/102509)
- Forum report that 18.4.1 changed the WPA2/3 default to Fixed (from Rotating on 18.4.0 and earlier). [Apple Community thread](https://discussions.apple.com/thread/256050265). This is a user report. Apple's docs only state the current default.
- **HA UniFi docs:** "Presence detection is not compatible with Client MAC Address Randomization"; disable it per network on the client. They also describe a new option to **ignore** clients with locally administered MACs. [HA UniFi docs](https://www.home-assistant.io/integrations/unifi/). My reading: a Fixed private address is stable on your SSID, so tracking works. Don't turn on the ignore option, because a Fixed address is locally administered and would be skipped. The skip logic is visible in the integration source (`option_ignore_local_mac` + `is_locally_administered_mac`). [core unifi/device_tracker.py](https://github.com/home-assistant/core/blob/dev/homeassistant/components/unifi/device_tracker.py)
- **"Consider home" timing:** the UniFi option "Time in seconds from last seen until considered away" defaults to **300 s**. It's an integration-wide option, not per device. [HA UniFi docs](https://www.home-assistant.io/integrations/unifi/)
- **Other UniFi gotchas (official docs):** if trackers stay "home" after you leave, disable 802.11r Fast Roaming. HA and the UniFi controller clocks must be in sync, or devices won't be marked home. [HA UniFi docs](https://www.home-assistant.io/integrations/unifi/)
- iPhones drop Wi-Fi when asleep, which makes the UniFi tracker flap. [Community thread (2019)](https://community.home-assistant.io/t/device-tracker-set-consider-home-for-a-single-device/135659). A longer detection time (for example 600 to 900 s) is the usual mitigation. **UNVERIFIED** as a specific best value.
- The UniFi tracker is disabled by default for clients the user didn't select, so enable the iPhone's tracker entity. [Community thread](https://community.home-assistant.io/t/unifi-aps-as-presence-detection-for-automation/606448?page=2)

### 1.4 Combining trackers in a `person`

Official order of precedence [HA Person docs](https://www.home-assistant.io/integrations/person/):
- If one or more **connection (stationary) trackers** (router, BLE) are home, the most recently updated one wins.
- Otherwise, the most recently updated **position (GPS) tracker** wins.
- Otherwise, the latest tracker with `not_home` wins.
- In short: at home, connection trackers decide first; away from home, GPS decides first.

What this means here: put his iOS GPS tracker and his iPhone's UniFi tracker on `person.<owner>`. If the iPhone sleeps and UniFi goes `not_home` while GPS still says home, the person stays home. After he leaves, the person flips to away when UniFi times out (default 300 s) or when GPS reports first, whichever is later. Typically that means 5 minutes or more of "still home" after leaving. That only matters for the sign, because a missed "away" means the sign lights while he's gone. The spouse's phone never affects his person entity. (Inference from the documented rules above.)

### 1.5 BLE room presence: Bermuda (HACS) and ESPresense

- **Bermuda:** tracks BLE devices by Area using ESPHome Bluetooth proxies or Shelly Gen2+ devices. It supports IRK-resolved devices via the core **Private BLE Device** integration: "Once your iOS device … is set up in Private BLE Device, it will automatically receive Bermuda sensors." [Bermuda README](https://github.com/agittins/bermuda/blob/main/README.md). Latest release is v0.8.7, 2026-07-11 (`gh release list -R agittins/bermuda`).
- **Private BLE Device (core):** resolves rotating Resolvable Private Addresses from the device's IRK. You can get the IRK for an iPhone or Apple Watch from Keychain Access on a Mac signed in to the same iCloud account. It also reports estimated distance to the nearest proxy. [HA Private BLE Device docs](https://www.home-assistant.io/integrations/private_ble_device/). Alternative IRK capture with an ESP32 that emulates a heart-rate monitor (2026 guide): [Community guide](https://community.home-assistant.io/t/guide-grabbing-your-phone-watch-bluetooth-irks-2026-edition/968791)
- **Real-world result (Dec 2025):** about 10 s room detection with Seeed XIAO ESP32-C6/C3 proxies plus an external antenna, roughly $5 per board. The iPhone was "significantly more reliable" than an Apple Watch Ultra 3, which jumped rooms. Tuning per-scanner RSSI offsets took days. The author recommends a mmWave sensor where you only need "someone", not "who". [Derek Seaman, 2025-12](https://www.derekseaman.com/2025/12/home-assistant-track-whos-in-each-room-with-esphome-bermuda-ble.html)
- **Can an iPhone be tracked by BLE in the background?** Yes, through its own IRK-resolvable advertisements, with no app needed. There are known gaps:
  - iOS 18.3+ devices go "extended periods without any apparent BLE advertising", probably for power saving during screen-off. [home-assistant/iOS #3583](https://github.com/home-assistant/iOS/issues/3583); the tracking issue [agittins/bermuda #375](https://github.com/agittins/bermuda/issues/375) is still **open** (checked 2026-11-25).
  - On some devices, advertising stops while the HA app is in the **foreground**. [home-assistant/iOS #3583](https://github.com/home-assistant/iOS/issues/3583)
  - ESPresense docs: some iOS devices don't emit while the screen is off. A paired Apple Watch, Handoff, or similar background services may keep the phone advertising. [ESPresense: Apple](https://espresense.com/beacons/apple)
- **iOS app "BLE Transmitter" (iBeacon):** documented only in the **Android** sensors section of the Companion docs. [Companion docs: Sensors](https://companion.home-assistant.io/docs/core/sensors). Forum posts say iOS doesn't allow background iBeacon transmission. [Community (2020)](https://community.home-assistant.io/t/area-room-presence-detection-for-mobile-devices-using-esp32-based-ble-beacons/202622/62), [Community (2022)](https://community.home-assistant.io/t/esphome-component-for-espresense-like-room-tracking/386678/37). Treat it as **not available on iPhone**. Use IRK instead.
- **ESPresense:** needs dedicated ESP32 nodes and MQTT, which would be another container here. It supports Apple IRK enrollment. [ESPresense: Apple](https://espresense.com/beacons/apple). Seaman found it harder to set up than Bermuda. [Derek Seaman](https://www.derekseaman.com/2025/12/home-assistant-track-whos-in-each-room-with-esphome-bermuda-ble.html)
- **Docker/Synology specifics:**
  - There's no ESPHome Device Builder add-on in HA Container. The ready-made ESPHome Bluetooth Proxy firmware can be flashed from the browser at [esphome.io/projects](https://esphome.io/projects/).
  - The HA Bluetooth docs' D-Bus/BlueZ requirements apply to **local** adapters in Container installs. [HA Bluetooth docs](https://www.home-assistant.io/integrations/bluetooth/)
  - A Synology-Docker user's log shows HA receiving `BluetoothLERawAdvertisementsResponse` from a proxy, with no local adapter. [Community thread](https://community.home-assistant.io/t/bluetooth-poxy-esp32-synology-docker-no-devices-discovered/781122). Whether the full Bermuda + Private BLE Device path works with proxies only on this NAS is **UNVERIFIED**, so test with one proxy first.
  - HA Container on Synology should run with Network = host. [HA alternative install docs](https://www.home-assistant.io/installation/alternative/)

### 1.6 mmWave (Aqara FP2, Everything Presence) can't tell who

- The FP2 supports zone positioning and multi-person detection. [Aqara FP2 manual](https://www.aqara.com/wp-content/uploads/2023/06/Presence-Sensor-FP2_User-Manual.pdf). It "can tell you someone is in a zone, but not who". One user's briefing "fired for the wrong person" until it was paired with a BLE tag. [Aqara forum, 2026](https://forum.aqara.com/t/two-fp2s-one-lesson-presence-tells-you-where-not-who/341009)
- Everything Presence uses the same radar-presence principle. A source for its specific lack of identity was not fetched: **UNVERIFIED**, but expected.
- Use: an office mmWave sensor AND `person.<owner> == home` AND (his Mac is active, or `ap_mac` is the office AP) is a reasonable "he is in the office" proxy without BLE. (Inference.)

---

## 2. Room-level from AP association (cheapest)

**Two sources of "which AP":**

| Source | How it updates | Reliability |
|---|---|---|
| iOS app `sensor.bssid` | Only when iOS lets the app run; Local Push helps, "best effort" ([iOS #4024](https://github.com/home-assistant/iOS/issues/4024), [Sensors docs](https://companion.home-assistant.io/docs/core/sensors)) | Often stale for minutes or more in the background |
| **UniFi device_tracker attribute `ap_mac`** | Router-side. The integration's `iot_class` is `local_push` ([manifest.json](https://github.com/home-assistant/core/blob/dev/homeassistant/components/unifi/manifest.json)). `ap_mac`, `essid`, `radio`, `is_11r` and more are exposed while the client is connected ([device_tracker.py `CLIENT_CONNECTED_ATTRIBUTES`](https://github.com/home-assistant/core/blob/dev/homeassistant/components/unifi/device_tracker.py)) | Independent of iOS background limits. Limited by Wi-Fi roaming behavior |

Caveats:
- Phones don't always associate with the nearest AP. One user's phone stayed on the entrance-hall AP all night. [Community thread](https://community.home-assistant.io/t/unifi-detected-presence-stuck-at-away-when-meshed-ap-briefly-lost-connection/384705/4). With one AP per room and open doorways, expect wrong-room readings near room boundaries. The hallway sign sits between rooms.
- `ap_mac` disappears while the client is disconnected (the attributes are only returned when `is_connected`). [device_tracker.py](https://github.com/home-assistant/core/blob/dev/homeassistant/components/unifi/device_tracker.py). Hold the last value in the template, or use a trigger-based template sensor.
- If you map iOS `sensor.bssid` instead, each AP likely has several BSSIDs (per band and per SSID), so the map needs all of them. **UNVERIFIED** for these specific UniFi APs. Check UniFi's client view.

Sketch (entity IDs are placeholders):

```yaml
template:
  - trigger:
      - trigger: state
        entity_id: device_tracker.owner_iphone_unifi
        attribute: ap_mac
      - trigger: state
        entity_id: person.owner
    sensor:
      - name: "Owner room"
        state: >
          {% set rooms = {
               'aa:aa:aa:aa:aa:01': 'office',
               'aa:aa:aa:aa:aa:02': 'living_room',
               'aa:aa:aa:aa:aa:03': 'dining_room',
               'aa:aa:aa:aa:aa:04': 'bedroom' } %}
          {% set ap = state_attr('device_tracker.owner_iphone_unifi', 'ap_mac') %}
          {% if not is_state('person.owner', 'home') %} away
          {% elif ap in rooms %} {{ rooms[ap] }}
          {% else %} {{ this.state if this.state not in ['unknown','unavailable','away'] else 'home_unknown' }}
          {% endif %}
```

Better office signal: file B's Mac sensors. The HA macOS app updates "immediately when some sensors change", unlike iOS. [Companion docs: Sensors](https://companion.home-assistant.io/docs/core/sensors)

---

## 3. Announcements

### 3.1 Sonos in HA

- `media_player.play_media` with `announce: true` plays the media as an overlay. It "gently" lowers current music and restores it afterward. An optional `extra: volume:` sets the alert volume. Older S1 hardware/firmware "may not fully support these features". [HA Sonos docs](https://www.home-assistant.io/integrations/sonos/)
- **TTS at a set volume:** `tts.<x>_say` doesn't accept volume. Use `media_content_id: media-source://tts/cloud?message="..."` with `announce: true` and `extra: volume: 80`. [HA Sonos docs](https://www.home-assistant.io/integrations/sonos/)
- **`tts.speak` already announces:** core's `TextToSpeechEntity.async_speak` calls `media_player.play_media` with `ANNOUNCE: True` and `MEDIA_CONTENT_TYPE: music`. [core tts/entity.py](https://github.com/home-assistant/core/blob/dev/homeassistant/components/tts/entity.py). So `tts.speak` ducks and resumes Sonos, but with no volume control.
- **Network:** announce/TTS needs TCP **1443** on each Sonos reachable from HA. Push updates need Sonos to reach HA on TCP **1400**, otherwise it falls back to polling. [HA Sonos docs](https://www.home-assistant.io/integrations/sonos/). The Sonos websocket on 1443 is S2-only. [Community, 2026](https://community.home-assistant.io/t/why-tts-no-longer-works-on-sonos/989580?page=2) (community claim). Check the Synology firewall for inbound 1400: **UNVERIFIED** for this NAS.
- **State quirk:** during an announce, the player may not report `playing`, so "wait until finished" logic based on state is unreliable. [Community thread](https://community.home-assistant.io/t/hoping-for-help-with-announcement-notification-using-multiple-sonos-speakers-announcement-cuts-off-mid-sentence-1-3-seconds-in/590690/14)
- Ready-made blueprint with an independent announcement volume (2026). [Community blueprint](https://community.home-assistant.io/t/a-blueprint-to-play-chimes-or-make-announcements-on-sonos/1017244)

### 3.2 TTS engine: Nabu Casa vs local Piper

- **Nabu Casa:** already available. The Sonos docs example uses `media-source://tts/cloud?...`. [HA Sonos docs](https://www.home-assistant.io/integrations/sonos/). Needs internet. The cloud TTS entity ID for `tts.speak` (probably `tts.home_assistant_cloud`) is **UNVERIFIED**. Check Developer Tools > States.
- **Piper (local) without add-ons:**
  - Run the Wyoming Piper server as its own container. Docker Hub `rhasspy/wyoming-piper`, tags `latest`/`2.5.4` for **amd64 and arm64**, updated 2026-11-17. [Docker Hub API](https://hub.docker.com/v2/repositories/rhasspy/wyoming-piper/tags?page_size=5); [GitHub releases](https://github.com/rhasspy/wyoming-piper/releases)
  - The README's server args are `--voice en_US-lessac-medium --uri 'tcp://0.0.0.0:10200' --data-dir /data --download-dir /data`. [wyoming-piper README](https://github.com/rhasspy/wyoming-piper/blob/master/README.md). That the Docker image takes the same args is **UNVERIFIED**.
  - Add it to HA with the **Wyoming Protocol** integration by entering host and port. [HA Wyoming docs](https://www.home-assistant.io/integrations/wyoming/)
  - Piper synthesis speed on the Synology CPU is **UNVERIFIED**. Measure the first-word latency.
- **Caching:** TTS output is cached by default (`cache: true`). [HA TTS docs](https://www.home-assistant.io/integrations/tts/). Because the message includes the meeting name, each message is new, so the cache won't help much.

### 3.3 Echo (not in HA today)

**Option A: HA core "Alexa Devices" (dynamic text, unofficial API)**
- Introduced in HA 2025.6. Cloud polling. Requires Amazon 2-step verification set to an **authenticator app** as the preferred method. [HA Alexa Devices docs](https://www.home-assistant.io/integrations/alexa_devices/)
- Creates **Speak** and **Announce** notify entities. Use `notify.send_message` with any message text. Announce plays a chime first. SSML is supported. Rate limiting applies when you target many devices, so use Alexa speaker groups. [HA Alexa Devices docs](https://www.home-assistant.io/integrations/alexa_devices/)
- **2026 stability record:**
  - Periodic unavailability, [core #174990](https://github.com/home-assistant/core/issues/174990), closed 2026-06-28.
  - Setup blocked by a retry loop, [core #177891](https://github.com/home-assistant/core/issues/177891), closed 2026-08-05.
  - Devices toggling unavailable every 5 min, [core #190478](https://github.com/home-assistant/core/issues/190478), closed 2026-11-05. Users say the fix shipped in 2026.11.1. [Community thread](https://community.home-assistant.io/t/integration-amazon-alexa-devices/1032577)
  - Alarm/timer sensors broke in 2026.11.0, [core #191981](https://github.com/home-assistant/core/issues/191981), closed 2026-11-13.
  - If you upgrade from 2026.10.4, go straight to **2026.11.1 or later**.

**Option B: Alexa Media Player (HACS)**
- Very active: v5.22.1 on 2026-11-23, weekly releases (`gh release list -R alandtse/alexa_media_player`). Open issues as of 2026-11-25 include HA memory growth with 5.18.0 ([#3697](https://github.com/alandtse/alexa_media_player/issues/3697)) and data-fetch timeouts ([#3705](https://github.com/alandtse/alexa_media_player/issues/3705)).
- Auth/login failures recur: [#3098 (Nov 2025)](https://github.com/alandtse/alexa_media_player/issues/3098), [#3536 (HA 2026.7.4)](https://github.com/alandtse/alexa_media_player/issues/3536). After 2026.7.4, a forum user advised switching to the core integration for notifications. [Community thread](https://community.home-assistant.io/t/alexa-announcements-broken-after-2026-7-4/1019791)
- **Alexa+:** in [discussion #3264](https://github.com/alandtse/alexa_media_player/discussions/3264), the "answer" saying AMP is "increasingly unstable" on Alexa+ reads like unsourced generated text, so treat it as weak. A participant's reply that they had to refactor the notifications endpoint after "unauthorized" responses is the more concrete signal. **UNVERIFIED:** how well either integration works with Alexa+ accounts specifically.

**Option C: official route, Nabu Casa Alexa Smart Home + Alexa Routine (fixed text)**
- With Proactive Events enabled, Alexa Routines can be triggered by HA **binary_sensors exposed as contact or motion sensors**, and by **button/input_button** entities, which appear with a "presence detection"/"Person" capability. [HA Alexa Smart Home docs](https://www.home-assistant.io/integrations/alexa.smart_home/)
- **Doorbell variant:** an HA `event` entity with `device_class: doorbell` makes Alexa announce "Someone is at the [entity name]" on all Echos. Each Echo needs communications/announcements enabled and Do Not Disturb off. [HA Alexa Smart Home docs](https://www.home-assistant.io/integrations/alexa.smart_home/)
- **Dynamic text? No.** A routine's announcement is typed into the routine, so you can't include the meeting name. A community write-up of this exact pattern says "you cannot use dynamic text, it has to be a fixed message". [Community guide](https://community.home-assistant.io/t/how-to-do-amazon-alexa-tts-announcements-without-using-alexa-media-player-no-reauthentication-needed/294655/3). Not confirmed on an Amazon help page: **UNVERIFIED (official)**. Workaround: one input_button per fixed phrase, such as "Meeting in 3 minutes".
- How Nabu Casa enables Proactive Events / "report state" was **not verified**, because the Nabu Casa support page was behind a Cloudflare challenge. [Nabu Casa article](https://support.nabucasa.com/hc/en-us/articles/25619363899677-Configuring-Amazon-Alexa-to-work-with-Home-Assistant)

**Option D: Voice Monkey (third-party skill)**
- An Alexa skill whose API triggers routines and makes "custom text-to-speech announcements". It has a free plan and supports Home Assistant. [voicemonkey.io](https://voicemonkey.io/). Your meeting titles would pass through a third party, which matters for work-calendar data. Its current reliability is **UNVERIFIED**.

**Recommendation:** use Sonos for spoken warnings, since all three Sonos rooms cover where he'd be. Add Echo only for rooms without Sonos (the dining room). If you do, the core Alexa Devices `notify` route gives dynamic text, and Option C gives a fixed-text fallback that keeps working when the unofficial API breaks.

---

## 4. Automation patterns

- **Calendar trigger with offset:** `trigger: calendar`, `event: start`, `entity_id: calendar.<x>`, `offset: -00:03:00`. Use mode `queued` or `parallel`, not `single`, so simultaneous events all fire. Calendars are read **once every 15 minutes**, so events created shortly before start may be missed. [HA Calendar docs](https://www.home-assistant.io/integrations/calendar/). Trigger data includes `trigger.calendar_event.summary` and `.start`. [HA Calendar docs](https://www.home-assistant.io/integrations/calendar/). (Calendar source choice is in file C.)
- **He is home:** condition `state` on `person.<owner>` = `home`. Person semantics: [HA Person docs](https://www.home-assistant.io/integrations/person/)
- **Quiet hours:** a `time` condition. If Before is earlier than After, the window crosses midnight, for example 22:00 to 06:00. `after` and `before` can come from `input_datetime` helpers, so you can edit them from a dashboard. [HA Time condition docs](https://www.home-assistant.io/conditions/time/). The iPhone's `binary_sensor.focus` is also available, but it "will not work if Home Assistant is in the Allowed Notifications list" of the Focus. [Companion docs: Sensors](https://companion.home-assistant.io/docs/core/sensors)
- **Skip if already in a call:** a condition on file B's call sensor, for example the Mac's `binary_sensor.<mac>_audio_input_in_use` or the webhook-fed template sensor. [call-detection.md](call-detection.md)

Sketch (placeholders; test each piece):

```yaml
automation:
  - alias: "Meeting warning (owner only)"
    mode: queued
    triggers:
      - trigger: calendar
        event: start
        entity_id: calendar.work
        offset: "-00:03:00"
    conditions:
      - condition: state
        entity_id: person.owner
        state: home
      - condition: time
        after: input_datetime.announce_start   # e.g. 08:00
        before: input_datetime.announce_end    # e.g. 19:00
      - condition: state
        entity_id: binary_sensor.owner_in_call  # from file B
        state: "off"
    actions:
      - variables:
          room: "{{ states('sensor.owner_room') }}"
          speaker: >
            {{ {'office':'media_player.office',
                'living_room':'media_player.living_room',
                'bedroom':'media_player.bedroom'}.get(room, 'media_player.office') }}
          msg: "Your {{ trigger.calendar_event.summary }} starts in 3 minutes"
      - action: media_player.play_media
        target:
          entity_id: "{{ speaker }}"
        data:
          announce: true
          media_content_type: music
          media_content_id: "media-source://tts/cloud?message={{ msg | urlencode }}"
          extra:
            volume: 35
```

Untested details: whether the media-source URL needs `urlencode` or quotes (the Sonos docs example uses quotes), and the exact entity IDs.

---

## Sources not reachable or gaps
- The Nabu Casa support article returned a Cloudflare challenge, so the cloud-side Alexa "proactive events" toggle is unverified.
- No Amazon help page fetched for "routine announcement = fixed text". The claim is community-sourced.
- Bermuda + Private BLE Device with proxies only, on Synology Docker, is unverified end to end.
