# Changelog

What changed in each release of On Air, newest first. Each release's notes on GitHub come from its
section here (see Releases in the README).

## [Unreleased]

## [1.8.4] - 2026-12-30

- **Less load on the Mac's window server**: to spot a Google Meet call, On Air started a new `osascript` every 5 seconds to read Chrome's tabs, all day, while Chrome was open. Each one connects to WindowServer, and with other apps' AppleScript polling this helped fill WindowServer's Mach port table until macOS killed it and went back to the login screen. Now one `osascript` stays open and reads the tabs every 30 seconds, and only while Chrome is using the mic or speakers or a camera is on. It stops when Chrome goes quiet, and quits by itself if On Air quits or crashes. A Meet call still shows about 2 seconds after Chrome takes the mic.
- Tab titles now reach the Meet check: the scan's separator was the word "tab", not a tab character, so only the tab's address was matched.
- **See the bar from anywhere**: a Home Assistant camera, `camera.busy_bar_screen`, shows the bar's real front screen, read only while you look at it, through Home Assistant's sign-in. It's a small custom integration in `OnAirApp/BarApp/home-assistant/`, installed on the Home Assistant side; the app doesn't change. The sample On Air dashboard has a Bar screen card for it.

## [1.8.3] - 2026-12-16

- **Meeting titles with a slash show up**: On Air sent a `/` in bar text as `\/`, an escape the bar's JSON reader doesn't know. The bar answered HTTP 400 ".text is required", so a meeting titled like "Q1/Q2 review" never drew, not even the call screen, and On Air reconnected every 30 seconds. Draws and sounds now send the slash as is.

## [1.8.2] - 2026-12-16

- **A held screen isn't a lost bar**: since firmware 1.6.2, the bar refuses On Air's draw while another app with a higher priority has the screen (HTTP 409 "Not drawn due to low priority"), for example a status set with the bar's Draw tool. On Air used to call that a failure and reconnect every 30 seconds. Now Settings > BUSY Bar says "Connected, screen held", the menu shows a pause sign, and On Air keeps what it knows about the bar and draws its screen in full as soon as the bar takes it again. A clear the bar refuses during a BUSY or CUSTOM session counts the same way.
- **Calls beat a Draw tool status**: a call, the 3-minute warning and a page alert now draw at priority 60, above the Draw tool's 55, so they show over a status you set by hand. The idle, next-meeting, Focus and guest screens stay at 50, so your status still wins when you're not on a call. The bar refuses a lower-priority draw from the same app, so when a call ends On Air clears its screen first, then draws the idle screen: one short blink.
- **Access key prompt**: Settings > BUSY Bar asks for "4 to 32 letters or digits", the key firmware 1.6.2 accepts.
- **Uber tracking stays off once you're home**: the Home Assistant Uber package started the ride poller again whenever you left home while the flight sensor still showed the last LAX landing: a brief away reading at home, an errand, or leaving for the next trip. Getting home now marks that flight done in a new `input_text.onair_uber_done_key`, and only a new LAX landing starts tracking. Turning `input_boolean.onair_uber_track` on by hand still works. Home Assistant only; the app and the bar are unchanged.

## [1.8.1] - 2026-12-16

- **BUSY Bar firmware 1.6.2**: when a new screen drops a picture, On Air now names the file it was drawn with. The new firmware rejected the whole draw for the old placeholder file, so the last screen stayed up for about 30 seconds and the bar flashed before On Air cleared it and drew again.
- **On Air Home 0.5.1**: the bar app does the same when its own screen drops a picture (a theme badge or a still idle screen's art), so firmware 1.6.2 no longer refuses its draws. On Air carries 0.5.1 and updates the bar to it.
- **On Air Home after a bar restart**: the Home Assistant presence package can start On Air Home again, once per bar boot, when the bar comes back with no app running, so it doesn't sit on its launcher while you're away. It starts in a dry run that only leaves a notification. It needs four new secrets, named in the package's first lines.

## [1.8.0] - 2026-12-08

- **Guest room mode**: type a guest's name in Settings > BUSY Bar > Guest room, or turn it on from the menu. The bar shows the name with the theme's own room screen instead of meetings, flights and Uber rides; page alerts still come through and meeting warnings stay quiet. The Matrix spoon bends, and the Borg alcove pulses with green-white arcs. Settings > Theme previews the guest screen, and the tour has a Guest room step.
- **Guest room on the bar when the Mac is off**: On Air Home 0.5.0 keeps the guest screen in its own look, so the bar shows it while the Mac sleeps or quits. On Air leaves the guest screen on the bar when Mac-off mode is off, too.

## [1.7.5] - 2026-12-07

- **Clearer words throughout**: Settings and the menu say what they mean. On Air Home now says "Home Assistant sends your home/away state every 10 minutes; updates older than 30 minutes are ignored", and its status reads "Home, updated ..." or "Away, updated ...". The away menu says the sign is idle, not blank.
- **Fixed unclear labels**: "Not driven" is "Not set up", "Not used yet" is "Not tested yet", "No word yet" is "No update yet", and the tour's Halt is Stop. Focus, page alert and sound text now says who does what.

## [1.7.4] - 2026-12-07

- **Preferences follows macOS better**: six panes instead of eight (Home has Home Assistant and Focus; Sound & Alerts has the sound routing and page alerts), so the toolbar stays put and every tab fits. The toolbar's icons no longer animate, Settings reopens the last pane, and the window is wide enough for the controls.
- **Every adjustable number is editable**: warning minutes, quiet hours, last-used time, next-meeting hours, alert clear time and volumes have a text field beside a stepper, with units and range checks. Sliders show the same exact value.
- **Calmer previews**: Settings > Theme stops its animated previews when Reduce Motion is on.

## [1.7.3] - 2026-12-07

- **Quiet time is adjustable**: Settings > Sounds > Stay quiet while I'm using this Mac now has a "Last used within" stepper, 1 to 15 minutes (default 1). The warning stays silent for that long after your last key, mouse or trackpad use at home.
- **Bond's ride is a silver DB5**: the Uber icon is a new 16 x 16 side profile with the fastback roof, chrome waistline, round headlamp, front grille and wire wheels. The art is original pixel art.

## [1.7.2] - 2026-12-07

- **Quiet while you're at the Mac**: at home, a meeting warning isn't spoken while you're using the Mac (a key, the mouse or the trackpad in the last 2 minutes, screen unlocked). The bar and Home Assistant still show it, and `onair_meeting_soon` still fires. Page alerts are always spoken. Settings > Sounds > Stay quiet while I'm using this Mac, on by default.
- **The Uber ride no longer looks like the flight**: each theme's ride has its own art. TNG and Klingon show a transporter beam, Matrix the full-size Nebuchadnezzar, Bond an Aston Martin from the side, and Borg a sphere. The flight keeps the shuttle, payphone, Bird-of-Prey, jet and cube.

## [1.7.1] - 2026-12-07

- **The Uber ride screen is each theme's own**: every built-in theme now has its own ride art and words, not the meeting badge and plain words. TNG shows a shuttlecraft and BEAMING / TRANSPORT / HOME; Matrix a hovercraft and JACKED IN / EXIT / ZION; Klingon a Bird-of-Prey and WARRIOR / RETRIEVE / HOME; Bond a car and ON DUTY / PICKUP / MI6; Borg a cube and IN TRANSIT / RETRIEVE / UNIMATRIX. Line 2 opens with the theme's word before the driver, car, plate, pickup, arrival home, distance, PIN and fare.
- **The ride screen's text now sits and scrolls like the other screens**: its words start beside the theme's ride icon, including narrow art, and use the same text width as the theme's other screens. The tour and Settings > Theme use the same screen. Needs On Air Home 0.4.5.

## [1.7.0] - 2026-12-07

- **Uber ride home**: after a TripIt flight lands at LAX, the bar follows the Uber ride with no Mac: the driver, car, plate, pickup ETA, arrival home, distance from home, PIN and fare, in the theme's colours. A small NAS service runs `@crafter/uber-cli` and writes the ride status; Home Assistant starts it at landing, stops it when you're home, and writes `uber.json` to On Air Home. Set up with `OnAirApp/BarApp/home-assistant-uber.yaml` and the `onair-uber` poller. Needs On Air Home 0.4.4.
- **The tour and Settings > Theme show the ride home**: the tour's made-up flight now lands at LAX, and a new Ride home step follows it with a made-up Uber ride (driver, car and plate, pickup ETA, arrival home and distance) drawn as On Air Home draws it, in each theme's colours. Settings > Theme previews the ride screen beside the live flight. On the bar, the ride screen's words now start clear of the app badge in themes with a narrow flight icon (The Matrix, Borg).
- **Flight changes show within 15 minutes**: Home Assistant's Remote Calendar fetches the TripIt feed only once a day, so a flight booked, moved or rebooked on the road could reach the bar a day late. `home-assistant-flight.yaml` now fetches it every 15 minutes. Copy the new file to `/config/packages/onair_flight.yaml` and reload automations.

## [1.6.4] - 2026-11-29

- **Updates finish again**: Install and Relaunch, and `--update-now`, no longer leave On Air stuck while it quits. The fix takes effect from this version on: if updating to 1.6.4 from an older On Air seems stuck, force quit On Air (Option-Command-Esc) and the update finishes.

## [1.6.3] - 2026-11-29

- **On Air Home updates without taking over the bar**: when On Air updates On Air Home on its own, it no longer starts it, so the bar keeps showing what it was and runs the new version the next time it starts the app. Clicking Install, Update or Reinstall still starts it.
- **Tests for the Mac side of the installer**: when On Air checks the bar, when it updates on its own, what a click does and what Settings says, against a fake bar.

## [1.6.2] - 2026-11-28

- **Install On Air Home from On Air**: Settings > BUSY Bar > On Air Home shows whether the bar has On Air Home and which version, and installs, updates or reinstalls it with one click from the copy On Air now carries (no download). It puts the theme's look back at once and turns on handing over to On Air Home. With **Keep On Air Home up to date** (on by default), On Air updates an older copy on its own; it never installs it unasked. The section also shows what Home Assistant last told the bar.
- **On Air Home 0.4.2**: the same screens as 0.4.1, with a new version number so On Air updates bars that run 0.4.1.

## [1.6.1] - 2026-11-28

- **Installer for first-time installs**: each release now has `On-Air-X.Y.Z.dmg`. Open it and drag On Air onto Applications. The disk image and the app inside are signed and notarized. Updates still install themselves from the zip.

## [1.6.0] - 2026-11-28

- **Live flight status**: while you're away and your Mac is off the home network, the BUSY Bar shows your next flight live, in the theme's style. Before departure it shows the time, any delay and the gate; in the air the craft crosses the route while altitude, speed, the plane, miles to go and the landing time take turns; after landing it shows the time for an hour, and cancellations and diversions in the alert colours. Home Assistant finds the flight in your TripIt calendar and follows it with FlightAware's AeroAPI (the Personal tier covers it). Set up with `OnAirApp/BarApp/home-assistant-flight.yaml`; needs On Air Home 0.4.1.
- **The tour shows flights**: after the call screen, the tour shows a made-up flight's next screen in the theme's style and says that flights are never announced. Then it shows the live flight screen On Air Home draws while you travel: the craft crossing the route, with altitude, speed, plane, miles to go and landing time taking turns, from FlightAware through Home Assistant. Bond's jet flies the route again after Bond's alert. The tour's screens now take both turns of their words, as the sign does (BRIEFING, then NEXT 9:45). The tour runs about three minutes.
- **On Air Home 0.4.1**: runs on the bar's JavaScript engine again (it used a method the engine lacks), with more memory for its larger script.
- **Theme previews show every screen**: Settings > Theme now previews the next meeting, the next flight and the live flight screen too, moving and taking turns as the bar does.
- **On Air Home comes with each release**: download `net.leozh.onair_home.tgz` from the release instead of packing it from a clone.
- **README rewritten**, with new screenshots, BUSY Bar pictures for every theme and an updated architecture diagram. Sound routing and building from source have their own pages in `docs/`.
- **BSD 3-Clause licence**: On Air is now licensed under BSD 3-Clause (`LICENSE`); the vendored BUSY Bar firmware files keep GPL-2.0-or-later.

## [1.5.1] - 2026-11-28

- **Amazon Chime support removed**: the Chime service has ended, so On Air no longer detects Chime calls or shows a Chime badge. A chime.aws link in a meeting counts as an ordinary meeting, and themes that still give Chime a colour load as before.

## [1.5.0] - 2026-11-28

- **Every screen fits its theme**: the next meeting, the warning before it, calls, Do Not Disturb and Focus now have each theme's own words, colours and pixel art (TNG's BRIEFING and SHIELDS UP, Matrix's THE ORACLE, Klingon's BATTLE IN 3, Bond's MISSION, Borg's COLLECTIVE). Call screens take turns between the theme's words and ON AIR, and the app stays recognisable. Custom themes can do the same with new optional fields; old themes look as before.
- **Flights**: a flight in your calendar is recognised (a plane emoji, an airport pair like SFO-JFK, or a flight number) and gets the theme's flight screen with the departure time, route and flight number. Flights are never announced as calls.
- **Sounds tab**: one table sets where each kind of sound plays (meeting warnings, page alerts, the tour) across the house speakers, this Mac and the BUSY Bar, with a volume and a test for each. Your current choices carry over.
- **Page alerts play the theme's alert sound first**, then the spoken line, on every output their row picks. Add your own sound as `Sounds/<theme>/alert.*`. Test it with Test Page Alert or `onair://test-page-alert`.
- **System default output**: "System default" in This Mac's outputs follows whatever output your Mac uses.
- **Settings reorganised**: Page Alerts and Sounds have their own tabs, meeting-title switches sit together in Calendar, and setup steps fold away.
- **On Air Home 0.3.0** for the BUSY Bar shows the themed screens and flights when the Mac is off.

## [1.4.1] - 2026-11-28

- **Titles with symbols show cleanly**: meeting titles with emoji, arrows, bullets or invisible characters (common in flight and travel events) no longer show "?" in the menu or odd marks on the BUSY Bar. The sign gets only characters it can draw ("SFO-JFK Seat 12A"), and the voice reads arrows as "to". Titles already saved are fixed too.

## [1.4.0] - 2026-11-28

- **Mac-off mode shows your theme**: when the Mac is off, the BUSY Bar's On Air Home app now shows the idle screen of the theme you last used, exactly as On Air draws it, with a live clock. On Air keeps the theme's look on the bar and updates it when you change themes. Meeting screens use the theme's colours. Needs On Air Home 0.2.0 on the bar.
- **No more "Loading..." in APPS mode**: while the Mac is on, On Air Home keeps the theme's idle screen under On Air's, so gaps (Pause, moving the switch) show the idle screen instead of the bar's loading text.
- **Smoother redraws**: On Air changes the bar's screen in one draw instead of clearing it first.

## [1.3.1] - 2026-11-28

- **Bond gun barrel, timed like the film's**: a dark beat, a dot crosses the screen and opens into a cream rifled barrel, the barrel follows the walk, he turns and fires, the barrel darkens, red runs down over it with the figure showing through, and it fades to black. The tour's Bond line waits for all of it.
- **Updates without an account, always**: when GitHub's limit for calls without an account is used up, the update check reads the public Releases page instead.
- **On Air Home has an icon** in the BUSY Bar's APPS menu.

## [1.3.0] - 2026-11-28

- **Take the Tour**: a narrated tour of everything the sign does, now built into On Air. Open it from the menu. It plays on the BUSY Bar's speaker with every screen and theme, including each theme's alert, and ends with a transporter beam-out. It narrates for you, or for someone else on your behalf: choose "For someone else" and type their name. The panel has Begin Tour and Halt, a live copy of the bar's screen, the tour and bar volume, and the time left, and it can run full screen.
- **Your own tour sounds**: put sound files in `~/Library/Application Support/On Air/Sounds/<theme>/` (`alert`, `intro`, and `tng/transporter`) and the tour plays them instead of its built-in sounds. Settings > BUSY Bar > Tour explains the names.
- **Page email and tools are settings now**: the page email sender, an optional sender name, and extra tool folders for the AWS CLI and the calendar server are set in Settings instead of being built in. Page email stays off until you enter a sender.
- **Bond theme**: after the shot, the red runs down unevenly, in streams and drips.

## [1.2.0] - 2026-11-28

- **Mac-off mode**: with the new On Air Home app on the BUSY Bar, the bar keeps showing your day when the Mac is asleep or off. On Air sends the bar a heartbeat and your next meetings every minute. When the heartbeat stops and you're home, the bar shows the clock, your next meeting, a countdown before it starts, and "In meeting" during it. When you're away it shows the idle screen. Turn it on in Settings > BUSY Bar.
- **On Air takes the screen back**: when another app held the bar's screen, On Air's redraws failed. On Air now takes it back on its next draw.
- **Screens clear when the Mac goes away**: On Air's screens now expire after 3 minutes unless they're redrawn, so a sleeping Mac doesn't leave a stale screen.

## [1.1.7] - 2026-11-27

- **Updates keep working on a busy network**: when GitHub limits calls without a token, the update check asks again with the GitHub CLI's token.

## [1.1.6] - 2026-11-27

- **Clearer voice preview**: the Home Assistant voice button is now Preview on Mac, since it plays only on this Mac. Play Test Announcement plays on every speaker you chose.

## [1.1.5] - 2026-11-27

- **BUSY Bar speaker**: Settings > Announcements > BUSY Bar plays meeting warnings and page alerts on the bar's own speaker, in Home Assistant's voice or the Mac's, at its own volume. It plays together with any Home Assistant speakers and Mac outputs you chose.

## [1.1.4] - 2026-11-27

- **BUSY Bar over Wi-Fi by name**: enter the bar's Wi-Fi name (or address) in Settings > BUSY Bar. On Air uses the name's address on your own network, since macOS only allows plain http to an address.
- **Recovers after a bar restart**: if the bar can't overwrite the moving screen it is playing, On Air clears its screen and tries again.
- **James Bond theme**: the barrel walks in from the right, and the figure turns to face you and fires a small pistol.
- Tested on a real BUSY Bar with firmware 1.5.1: idle, alert, Do Not Disturb, every theme, timed screens, and the idle screen left on quit.

## [1.1.3] - 2026-11-26

- **Clearer status**: the menu now names what it is connected to (Home Assistant, Calendar, BUSY Bar), with a symbol for each state instead of three bare dots. Hover one for the reason when it is off or broken.

## [1.1.2] - 2026-11-26

- **Notarized**: this release is notarized and stapled by Apple, so a copy downloaded in a browser opens without a Gatekeeper warning.
- **One AWS setup**: busybar-push now uses On Air's IAM Roles Anywhere setup, and the older busybar-crop-ai stack is gone.

## [1.1.1] - 2026-11-26

- **Any Bedrock model**: Settings > Calendar > Titles > Model lists text models from every provider on Amazon Bedrock (Anthropic, Amazon, Meta, Mistral, OpenAI and more), by name. Automatic still follows the newest Claude Haiku.
- **Newer Claude models work**: On Air drops the temperature setting for models that choose their own, such as Claude Haiku 5.5.
- **Any AWS CLI profile**: the Set Up and Profile pickers list every profile the AWS CLI knows, with its account number when the config names one.
- **IAM Roles Anywhere**: the role Set Up makes can call any Bedrock model, so switching models needs no new setup. Set Up turns on a model's first use with the admin profile when the account hasn't used it yet.
- **Notarization**: releases are notarized once the notary key is saved (scripts/notary-setup.sh).

## [1.1.0] - 2026-11-26

The first release with an updater: from now on, On Air checks this page once a day and can install new versions itself.

- **Updates**: Settings > General > Updates. Check for updates automatically, or click Check for Updates…. On Air only installs a build signed by the same developer as the copy you have.
- **IAM Roles Anywhere setup**: Settings > Calendar > Titles. Set Up… makes a certificate and a Claude-only Bedrock role in your AWS account with one admin profile, or Set Up by Hand… shows the commands.
- **Bedrock models by name**: Settings > Calendar > Titles > Model lists Claude models from Bedrock. Automatic (the default) follows the newest Claude Haiku, so a retired model doesn't stop titles.
- **Locked at home**: on the power adapter, a locked Mac keeps the sign the same as an unlocked one.
- **Page titles spoken**: the spoken alert ends with the page's title (Settings > General > Page alerts).
- **Themes folder**: the built-in themes are in the Themes folder too, marked as built in.
- **James Bond theme**: one gun barrel walks across with a figure in black tie inside, who fires before the red.
- **Klingon theme**: the tag says KLINGON.
