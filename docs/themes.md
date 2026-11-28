# Sign themes

A theme sets how the BUSY Bar looks and what On Air says: colours, words, pixel art and
icons, the idle screen and its motion, the page alert, and the spoken lines. Themes are plain JSON, so you can write
one in any editor. The format follows Kiro Crew's theme packs: a folder with a `theme.json`
manifest (`slug`, `name`, `emoji`, `formatVersion`), named colours, and credits that say who
owns what.

![The four built-in themes: idle, on a call, 3 minutes before, Do Not Disturb, page alert](screenshots/themes.png)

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

The Matrix, Klingon, Bond and Borg themes also recolour the app badges (Zoom, Teams and the rest)
while keeping each app's glyph.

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
| `colors.focus` | DO NOT DISTURB and FOCUS |
| `colors.idle1`, `idle2` | The idle screen's two lines |
| `colors.platforms` | The app name under ON AIR, per app (`zoom`, `teams`, `meet`, `slack`, `chime`, `facetime`, `other`) |
| `text.onAir`, `until`, `soon`, `next`, `dnd1`, `dnd2`, `focus` | The words. `{time}` and `{minutes}` fill in. |
| `text.idle1` | The idle screen's words. Settings can override them. |
| `text.idle2` | Line 2 of the idle screen. A list takes turns. `{clock}` and `{tag}` fill in. |
| `text.tag` | What `{tag}` shows. Settings can override it. |
| `images` | Pixel art: `rows` of characters with a `palette` (`.` is see-through), or `file` for a PNG in the theme folder. Up to 72 x 16. |
| `tints.focus` | Recolours the built-in Focus moon |
| `icons` | Swaps a screen's icon for one of the theme's images: `focus` (Do Not Disturb and Focus), `alert`, or an app (`zoom`, `teams`, `meet`, `slack`, `chime`, `facetime`, `other`) |
| `badges.background`, `badges.glyph` | Recolours all the built-in app badges, keeping each app's glyph |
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

Settings > Page Alerts turns them on or off, and Settings > Sounds picks where they're spoken.
Before the spoken line, each of those outputs plays the theme's alert sound (Settings > Page
Alerts > Sound, on by default): your `Sounds/<theme>/alert.wav` (or .mp3, .m4a, .aiff) if you've
added one, else the built-in theme's synthesized sound, the same one the tour plays. A theme of
yours without a file has no sound, only the line. **Test Page Alert** plays the sound and the
line without putting an alert on the sign. An alert takes over the sign (it
still goes blank when you're away) until it's cleared in the menu, from the switch, or after
the time limit. It's raised by:

| Way | How |
|---|---|
| Home Assistant | Pick a switch. `input_boolean.on_air_alert` ("On Air alert") is made for this; the On Air dashboard has a toggle for it. Clearing the alert in the app turns the switch off. |
| A link | `onair://alert?level=SEV2` and `onair://alert/off` |
| Test | Settings > Page Alerts > **Test Alert** |

Real pages, automatically: if your paging service can email each page to your work address,
turn that on there, then enter its sender in Settings > Page Alerts > From Outlook email >
**Sender contains**: the address, or a part of it such as the domain, so all of the service's
addresses count (for example `alerts.example.com` for `pager@alerts.example.com` and
`pager-prod@alerts.example.com`). If the MCP server lists only the sender's name, fill in
**Sender name contains** too. Page email stays off while the sender is empty. On Air then
checks Outlook every minute, through the same MCP server as the calendar, for that mail
(subjects like "INC-123 New Sev2 - …" or "You have a page from …"), and raises the alert.
Only the severity (SEV 2, SEV-2.5 or severity 1, found in the subject or preview, else the
label in Settings) goes to the sign; Home Assistant's sensors get just on or off.
The Mac has to be awake.

Settings > Page Alerts > Page titles > **Show on the sign** can add the page's own title, shortened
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
colours while you're home. See [`OnAirApp/BarApp/README.md`](../OnAirApp/BarApp/README.md).
