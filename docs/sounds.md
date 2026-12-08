# Sound & Alerts

On Air speaks meeting warnings and page alerts, and plays the tour. Settings > Sound & Alerts sets where
each one plays.

## Where sounds play

Settings > Sound & Alerts > Where sounds play is one table: a row for each kind of sound and a box for
each output. A kind plays at once on every output ticked in its row that is set up.

| Kind | Plays |
|---|---|
| Meeting warnings | A few minutes before a meeting (Warn before a meeting, which also starts the bar's countdown and the `onair_meeting_soon` event), only when you're home, not on a call, not paused, and inside Speak from / Until. Also the menu's Test Announcement and `onair://test-announcement`. |
| Page alerts | When a page alert starts, with the same checks. The theme's alert sound plays first (below). |
| The tour | The tour's house-speaker demo. The narration itself always plays on the bar, since it's timed to the bar's screens. |

| Output | What it needs | Notes |
|---|---|---|
| House speakers | Home Assistant, and speakers picked in Settings > Sound & Alerts | Home Assistant's `media_player.play_media` with `announce: true` and its text-to-speech engine (Piper here). A new Piper voice downloads on first use. **Preview on Mac** plays the voice on this Mac only. |
| This Mac | Outputs picked in Settings > Sound & Alerts | Built-in or plugged-in outputs, or System default, which follows System Settings > Sound. A macOS voice, at its own volume. macOS lists an AirPlay speaker only while the Mac is already playing to it. |
| BUSY Bar speaker | Settings > BUSY Bar set up | Home Assistant's Piper voice or the Mac's, at its own volume. On Air sends the speech as 16-bit mono PCM at 44.1 kHz and plays it with the bar's `/api/audio/play`. The tour has its own volume. |

Each output has a volume and a **Test** button, and each row a play button. Type a volume in its
box or use its stepper; the slider shows the same value. An output that isn't set up is greyed out
with the reason under its name.

## Page alert sound

Settings > Sound & Alerts > Page alert sound > **Play the theme's alert sound first** is on by default. Before
the spoken alert, each output plays the theme's alert sound: your `Sounds/<theme>/alert.*` file,
else the built-in theme's synthesized one. A theme of yours without a file has no sound, only the
line. **Test Page Alert** plays the sound and the line without putting an alert on the sign.

- The bar and the Mac play the sound and the line as one clip, the voice starting just before the
  sound ends.
- The house speakers play the sound from Home Assistant's media, then the line about 1.5 s after it
  ends. On Air uploads each sound once per run (into an `onair` folder in Media > My media if
  you've made one, else the media root), which needs an administrator's token. If the upload or
  the play fails, the line is still spoken.

## Your own sounds

Put sound files in `~/Library/Application Support/On Air/Sounds/<theme>/` (`tng`, `matrix`,
`klingon`, `bond`, `borg`, or your own theme's slug). **Open Sounds Folder** in
Settings > BUSY Bar > Tour makes the folders. WAV, MP3, M4A or AIFF; anything missing uses the
built-in, synthesized sound. Your files stay on your Mac and aren't part of the repo.

| File | Plays | Longest |
|---|---|---|
| `<theme>/alert.wav` | Before every spoken page alert, and in the tour at that theme's alert | 6 s |
| `<theme>/intro.wav` | In the tour, at the line that presents the theme (TNG: the Themes line), then the narration | 14 s |
| `<theme>/intro.json` | Optional `{"leadIn": 0.45, "voiceAt": 5.8, "duck": 0.35}`: seconds of silence before the intro (up to 5 s) to line it up with the screen, where in the intro the narration starts over it (without it, the narration follows the intro), and the intro's level under the voice (0 to 1) | |
| `tng/transporter.wav` | The tour's beam-out; the screen's sparkle runs as long | 6 s |

Longer files are cut with a short fade, and each is brought to about the narration's loudness.

## The tour's narration

The tour speaks in the voice On Air uses on the bar (Home Assistant's Piper voice, or this Mac's).
Each line is made once per voice and kept in `~/Library/Application Support/On Air/Tour`, so later
tours start quickly.
