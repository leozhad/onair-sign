# On Air's Uber poller

Runs on the always-on NAS, outside Git and outside Home Assistant's container. It uses
`@crafter/uber-cli` to read the current ride once a minute while Home Assistant says to track it.
No Uber password, SMS code or session key is stored here.

## Layout

Everything lives in `/volume1/docker/onair-uber` on the Synology used here:

| Path | What it is |
|---|---|
| `node_modules/` | `@crafter/uber-cli@0.1.0` and `agent-browser@0.45.0` |
| `data/` | the CLI's `UBER_HOME`: the encrypted session and its key |
| `profile/` | the Chrome profile the CLI uses to sign in and refresh cookies |
| `chromelibs/` | the shared libraries Chrome for Testing needs on DSM |
| `poll.sh` | one `uber rides status --json` a minute while `enabled` exists |
| `start.sh` | starts Chrome and the poller; safe to run again |
| `chrome-run`, `agent-browser-run` | the CLI's browser setup |
| `poll.pid`, `chrome.pid`, `poll.log`, `connect.log` | process state |

Home Assistant shares `/config/onair_uber` with `/volume1/docker/homeassistant/config/onair_uber`.
It creates `enabled` and reads the CLI's raw `uber.json` from there.

## Install on the NAS

```sh
mkdir -p /volume1/docker/onair-uber
cd /volume1/docker/onair-uber
npm install @crafter/uber-cli@0.1.0 agent-browser@0.45.0
./node_modules/.bin/agent-browser install
```

Copy these scripts beside `node_modules`. On a Synology without root, install Chrome for Testing
through `agent-browser`, then give it the missing user-space libraries and point `chrome-run` at
both the browser and the library folder. Keep `LD_LIBRARY_PATH` inside `chrome-run`; exporting it
in the shell breaks DSM's own commands.

Start everything and sign in once:

```sh
./start.sh
UBER_HOME=/volume1/docker/onair-uber/data \
UBER_AGENT_BROWSER=/volume1/docker/onair-uber/agent-browser-run \
  ./node_modules/.bin/uber login --phone +1...
UBER_HOME=/volume1/docker/onair-uber/data \
UBER_AGENT_BROWSER=/volume1/docker/onair-uber/agent-browser-run \
  ./node_modules/.bin/uber login --code 1234
UBER_HOME=/volume1/docker/onair-uber/data \
UBER_AGENT_BROWSER=/volume1/docker/onair-uber/agent-browser-run \
  ./node_modules/.bin/uber doctor
```

The code is the one Uber texts the rider. The CLI encrypts the session in `data/`; the key is a
file there because DSM has no macOS Keychain. Keep that directory private.

Add a DSM Task Scheduler task that runs `/volume1/docker/onair-uber/start.sh` at boot as the user
who owns that folder, so a NAS restart brings the poller back. Don't run `poll.sh` and
`start.sh` from two schedulers: `start.sh` already checks `poll.pid`.

## Files the bar sees

`poll.sh` writes the CLI's raw envelope to `uber.json` in the shared folder. Home Assistant's
`home-assistant-uber.yaml` reads it and writes the compact `uber.json` the bar app expects. The
poller never writes to the bar and never requests or cancels a ride.
