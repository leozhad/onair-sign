# BUSY Bar screen camera for Home Assistant

`camera.busy_bar_screen` shows what the BUSY Bar's front screen shows right now: On Air's screen
when the Mac draws, On Air Home's when it doesn't, and anything else that's up (the APPS launcher,
a firmware screen). Open it in the Home Assistant app, at home or over Tailscale.

| Part | What it does |
|---|---|
| `custom_components/onair_bar_screen/` | The integration. When someone views the camera, it asks the bar for `GET /api/screen?display=0` (base64 BGR, 72 x 16 x 3), swaps it to RGB, scales it 8x with nearest neighbour and answers a 576 x 128 PNG |
| `onair_bar_screen.yaml` | The Home Assistant package that creates the camera |
| `test_onair_bar_screen.py` | Offline tests: BGR order, scaling, short or bad frames, HTTP 401, other errors, timeout, the shared cache |
| `deploy.sh` | Copies the integration and package to the Home Assistant host, with backups |

How it reads the bar:

- Only while someone looks. No background polling, nothing written to disk.
- One bar read is shared by every viewer for 1 second, and the live view asks once a second, so
  the bar sees at most about one read a second. A read gives up after 3 seconds.
- A failed read shows no picture and logs one warning per kind of failure (`bar refused the key
  (HTTP 401)`, `bar didn't answer in 3 s`, `bar read failed (ClientConnectorError)`). The warning
  never holds the bar's address or key.

Privacy:

- Viewing goes through Home Assistant's own camera proxy, so it needs a Home Assistant sign-in or
  the camera's short-lived access token. Home Assistant 2026.11 answers 403 to a request with no
  sign-in and 401 to a wrong one.
- It uses the bar key Home Assistant already holds (`busybar_key`); it makes no bar access token
  and adds no listening port.
- The screen can show meeting titles, so keep the camera out of Assist, Alexa and Google: after the
  first start, Settings > Voice assistants > Expose, or the `homeassistant/expose_entity` websocket
  call with `should_expose: false` for `conversation`, `cloud.alexa` and `cloud.google_assistant`.
  Camera entities aren't exposed by default.

## Setup

`secrets.yaml` needs the two entries the On Air Home package ([../home-assistant.yaml](../home-assistant.yaml))
already uses. The camera keeps only the scheme and host of `busybar_status_url`:

    busybar_status_url: "http://BAR_ADDRESS/api/status"
    busybar_key: "BAR_ACCESS_KEY"

`configuration.yaml` needs packages turned on:

    homeassistant:
      packages: !include_dir_named packages

## Deploy

1. Run the tests: `python3 OnAirApp/BarApp/home-assistant/test_onair_bar_screen.py`.
2. Copy the files: `OnAirApp/BarApp/home-assistant/deploy.sh SSH_HOST HA_CONFIG_DIR`. It puts the
   integration in `custom_components/onair_bar_screen/` and the package in
   `packages/onair_bar_screen.yaml`, and keeps anything it replaces in `HA_CONFIG_DIR/onair-backups/`
   (never inside `custom_components`, where Home Assistant would try to load the copy).
3. Check the config with a fresh scan, because a running Home Assistant doesn't see a new custom
   integration until it restarts: `docker exec HomeAssistant python3 -m homeassistant --script check_config -c /config`.
4. Restart Home Assistant (Settings > System > Restart, or `homeassistant.restart`).
5. Turn off exposure for Assist, Alexa and Google, as above.
6. Add a picture-entity or picture-glance card for `camera.busy_bar_screen` to a dashboard. The
   sample dashboard, `homeassistant/dashboard-on-air.yaml`, already has one: Bar screen, under Now.

Undo: delete `custom_components/onair_bar_screen/` and `packages/onair_bar_screen.yaml` (or put
back the copies in `onair-backups/`) and restart Home Assistant.
