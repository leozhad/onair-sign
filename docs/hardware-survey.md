# ON AIR hallway sign: hardware comparison

Research date: 2026-11-25 (all pages read 2026-11-25 unless a different date is shown). Prices are USD, US storefronts, as read today. Anything I could not confirm from a live page is marked **UNVERIFIED**.

Context assumed: Home Assistant 2026.10.4 in Docker on a Synology (no add-ons), no MQTT broker yet, Sonos in HA, Echos not in HA. "Fully local" means it keeps working with the internet down once set up.

## Key findings before the table

- **AWTRIX 3 is discontinued.** Its GitHub repo is now described as "Discontinued — superseded by AWTRIX NG"; last AWTRIX 3 release is 0.98 (2025-01-05). AWTRIX NG v1.2.3 shipped 2026-11-03 and runs on the TC001, the new **TC002**, and DIY ESP32 clocks. AWTRIX NG has its own API, so AWTRIX 3 HA blueprints need updating. [S1, S2]
- **The Ulanzi TC002 (released 2026) changes the picture.** 52×16 LEDs, a real speaker, a mic, a knob, and under AWTRIX NG an **on-device offline English voice** that reads notification text aloud via a local HTTP call. It costs $99.99 on Amazon, in stock. [S2, S3, S4, S5]
- **No MQTT broker needed for the top picks.** AWTRIX NG has a local HTTP API (`POST /api/v1/notifications`), so HA can drive it with `rest_command`. You only need a Mosquitto container if you want AWTRIX NG's MQTT auto-discovery entities. Busy Bar's HACS integration and LaMetric's core integration also use local HTTP. [S2, S8, S11]
- **Tidbyt is effectively dead.** Modal's acquisition post says no new devices will ship. Both models show unavailable on tidbyt.com today, and TRMNL's help center says Tidbyt devices are "slowly going offline". The community Tronbyt firmware and server exist. [S20, S21, S22, S23]
- E-paper (TRMNL, reTerminal) can't glow, and the TRMNL refresh interval is 5 min or more. Both are poor at signalling ON AIR at a glance from a hallway.

## Comparison table

Readability column: my estimate from pixel pitch and character height (rule of thumb: ~25–30 mm letters read comfortably at ~6 m). Treat as estimate, not measured.

| Device | Display | 20+ char scrolling text / 3–6 m readable | Sound | HA integration | Fully local? | Power / mounting | Price, where, stock (2026-11-25) | Status | Caveats |
|---|---|---|---|---|---|---|---|---|---|
| **Ulanzi TC002 + AWTRIX NG** | RGB LED matrix 52×16 (832 LEDs) [S3] | Yes, scrolling text. 16 rows allows one big line or two small lines. Likely readable at 6 m for big text (physical size **UNVERIFIED**) | **Speaker + on-device offline English TTS** (`/api/v1/audio/play {"speech":…}`, or `sound.speech` on a notification), MP3s, melodies [S2, S5] | AWTRIX NG: MQTT discovery (needs broker) **or** local HTTP API via `rest_command`. Can also be an HA Voice satellite [S2, S4] | Yes. "No cloud and no account" [S2] | USB-C. Desk or shelf clock; needs a shelf or bracket in the hallway (mount **UNVERIFIED**) | **$99.99 Amazon, In Stock** [S6]; $109.95 ulanzi.com, available (compare-at $139.99) [S7] | Current product; AWTRIX NG actively released (v1.2.3, 2026-11-03) [S1] | AWTRIX NG license is PolyForm Noncommercial (fine for home use). Flash via USB installer. Speech is English unless you buy a voice pack. Speech pauses while HA Voice uses the speaker [S2, S5] |
| **Ulanzi TC001 + AWTRIX NG** (AWTRIX 3 is discontinued) | RGB LED matrix 32×8 (256 LEDs), ~200 mm wide [S1, S9] | Yes, scrolling. About 5–6 chars visible at once, so 20+ chars must scroll. Big chars, ~6 mm pitch, readable at 6 m (estimate) | **Buzzer melodies** (RTTTL-style), DFPlayer tracks with add-on hardware [S2] | Same as TC002: MQTT discovery or HTTP API [S2] | Yes [S2] | USB-C; 4400 mAh battery lasts about 5 h only, so keep it plugged in [S9] | **$41.99 Amazon, In Stock** (list $49.25) [S10]; $45.99 ulanzi.com [S7] | Current product | Buzzer only; speech must come from Sonos. Text must scroll |
| **BUSY Bar** (Flipper) | Front: 6.35" RGB LED 72×16, 800 nits, auto-brightness. Rear: 160×80 OLED [S12] | Yes. `busybar.draw_text` has a scroll option. Physically smaller pixels (~2.2 mm pitch, estimate), so 2-line text is marginal at 6 m; one line of large text is fine | **0.8 W speaker**; plays stock or uploaded sounds (`busybar.play_audio`). No on-device TTS found [S11, S12] | HACS: `pickerin/hass-busybar` (local HTTP + WebSocket, mDNS discovery) [S11]; vendor repo `busy-app/busy-hacs` also exists [S13]. Vendor also lists MQTT and Matter [S14] | Yes via HACS integration: "no cloud, no account" [S11] | USB-C; 3,250 mAh battery (~8 h active); built-in monitor mount [S12] | **$159.00 busy.app, available** (compare-at $199; launch MSRP $249) [S14, S15] | Shipping since 14 Jul 2026 [S16] | You must enable the HTTP API once over USB. Vendor apps auto-switch to ON CALL from mic or camera use, which could replace HA-side call detection [S11, S14] |
| **LaMetric TIME** | LED 37×8: white text plus 8×8 color icon; screen area 19.5×4.2 cm [S17] | Yes, marquee scrolling [S17]. ~5 mm pitch, readable at 6 m (estimate) | **2×2 W stereo speakers**; built-in sounds; `sound_url` plays any MP3 (e.g. an HA TTS file) [S8, S17] | **Official core integration** (`lametric`): notify, message, chart [S8] | Yes. Local polling; setup by button press needs no account (2022+ devices) [S8] | Mains USB adapter, no battery [S18] | **$199.99 store.lametric.com, available** [S19]; $199.99 Amazon, In Stock [S10b] | Current product | Pricey; text is white only. Notify entity is limited to plain text; use legacy notify or `lametric.message` for sound and priority [S8] |
| **LaMetric SKY** | Modular light panels [S19] | 20+ char text **UNVERIFIED** (marketed as mood light plus counters) | **None** on recent firmware (HA docs) [S8] | Official core integration [S8] | Yes (local) [S8] | Wall-mounted panels | $199.99 (wall clock) to $1,109.92 (big infoscreen), available [S19] | Current | Wrong tool for readable text; no audio |
| **Divoom Pixoo-64 II** | RGB LED 64×64 [S24] | Scrolling text supported by HACS integrations [S25]. Small pixels; 6 m readability marginal (estimate) | Original Pixoo-64 has **no speaker** [S26]; Pixoo-64 II **UNVERIFIED** | HACS (`gickowtf/pixoo-homeassistant`, `kmplngj/pixoo-ha`) over local HTTP API [S25, S27] | Yes (local HTTP API) [S27] | USB power (**UNVERIFIED**); desk or wall | **$149.99 divoom.com, available** [S24] | Current | Square format wastes space for a text sign. Community notes a broken device endpoint fixed by a fork [S28] |
| **Divoom Times Frame** | 10.1" 1280×800 semi-transparent LCD [S29] | Likely yes, it's an LCD (text API **UNVERIFIED**) | **UNVERIFIED** | HACS `codezninja/ha-divoom-local` (local, port 9000); `vsimanin/ha-divoom-timesframe` is pre-release [S30, S31] | Local API claimed by HACS projects [S30] | Desk stand | **$199.99 divoom.com, available**; Times Frame Pure $159.99 [S24b] | Current | Photo frame first; HA integrations are young |
| **Tidbyt** (Gen 2 / Gen 1) | RGB LED 64×32 [S22] | Yes (pixlet apps) | None | Community only; stock firmware routes through Tidbyt servers [S22] | Only with community Tronbyt firmware and server [S22] | USB | **Unavailable**: Gen 2 $189 and Gen 1 $199 both show sold out on tidbyt.com [S23] | **No new devices shipping** (Modal) [S20]; devices "slowly going offline" [S21] | Avoid |
| **TRMNL OG** | 7.5" e-paper 800×480, 4 grays [S32] | Yes, large text on an 800×480 panel, readable if the hallway is lit (no backlight) | None | Core `trmnl` integration is monitoring only [S33]. Content via screenshot or webhook plugin, or self-hosted Terminus (Docker, beta) [S32, S34] | Only with Terminus BYOS [S32] | Battery (1800 mAh, months); wall or stand | **$139 shop.trmnl.com**: White/Sage/Gray/Wood in stock, Black/Clear sold out [S35] | Current | Refresh interval 5 min to 24 h, so it can't show ON AIR promptly. Doesn't glow [S32] |
| **Seeed reTerminal E1001** | 7.5" e-paper 800×480 mono, ESP32-S3, 8 MB PSRAM [S32] | Yes. ESPHome redraws on state change (1–5 s full refresh) [S32] | **Buzzer** [S32] | **ESPHome** (native API, local), also TRMNL or SenseCraft firmware [S32] | Yes under ESPHome [S32] | 2000 mAh battery or USB; desk or wall | ~$69 at Seeed (2026-10-31 price band) [S32]; **live price and stock UNVERIFIED** (JS-rendered page) | Current | No backlight; ON AIR doesn't glow. Stock "flipped between in stock and backorder" on 2026-10-31 [S32] |
| **Seeed reTerminal E1002** | 7.3" Spectra 6 color e-paper 800×480 [S32, S36] | Yes, but 15–20 s per refresh [S32] | Buzzer (**UNVERIFIED**, likely same family) | ESPHome [S32] | Yes under ESPHome | Battery or USB | $109.00 (Seeed datasheet PDF) [S36]; ~$99 (2026-10-31) [S32]; **live UNVERIFIED** | Current | Slow, flashing color refresh |
| **M5Stack Tab5** (ESPHome) | 5" touch LCD, ESP32-P4 (resolution **UNVERIFIED**) [S37] | Yes (LVGL text) | Speaker: a community project speaks reminders [S38] (spec **UNVERIFIED**) | **ESPHome** device page exists [S37] | Yes (ESPHome) | Optional NP-F550 battery or USB | **$60 with battery, available; $55 without, sold out** (shop.m5stack.com) [S39] | Current | 5" is small for 6 m. Display IC changed after 2025-10-14, so configs differ [S40] |
| **Fire HD 10 + Fully Kiosk** | 10.1" 1080p LCD [S41] | Yes, any HA dashboard, big fonts, easily readable | **TTS on the tablet**: integration exposes a Text-to-speech notify entity, plus overlay message and media playback [S42] | **Official core** `fully_kiosk` (needs Fully Plus license) [S42] | Yes (Local Polling) [S42] | Needs constant USB power and a wall mount | Tablet: Amazon listing B0BHZT5S12 shows "Currently unavailable" today [S41]. Deal sites report $69.99 Black Friday 2026 (**UNVERIFIED live**) [S43]. Fully Plus ≈ $10.99 per device [S44] | Tablet line in flux on Amazon today | Screen glow, Fire OS quirks, 24/7 charging wears the battery (**UNVERIFIED**), polling every 30 s [S42] |
| **Echo Show 5** as display | 5.5" LCD (**UNVERIFIED**) | **No persistent arbitrary text.** Core `alexa_devices` offers Speak and Announce only [S45]. HACS Alexa Media Player announcements briefly show text on screen [S46] | Yes, Alexa voice | Core `alexa_devices` (cloud; Amazon account plus authenticator-app MFA) [S45] | **No**, Amazon cloud | Mains | $54.99 Amazon, In Stock [S10b] | Current | Useful for speaking reminders on Echos you already own, but not as a sign |
| **HA Voice Preview Edition** | LED ring only | No | Speaker (spec **UNVERIFIED**); announcements via HA | ESPHome / Assist (local with a Piper TTS container) [S4] | Yes with local TTS | USB-C | $58.99 Apollo Automation, **sold out** [S47]; Seeed lists $59 (stock **UNVERIFIED**) [S48] | Still "Preview" in late 2026 [S49] | Only a speaker; Sonos already covers speech |
| **Luxafor Flag 2 / Bluetooth Pro** | RGB LED, no text | No | None | Desktop app local webhook [S50]; no core HA integration found | Partly (needs the Luxafor app on a PC) | USB to PC (Flag); Bluetooth Pro is wireless | Flag 2 ≈ $37–41 (page shows both; **UNVERIFIED exact**); Bluetooth Pro $109 (luxafor.com) [S51] | Current | Tethered to the computer. No text |
| **Embrava Blynclight Plus / kuando Busylight UC Omega** | RGB LED, no text | No | Kuando Omega has a ringer [S10c] | No core integration; Kuando HA support is only a community request [S52] | n/a (USB to PC) | USB to PC | Blynclight Plus $44.95; kuando UC Omega $44.49; Omega Plus $49.95 (Amazon search results) [S10c] | Current | Desk lights for the person at the PC, not hallway signs |
| **Busy Tag 2** | 240×280 color LCD (tiny) [S53] | Too small to read at 3–6 m | None found | Developer API and Wi-Fi setup [S54]; HA integration **UNVERIFIED** | **UNVERIFIED** | USB-C power, magnetic mount [S54] | €79–€134 busytag.com (EUR only, Black Friday sale) [S54] | Current | Wrong size for a hallway |
| **USB "ON AIR" sign + smart plug** | Fixed illuminated text | No (fixed "ON AIR" only) | None | Plug: Shelly Plug US Gen4 (Wi-Fi/Zigbee/Matter) [S55]; HA Shelly integration **not re-verified today** | Shelly is local (**UNVERIFIED** today) | Plug in hallway outlet; wall hooks on most signs | Signs ~$38–$72 Amazon (listing snippets) [S56]; Shelly Plug US Gen4 $24.99 Amazon, In Stock [S10b] | Current | Fails requirement 2 (no meeting text). Signs with remotes may not turn on after power returns (**UNVERIFIED** per model) |

## Recommendations

### 1. Best overall: Ulanzi TC002 + AWTRIX NG + Sonos backup voice, about $100

- **Buy:** Ulanzi TC002 Pixbar, $99.99 on Amazon (in stock today). Add a USB-C wall charger if you don't have a spare, and a small shelf or bracket by the door.
- **Why:**
  - 52×16 pixels is enough for "ON AIR" in big red letters, then a scrolling "10:30 Budget sync · Zoom".
  - It is the only candidate that speaks on its own, locally and offline. One HTTP call puts "Meeting in 5" on screen and says "Budget sync on Zoom starts in five minutes" through the clock.
  - Everything stays on the LAN: HA `rest_command` to `/api/v1/notifications`, with no broker and no add-on.
- **Optional:** add a Mosquitto container later for AWTRIX NG MQTT discovery, which gives HA entities for buttons, brightness and volume.
- **Risks:** the firmware is a community project under a noncommercial license, and its API differs from AWTRIX 3, so older blueprints need porting. The physical size of the TC002 is unverified, so check the listing photos for your hallway.

### 2. Most polished "busy sign": BUSY Bar + Sonos voice, $159

- **Buy:** BUSY Bar, $159 at busy.app (available; compare-at $199).
- **Why:**
  - It's purpose-built for this job, with stock "On Air", "Meeting" and "On Call" screens plus a rear OLED.
  - The battery and built-in mount make placement easy.
  - The HACS integration is local, with `draw_text` (with scroll), `play_audio`, and live button events.
  - Its own desktop app can auto-flip to ON CALL from mic or camera use. That may save you building call detection in HA.
- **Sound:** a 0.8 W speaker plays chimes. Use Sonos (office) through HA TTS for the spoken reminder.
- **Risks:** pixels are smaller than the Ulanzi or LaMetric, so keep meeting text to one large line for 6 m reading. You must enable the HTTP API once over USB.
- **Alternative if you want an official core integration:** LaMetric TIME, $199.99. It's local, has stereo speakers, and `sound_url` can play an HA-generated TTS MP3 on the device. It costs twice the TC002 and shows white text only.

### Cheapest viable: Ulanzi TC001 + AWTRIX NG + Sonos voice, about $42

- **Buy:** Ulanzi TC001, $41.99 on Amazon (in stock).
- **What you get:** ON AIR plus scrolling next-meeting text, readable at 6 m because the pixels are large. Buzzer melodies give the pre-meeting beep. Sonos in the office does the speech.
- **Trade-off:** only about 5–6 characters show at once, so titles must scroll. There's no on-device voice.
- The classic ON AIR sign on a $24.99 Shelly plug (~$63–97 total) is cheaper only if you drop the meeting-text requirement.

### Not recommended

- **Tidbyt:** discontinued and losing its servers.
- **TRMNL and reTerminal e-paper:** no glow, and TRMNL refreshes every 5 min or more.
- **Echo Show:** no persistent text, and it depends on the Amazon cloud.
- **USB busylights (Luxafor, Embrava, kuando) and Busy Tag:** tethered to a PC or too small, and no readable text.
- **Fire HD 10 + Fully Kiosk** is the right pick only if you want a full dashboard (agenda, colors) rather than a sign. The current Amazon listing is unavailable today.

## Sources (all read 2026-11-25)

- S1. AWTRIX 3 repo status and AWTRIX NG latest release (GitHub API): https://github.com/Blueforcer/awtrix3 ; https://github.com/Blueforcer/awtrix-ng/releases
- S2. AWTRIX NG README (devices, sound, HA, license): https://github.com/Blueforcer/awtrix-ng/blob/main/README.md
- S3. Ulanzi TC002 product page (EU): https://www.ulanzi.com/en-eu/products/tc002-pixbar-smart-pixel-clock-ii
- S4. Ulanzi blog, TC002 HA setup with AWTRIX NG (MQTT broker, Piper/Whisper): https://www.ulanzi.com/blogs/news/ulanzi-tc002-home-assistant-awtrix-setup
- S5. AWTRIX NG TC002 speech guide: https://blueforcer.github.io/awtrix-ng/tc002/guides/speech/
- S6. Amazon TC002 listing ($99.99, In Stock): https://www.amazon.com/dp/B0H9S1R315
- S7. Ulanzi US store product JSON (TC001 $45.99; TC002 $109.95): https://www.ulanzi.com/products/ulanzi-pixel-smart-clock-2882 ; https://www.ulanzi.com/products/tc002-pixbar-smart-pixel-clock-ii
- S8. HA LaMetric integration docs: https://www.home-assistant.io/integrations/lametric/
- S9. Ulanzi TC001 product description (256 LEDs, 4400 mAh, ~5 h, 283 g): https://www.ulanzi.com/products/ulanzi-pixel-smart-clock-2882
- S10. Amazon TC001 listing ($41.99, In Stock, list $49.25): https://www.amazon.com/dp/B0CXX91TY5
- S10b. Amazon listings read today: LaMetric TIME https://www.amazon.com/dp/B01IVTVK3W ; Echo Show 5 https://www.amazon.com/dp/B09B2SBHQK ; Shelly Plug US Gen4 https://www.amazon.com/dp/B0G2YY8TCJ
- S10c. Amazon search results (Blynclight, kuando): https://www.amazon.com/s?k=embrava+blynclight ; https://www.amazon.com/s?k=kuando+busylight+omega
- S11. HACS BUSY Bar integration: https://github.com/pickerin/hass-busybar
- S12. CNX Software BUSY Bar specs: https://www.cnx-software.com/2026/07/01/flipper-busy-bar-open-source-productivity-multitool-features-led-pixel-display-supports-matter-connectivity/
- S13. Vendor HACS repo: https://github.com/busy-app/busy-hacs/releases
- S14. BUSY Bar site and product JSON ($159, compare-at $199, available, USD): https://busy.app/ ; https://busy.app/products/busy-bar
- S15. XDA (launch price $249): https://www.xda-developers.com/the-busy-bar-is-an-open-source-productivity-tool-that-comes-from-the-flipper-zero-team/
- S16. OpenSourceForU (on sale and shipping 14 Jul 2026): https://www.opensourceforu.com/2026/07/flipper-zero-creators-release-hackable-busy-bar-desk-display/
- S17. LaMetric TIME tech specs: https://lametric.com/en-US/time/tech-specs
- S18. LaMetric store listing (no battery, local API): https://store.lametric.com/products/lametric-time-lametric-sky-8-panels
- S19. LaMetric store products JSON (TIME $199.99; SKY $199.99–$1,109.92, all available): https://store.lametric.com/products.json
- S20. Modal, "Tidbyt is joining Modal": https://modal.com/blog/tidbyt-is-joining-modal
- S21. TRMNL help, Tidbyt: https://help.trmnl.com/en/articles/12430929-tidbyt
- S22. Hackster, Tidbyt future without servers (Tronbyt): https://www.hackster.io/news/tom-macwright-prepares-tidbyt-owners-for-a-future-without-tidbyt-s-servers-6213f09d2610
- S23. Tidbyt store product JSON (Gen 2 and Gen 1 unavailable): https://tidbyt.com/products/tidbyt-gen-2 ; https://tidbyt.com/products/tidbyt
- S24. Divoom Pixoo-64 II product JSON ($149.99, available): https://divoom.com/products/pixoo-64
- S24b. Divoom Times Frame and Times Frame Pure product JSON: https://divoom.com/products/times-frame ; https://divoom.com/products/times-frame-pure
- S25. HACS Pixoo integration (scrolling text): https://github.com/kmplngj/pixoo-ha
- S26. Divoom product selector (Pixoo-64 no speaker): https://divoom.com/blogs/product-compare/pixel-art-product-selector-divoom-display-comparison
- S27. Divoom Pixoo-64 API guide (local HTTP API): https://divoom.com/blogs/app-guide/pixoo-64-api-beginner-guide
- S28. HA community, Pixoo REST fork: https://community.home-assistant.io/t/pixoo-rest-home-assistant-add-on-native-integration-for-divoom-pixoo64-fixes-the-broken-device-endpoint/1023185
- S29. Divoom Times Frame review blog (10.1", 1280×800): https://divoom.com/es/blogs/divoom-reviews/divoom-times-frame-review-scott-pinhorne
- S30. HACS ha-divoom-local: https://github.com/codezninja/ha-divoom-local
- S31. HACS ha-divoom-timesframe: https://github.com/vsimanin/ha-divoom-timesframe
- S32. ComputingForGeeks, e-ink displays for HA (TRMNL, reTerminal specs and 2026-10-31 prices): https://computingforgeeks.com/best-e-ink-display-home-assistant/
- S33. HA TRMNL integration: https://home-assistant.io/integrations/trmnl
- S34. TRMNL BYOS docs: https://docs.trmnl.com/go/diy/byos
- S35. TRMNL store product JSON (OG $139 by color; BYOD $50 available): https://shop.trmnl.com/products/trmnl ; https://shop.trmnl.com/products/byod
- S36. Seeed reTerminal E1002 datasheet PDF ($109.00): https://files.seeedstudio.com/Bazaar/product_pdf/100017057.pdf
- S37. ESPHome devices, M5Stack Tab5: https://devices.esphome.io/devices/m5stack-tab5/
- S38. Axellum M5-Tab5 ESPHome LVGL project: https://github.com/Axellum/M5-Tab5-ESPHome-LVGL/blob/main/Tab5/README.md
- S39. M5Stack store product JSON (Tab5): https://shop.m5stack.com/products/m5stack-tab5-iot-development-kit-esp32-p4
- S40. M5Stack docs (Tab5 ST7123 hardware change): https://docs.m5stack.switch-science.com/en/homeassistant/applications/dashboard/tab5_ha_hmi
- S41. Amazon Fire HD 10 listing (Currently unavailable): https://www.amazon.com/dp/B0BHZT5S12
- S42. HA Fully Kiosk Browser integration: https://www.home-assistant.io/integrations/fully_kiosk/
- S43. Black Friday Fire tablet deals 2026 ($69.99 reported): https://shuttlepresskit.com/best-black-friday-fire-tablet-deals/
- S44. Fully Plus price (third-party, $10.99): https://freekiosk.app/de/vs-fully-kiosk/ ; https://www.thegeeksclub.com/platforms/fully-kiosk-browser/
- S45. HA Alexa Devices integration: https://www.home-assistant.io/integrations/alexa_devices/
- S46. HA community, Alexa Media Player announce shows text on Echo Show: https://community.home-assistant.io/t/notify-alexa-devices-using-alexa-media-player/602716
- S47. Apollo Automation, Voice PE product JSON ($58.99, unavailable): https://apolloautomation.com/products/home-assistant-voice
- S48. Seeed Voice PE page: https://www.seeedstudio.com/Home-Assistant-Voice-p-6998.html
- S49. HA community, "WTH is up with Voice Preview" (2026): https://community.home-assistant.io/t/wth-is-up-with-voice-preview/1030929
- S50. Luxafor local webhook API: https://luxafor.com/help/developers/incoming-local-webhook-developer-guide/
- S51. Luxafor product pages: https://luxafor.com/product/flag2/ ; https://luxafor.com/product/bluetooth-pro/
- S52. HA community, kuando Busylight support request: https://community.home-assistant.io/t/kuando-busylight-support/659196
- S53. Busy Tag manual (240×280): https://www.scribd.com/document/934697591/Busy-Tag-Manual
- S54. Busy Tag 2 product page (€79–€134, Wi-Fi setup, developer API): https://busytag.com/product/busy-tag-2/
- S55. PCMag, Shelly Plug US Gen4 review (Wi-Fi/Zigbee/Matter): https://www.pcmag.com/reviews/shelly-plug-us-gen4
- S56. Amazon ON AIR sign listings (snippets, $38–$72): https://www.amazon.com/dp/B0G37YWRLT ; https://www.amazon.com/dp/B0F12DCGV8 ; https://www.amazon.com/dp/B0CMGXDSBD

Content from third-party sources was rephrased for compliance with licensing restrictions.
