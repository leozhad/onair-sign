# Sign themes

A theme sets how the BUSY Bar looks and what On Air says: colours, words, pixel art and
icons, the idle screen and its motion, the page alert, and the spoken lines. Themes are plain JSON, so you can write
one in any editor. The format follows Kiro Crew's theme packs: a folder with a `theme.json`
manifest (`slug`, `name`, `emoji`, `formatVersion`), named colours, and credits that say who
owns what.

![The five built-in themes: idle, next meeting, on a call, Do Not Disturb, page alert](screenshots/themes.png)

| Theme | Idle screen | Page alert | Do Not Disturb icon |
|---|---|---|---|
| 🖖 Star Trek · TNG (default) | ![TNG idle](screenshots/theme-tng-idle.gif) | ![TNG red alert](screenshots/theme-tng-alert.gif) | a PADD |
| 💊 The Matrix | ![Matrix idle](screenshots/theme-matrix-idle.gif) | ![Matrix system failure](screenshots/theme-matrix-alert.gif) | the red and blue pills |
| 🦅 Klingon | ![Klingon idle](screenshots/theme-klingon-idle.gif) | ![Klingon battle stations](screenshots/theme-klingon-alert.gif) | a bat'leth |
| 🍸 James Bond | ![Bond idle with the gun barrel](screenshots/theme-bond-idle.gif) | ![Bond: for your eyes only, then code red](screenshots/theme-bond-alert.gif) | a bow tie |
| 🟩 Borg | ![Borg idle](screenshots/theme-borg-idle.gif) | ![Borg: resistance is futile](screenshots/theme-borg-alert.gif) | a regeneration alcove |

| Theme | Spoken warning | Spoken page alert |
|---|---|---|
| TNG | "Bridge to Captain. Incoming transmission. Please report to your ready room. Zoom call in 3 minutes." | "Red alert. All hands to battle stations. Captain, please report to your ready room." |
| Matrix | "This is your operator. Zoom call in 3 minutes." | "This is your operator. Agents are coming. You have a Sev 2 page." |
| Klingon | "Warrior. Zoom call in 3 minutes. Kahplah!" | "Battle stations, warrior. You have a Sev 2 page. Today is a good day to die." |
| Bond | "Zoom call in 3 minutes. Your briefing awaits." | "For your eyes only. Double-oh-seven, code red. You have a Sev 2 page." |
| Borg | "We are the Borg. Zoom call in 3 minutes. Resistance is futile." | "We are the Borg. You have a Sev 2 page. Resistance is futile." |

Every other screen is the theme's too: its words, colours and art. Where a screen has two turns
of words, they take turns every few seconds (the same beat as TIL 9:30 on a call), the theme's
first, the plain ones second, so the screens hold still and the bar scrolls long titles itself.
The app badges keep each app's glyph and name, so the app on a call stays recognisable.

| Screen | TNG | Matrix | Klingon | Bond | Borg |
|---|---|---|---|---|---|
| Next | BRIEFING / NEXT 2:00, LCARS pill badge | THE ORACLE / NEXT 2:00, a bent spoon | BATTLE / NEXT 2:00, blade badge | MISSION / NEXT 2:00, a briefcase | COLLECTIVE / NEXT 2:00, a small cube |
| 3 minutes before | INCOMING / IN 3 MIN, the combadge | INCOMING / CALL IN 3, a payphone | BATTLE IN 3, a d'k tahg | M CALLING / IN 3 MIN, a pistol | COMPLY / IN 3 MIN, square badge |
| On a call | ON SCREEN, the app on an LCARS pill in an LCARS colour | HARDLINE | IN BATTLE | IN ACTION, round badge | LINKED |
| Do Not Disturb | SHIELDS UP / DO NOT DISTURB, a ship in its shields | ACCESS DENIED / DO NOT DISTURB, the pills | WARRIOR ON GUARD / DO NOT DISTURB, a bat'leth | TOP SECRET / DO NOT DISTURB, a bow tie | REGEN CYCLE / DO NOT DISTURB, an alcove |
| Focus (named) | ENGAGED / the name, a PADD | PROGRAM, the pills | DUTY, a bat'leth | OPERATION, a bow tie | DIRECTIVE, an alcove |
| A flight next | SHUTTLE / DEP 9:40, a shuttlecraft | EXIT 9:40, the payphone | LAUNCH / DEP 9:40, a Bird-of-Prey | JET 9:40, a jet | TRANSWARP / DEP 9:40, the cube |
| Mac off: in a meeting / in flight | ON DUTY / AT WARP | HARDLINE / IN TRANSIT | IN BATTLE / CLOAKED | ON MISSION / AIRBORNE | LINKED / IN CONDUIT |
| Uber ride home | TRANSPORT 4 MIN, a transporter beam | EXIT 4 MIN, the Nebuchadnezzar hovercraft | RETRIEVE 4 MIN, a red transporter beam | PICKUP 4 MIN, an Aston Martin | RETRIEVE 4 MIN, a Borg sphere |

The idle screen is also the away screen: when Home Assistant says you're away, and (without the
clock) what the bar keeps when the Mac sleeps. Pause leaves the bar blank in every theme.

Every screen of each theme, both turns or two moments of each, with made-up meetings and a
made-up flight:

| | |
|---|---|
| ![Every TNG screen](screenshots/theme-tng-screens.png) | ![Every Matrix screen](screenshots/theme-matrix-screens.png) |
| ![Every Klingon screen](screenshots/theme-klingon-screens.png) | ![Every James Bond screen](screenshots/theme-bond-screens.png) |
| ![Every Borg screen](screenshots/theme-borg-screens.png) | |

The Matrix, Klingon, Bond and Borg themes also recolour the app badges (Zoom, Teams and the rest)
while keeping each app's glyph; TNG, Klingon, Bond and Borg reshape them (an LCARS pill with the
glyph cut out, a blade, a gun-barrel circle, a cube face).

The Matrix and Klingon colours come from the Kiro Crew packs
[kirocrew-theme-matrix](https://github.com/leozhad/kirocrew-theme-matrix) and
[kirocrew-theme-klingon-bird-of-prey](https://github.com/leozhad/kirocrew-theme-klingon-bird-of-prey),
which were measured on the films. TNG uses the published LCARS palette. Bond's colours and
all the pixel art are original. These are unofficial fan themes; each one's `credits` names
the owners of the marks it nods to.

## Where themes live

| Place | What |
|---|---|
| `OnAirApp/Themes/<slug>/theme.json` | The built-in themes. `build-app.sh` copies them into the app. |
| `~/Library/Application Support/On Air/Themes/<slug>/theme.json` | Your themes. A theme here with a built-in slug replaces the built-in one. |
| `OnAirApp/Themes/theme.schema.json` | JSON Schema for the format. Editors that read `$schema` check your file as you type. |

Settings > Theme picks a theme, shows its screens moving, and has **Install Theme…** (a
folder or a `theme.json`), **Open Themes Folder** and **Reload**. A broken theme is listed
there with the reason, and the others keep working.

## Get a theme from a link

Paste a link in Settings > Theme > **Get a theme**:

| Link | What happens |
|---|---|
| `github.com/owner/repo` | Downloads the repo's default branch as a zip and installs every `theme.json` in it |
| `github.com/owner/repo/tree/branch/folder` | That branch (or tag), only the themes under that folder |
| `github.com/owner/repo/blob/branch/x/theme.json`, or any `https://…/theme.json` | That one file, plus the PNGs it names, fetched from beside it |
| `https://…/theme.zip` | Unzips it and installs every `theme.json` inside |

The link is saved with the theme, so **Update** fetches it again. Downloads are https only,
at most 8 MB, and keep only JSON, PNG and text files; links and paths outside the folder are
refused. Private GitHub repos need a zip link instead. A Kiro Crew theme pack works too (for
example `github.com/leozhad/kirocrew-theme-klingon-bird-of-prey`): On Air reads its
`variables.json` and borrows the colours.

## Make one

The built-in themes are in the themes folder too
(`~/Library/Application Support/On Air/Themes/<slug>`), each with a `.builtin.json`
marker. On Air replaces those copies when it updates, and Settings > Theme lists them under
Built In. A folder of yours without the marker, even with a built-in slug, is never touched.

1. Copy a built-in folder, such as `bond`, to a new folder in the themes folder, and delete
   the copy's `.builtin.json`.
2. Change `slug` (lower-case letters, digits, dashes) and `name`.
3. Edit, then press **Reload** in Settings > Theme. It shows under Yours.

Every field except `formatVersion`, `slug` and `name` is optional. Anything left out keeps
the plain default.

```json
{
  "$schema": "../theme.schema.json",
  "formatVersion": 1,
  "slug": "my-theme",
  "name": "My theme",
  "emoji": "📻",
  "description": "One line for Settings.",
  "credits": "Who owns the marks this nods to, and where the colours came from.",
  "palette": { "gold": "#D4AF37", "red": "#E0162B" },
  "colors": { "onAir": "$red", "idle1": "$gold" },
  "text": { "idle1": "On the air", "idle2": ["{tag}", "{clock}"], "tag": "WXYZ" },
  "images": {
    "mic": { "palette": { "g": "$gold" }, "rows": ["..gg..", ".gggg.", ".gggg.", "..gg..", "...g..", ".gggg."] }
  },
  "idle": { "icon": "mic", "effect": { "type": "rain", "colors": ["$gold", "#5A4A10"] } },
  "speech": { "warning": "{app} in {minutes} {minuteWord}.{title} Stand by." },
  "app": { "accent": "$gold" }
}
```

## Fields

| Field | What it does |
|---|---|
| `palette` | Named colours (`#RRGGBB`). Anywhere else, `$name` uses one. |
| `colors.onAir`, `onAirUntil` | ON AIR, and the TIL 9:30 that takes turns with the app's name |
| `colors.soon`, `next`, `title` | IN 3 MIN (blinks), NEXT 2:00, and the meeting title under them |
| `colors.focus`, `focus2` | DO NOT DISTURB and FOCUS: line 1, and line 2 (`focus2`, default `focus`) |
| `colors.idle1`, `idle2` | The idle screen's two lines |
| `colors.platforms` | The app name under ON AIR, per app (`zoom`, `teams`, `meet`, `slack`, `facetime`, `other`) |
| `text.onAir`, `until`, `soon`, `next`, `dnd1`, `dnd2`, `focus` | The words. `{time}` and `{minutes}` fill in. Each but `until` takes a string, or a list of two turns that take turns every few seconds, the first first (`dnd1` and `dnd2` turn together). |
| `text.flight` | The next screen for a flight (default `DEP {time}`; `{time}` is when it leaves). Line 2 is the route and the flight number, taking turns. |
| `text.meeting`, `text.inFlight` | On Air Home (Mac-off mode): line 1 while a meeting is on (default IN MEETING), and during a flight (IN FLIGHT). `inFlight` also opens line 2's turns on the live in-flight screen. |
| `text.landed`, `text.cancelled`, `text.diverted` | On Air Home's live flight screen (Home Assistant's `flight.json`): line 1 for an hour after landing (default LANDED), and when the flight is cancelled or diverted (CANCELED, DIVERTED, in the alert colours `alert.color1` and `color2`). A string or two turns; they sit beside the `flight` icon with 3 pixels kept on the right for the stale mark, so about 8 letters. |
| `text.uber`, `text.uberPickup`, `text.uberHome` | On Air Home's Uber ride screen (Home Assistant's `uber.json`): the theme's word opening line 2, line 1 while the driver comes (`{time}` is the pickup ETA), and line 1 once you're in the car (`{time}` is the arrival time). A string or two turns. |
| `text.idle1` | The idle screen's words. Settings can override them. |
| `text.idle2` | Line 2 of the idle screen. A list takes turns. `{clock}` and `{tag}` fill in. |
| `text.tag` | What `{tag}` shows. Settings can override it. |
| `images` | Pixel art: `rows` of characters with a `palette` (`.` is see-through), or `file` for a PNG in the theme folder. Up to 72 x 16. |
| `tints.focus` | Recolours the built-in Focus moon |
| `icons` | Swaps a screen's icon for one of the theme's images: `focus` (Do Not Disturb and Focus), `dnd` (Do Not Disturb only), `alert`, `next`, `soon`, `flight`, `uber`, or an app (`zoom`, `teams`, `meet`, `slack`, `facetime`, `other`). For `next`, `soon`, `dnd`, `flight` and `uber`, an image narrower than 16 pixels moves the words to 2 pixels from its edge, which gives them room. `craft` is the small sprite that moves along the route on On Air Home's live in-flight screen: at most 12 x 7, nose to the right (without it, a plain white airliner, 9 x 5). |
| `badges.background`, `badges.glyph` | Recolours all the built-in badges (each app's, the flight's and the Uber ride's), keeping each glyph. A black glyph (`#000000`) is cut out of the badge. |
| `badges.platforms` | One badge colour per app (`zoom`, ..., `flight`, `uber`), over `background` |
| `badges.shape` | An image (16 x 16) for the badges' outline: its white (`#FFFFFF`) pixels take the badge's colour, other colours stay, and the glyph is cut to it |
| `alert.line1`, `alert.line2` | The page alert's words; a list takes turns. An empty `line2` gives one line in the middle. `{level}` is the severity (SEV 2); `{label}` is the page's shortened title when Settings shows titles (a `{label}` turn is skipped otherwise). |
| `alert.color1`, `color2`, `icon`, `cycleSeconds`, `effect` | The alert's colours (a colour, or a list that takes turns with the lines), icon, timing and motion |
| `idle.icon` | An image for the left of the idle screen, or `null` for none |
| `idle.textX`, `idle.line2` | Where the words start, and a narrower box for line 2 (`x`, `width`) |
| `idle.sprites` | Images at `x`, `y`. `frames` take turns. |
| `idle.cycleSeconds` | How long each line-2 text and sprite frame stays up (default 3) |
| `idle.effect` | A moving background, with `colors` (brightest first), `loopSeconds` (1 to 20), `density` (rain), `size` (scan trail, spotlight radius, barrel opening) and `seed`. Types: `rain`, `scan`, `spotlight`, `streaks` (rails race in and flare; colours outer, middle, inner, rail, glow), `pulse` (the screen glows and fades), `grid` (a drifting tactical grid with a sweeping line; colours sweep, grid, trail) and `barrel` (one rifled barrel walks in from the right with a figure in black tie inside, the figure turns to face you and fires a small pistol, red runs down, then the words return; the sequence has the screen for the first 60% of the loop; colours opening, rifling light, rifling dark, red, figure, flash, pistol) |
| `speech.warning` | The spoken warning. `{app}` ("Zoom call"), `{minutes}`, `{minuteWord}`, and `{title}` (" The title." when titles are spoken, else nothing) |
| `speech.alert` | Said once when a page alert starts, inside the quiet hours. `{level}` fills in. |
| `app.accent` | Tints the menu and Settings |
| `$schema` | Ignored by On Air; lets editors check the file |

Words for the bar must fit its 72 x 16 screen with the 5 x 7 font: about 9 letters beside a 16-pixel
icon, 10 beside a narrow one. Only letters, digits, space and `: - & . , ' / + ?` draw; the bar
can restart on a character it lacks. Settings shows a word that's too long scrolling.

## Flights

A calendar entry that's a flight gets the theme's flight screen instead of a meeting's. On Air
reads the raw title (before the sign's folding drops the emoji), and the location and notes:

| Counts alone | Needs a second sign |
|---|---|
| a plane emoji (✈ 🛫 🛬 🛩) in the title or location | two codes joined by a dash, slash or "to" (SEA-SFO, SEA to SFO) |
| two airport codes joined by an arrow (SEA→SFO, SEA -> SFO), invisible spaces and all | a flight number from a known airline (AS 330, UA123) |
| codes or a flight number with nothing else in the title (SEA-SFO • 14C) | Flight, Flying, Depart, Boarding, Airlines and the like; an airport or terminal in the location; a TripIt link |

So "AWS-SFO offsite planning", "Q4 OKR sync" and "DL 2026 review" stay meetings.

| Screen | What it shows |
|---|---|
| Next (inside Settings' next-meeting window) | the theme's `text.flight` with the time it leaves, the `flight` icon, and the route and flight number taking turns on line 2 (FLIGHT when titles are off). It stays up to the time it leaves: a flight never gets the 3-minute warning screen. |
| During it (Mac on) | nothing changes: On Air draws ON AIR only for a call it detects, so a call from the plane is still ON AIR, and the rest of the time it's the idle screen (you're away anyway). |
| During it (Mac off, Home Assistant says home) | On Air Home shows the theme's `text.inFlight` with the route and the landing time taking turns |
| During it (away) | the idle screen, as for meetings, unless Home Assistant follows the flight (below) |

A flight is never announced: no spoken "call in 3 minutes" and no `onair_meeting_soon` event.

### The live flight screen

With [home-assistant-flight.yaml](../OnAirApp/BarApp/home-assistant-flight.yaml), Home Assistant
follows your next TripIt flight with FlightAware and On Air Home shows it while you're away and
the Mac is off (the [README](../README.md#live-flight-status) has the setup). Every phase uses
the theme:

| Phase | Theme fields |
|---|---|
| Before it leaves | `text.flight` and the `flight` icon on line 1; `colors.soon` for a delay, `colors.title` for the rest of line 2 |
| In the air | `icons.craft` on the route line, `colors.next` for the airports and the flown part, a dimmed `colors.title` for the rest; `text.inFlight` first among line 2's turns |
| Landed | `text.landed` and the `flight` icon |
| Cancelled, diverted | `text.cancelled`, `text.diverted`, in `alert.color1` with line 2 in `alert.color2` |

The built-in themes:

| Theme | Craft | Landed | Cancelled | Diverted |
|---|---|---|---|---|
| Star Trek TNG | a shuttlecraft, 8 x 4 | DOCKED / LANDED | SCRUBBED / CANCELED | REROUTED / DIVERTED |
| The Matrix | a hovercraft, 9 x 4 | UNPLUGGED / LANDED | GLITCH / CANCELED | DEJA VU / DIVERTED |
| Klingon | a Bird-of-Prey, 9 x 5 | VICTORY / LANDED | DISHONOR / CANCELED | RETREAT / DIVERTED |
| James Bond | a business jet, 9 x 5 | IN PLACE / LANDED | ABORTED / CANCELED | EVASIVE / DIVERTED |
| Borg | a cube, 5 x 5 | COMPLETE / LANDED | FUTILE / CANCELED | ADAPTING / DIVERTED |

On Air sends these with the theme's look (`screens.live`, and `craft.png` in the look's folder).

After a LAX landing, [the Uber ride](../README.md#uber-ride-home) takes the screen until you're
home. It uses the theme's badge for `other` apps beside the words, `colors.next` for line 1 (the
pickup ETA, or the time home once you're in the car) and Uber's own words, `colors.soon` for the
pickup and PIN, and `colors.title` for the driver, car and plate, arrival home, distance and fare.
Settings > Theme and the tour preview it with a made-up ride.

## How it reaches the bar

Screens that hold still go to the bar as images and text, and the bar scrolls long
titles itself. A screen that moves (an effect, sprite frames, or line 2 taking turns) is
drawn by On Air frame by frame, 8 frames a second, and sent as one looping `.anim`: the
same pixels the menu and the menu bar icon show. Every effect repeats exactly once per
`loopSeconds`, so the loop has no jump. The `.anim` writer is checked byte for byte against
BUSY's own encoder (`busybar-push/vendor/seq2anim.py`, limited to raw pixels and bitmap
masks). The words and the art get a one-pixel dark edge over an effect, so they stay
readable.

## Page alerts

Settings > Sound & Alerts > Page alerts turns them on or off, and Settings > Sound & Alerts picks where they're spoken.
Before the spoken line, each of those outputs plays the theme's alert sound (see
[Sounds](sounds.md#page-alert-sound)). An alert takes over the sign while you're home; when
you're away, the idle screen stays up. The alert lasts until it's cleared in the menu, from
the switch, or after the time limit. It's raised by:

| Way | How |
|---|---|
| Home Assistant | Pick a switch. `input_boolean.on_air_alert` ("On Air alert") is made for this; the On Air dashboard has a toggle for it. Clearing the alert in the app turns the switch off. |
| A link | `onair://alert?level=SEV2` and `onair://alert/off` |
| Test | Settings > Sound & Alerts > **Test Alert** |

Real pages, automatically: if your paging service can email each page to your work address,
turn that on there, then enter its sender in Settings > Sound & Alerts > From Outlook email >
**Sender contains**: the address, or a part of it such as the domain, so all of the service's
addresses count (for example `alerts.example.com` for `pager@alerts.example.com` and
`pager-prod@alerts.example.com`). If the MCP server lists only the sender's name, fill in
**Sender name contains** too. Page email stays off while the sender is empty. On Air then
checks Outlook every minute, through the same MCP server as the calendar, for that mail
(subjects like "INC-123 New Sev2 - …" or "You have a page from …"), and raises the alert.
Only the severity (SEV 2, SEV-2.5 or severity 1, found in the subject or preview, else the
label in Settings) goes to the sign; Home Assistant's sensors get just on or off.
The Mac has to be awake.

Settings > Sound & Alerts > Page titles > **Show on the sign** can add the page's own title, shortened
to about 12 letters: by rules, or by Claude on Bedrock when that's on (cached once per title,
like meeting titles). A page title can name a security issue, so this is off by default.
Home Assistant's sensors never get a page title. **Say the page's title** (on by default) adds
it to the spoken alert; Home Assistant's text-to-speech gets that sentence when its voice is the
one speaking.

## When you're away

When Home Assistant says you're away, the sign shows the theme's idle screen (with the clock,
while the Mac is home and awake). When the Mac sleeps or On Air quits, it first leaves the
theme's idle screen on the bar with no time limit, minus the clock, which would stop: the
tag shows instead (1701-D, ZION, KLINGON, MI6, ZERO ONE). Every other screen expires on the
bar 180 seconds after the Mac's last refresh, so the bar never keeps a stale ON AIR.

With Mac-off mode on (Settings > BUSY Bar > When the Mac sleeps or quits), the bar's own On Air Home app takes over instead
of that idle screen. On Air puts the current theme's idle screen in the app's folder, and the
app shows it with a live clock, animation and all, and shows your meetings in the theme's
colours while you're home. While you're away and flying, it shows [the live flight
screen](#the-live-flight-screen) instead. See [`OnAirApp/BarApp/README.md`](../OnAirApp/BarApp/README.md).
