# busybar-push

Send any image, GIF or video to a BUSY Bar's 72 x 16 front screen. Claude on
Amazon Bedrock picks the crop, the script shrinks every frame, encodes motion
to BUSY's `.anim` format, uploads it and shows it.

```
bin/busybar-push FILE [--hint "keep the logo"] [--mode auto|crop|fit] [--dry-run] [--open]
```

| Option | Does |
|---|---|
| `--hint TEXT` | Tells the model what to keep |
| `--mode crop` / `fit` | Fill the screen, or shrink with black bars. `auto` picks: crop when the picture is wide enough |
| `--box x,y,w,h` | Your own crop, in source pixels. Skips the model |
| `--no-ai` | Centered crop, no model call |
| `--aws-profile NAME` | Reach Bedrock with an AWS CLI profile (any sign-in the CLI supports, such as SSO) instead of IAM Roles Anywhere. Or set `BUSYBAR_AWS_PROFILE` |
| `--start S`, `--max-secs S`, `--fps N` | Which part of a video, and how smooth (defaults 0, 10, 15) |
| `--boost N` | Color and contrast boost for LEDs (default 1.2, 1 = off) |
| `--seconds N`, `--priority N`, `--no-loop` | How long to show it, over what, and play once |
| `--bar HOST` | BUSY Bar address. Default `10.0.4.20` (USB). Or set `BUSYBAR_HOST` |
| `--dry-run`, `--open`, `--out DIR` | Make files only, open the preview, where to write them |

Outputs go to `~/.cache/busybar-push/out/`: the asset (`.png` or `.anim`), an
LED-style preview, and `*.plan.json` with the crop it used.

## Access key

Over Wi-Fi the bar can require an access key (a 4 to 10 digit PIN). Store it once:

```
security add-generic-password -a leozh -s busybar-access-key -w
```

The script reads it from Keychain. `BUSYBAR_TOKEN` or `--token` also work.

## How the model is reached

```
busybar_push.py -> aws_signing_helper (1.8.6, SHA256 checked)
  -> IAM Roles Anywhere: On Air's trust anchor and profile (stack on-air-bedrock), 1-hour sessions
  -> role on-air-bedrock-bedrock: list and invoke Bedrock models only
```

busybar-push shares On Air's setup: the files in
`~/Library/Application Support/On Air/AWS` (`aws.json`, `cert.pem`, `key.pem` mode 600,
`aws_signing_helper`). It calls the model in `aws.json` (`ModelId`), which must take images.
`BUSYBAR_AWS_DIR` points it at another folder with the same files; without On Air's, it
falls back to `~/.config/busybar-push`.

With `--aws-profile`, boto3 uses that profile's credentials instead. The Region and model
still come from `aws.json`. A broad profile can do far more than the Bedrock-only role.

Only 1 to 3 downscaled frames (1024 px max) go to Bedrock, in your own account.
The BUSY `.anim` encoder is in `vendor/`, from busybar-firmware (see `vendor/SOURCE.txt`,
GPL-2.0-or-later).

Cut off access at once: disable the trust anchor (its ID is in `TrustAnchorArn`), or click
Remove in On Air's Settings > Calendar.

## Setup on a new machine

```
uv venv .venv --python 3.12 && uv pip install --python .venv/bin/python busylib pillow boto3 colorlog
bin/get-signing-helper.sh
brew install ffmpeg   # only for video files
```

Then set up IAM Roles Anywhere with On Air (Settings > Calendar > Titles > Set Up…), or by
hand with the steps in [docs/roles-anywhere.md](../docs/roles-anywhere.md).
