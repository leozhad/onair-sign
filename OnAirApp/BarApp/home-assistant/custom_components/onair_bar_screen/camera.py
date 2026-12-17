"""camera.busy_bar_screen: the BUSY Bar's front screen, read only while someone looks at it.

    camera:
      - platform: onair_bar_screen
        url: !secret busybar_status_url   # any URL on the bar; only its scheme and host are used
        key: !secret busybar_key
"""
import logging
from urllib.parse import urlsplit

try:  # Home Assistant 2026 validates with probatio, a voluptuous fork; older ones with voluptuous
    import probatio as vol
except ImportError:
    import voluptuous as vol

from homeassistant.components.camera import PLATFORM_SCHEMA, Camera
from homeassistant.helpers import config_validation as cv
from homeassistant.helpers.aiohttp_client import async_get_clientsession

from .screen import ScreenError, ScreenReader

_LOGGER = logging.getLogger(__name__)

PLATFORM_SCHEMA = PLATFORM_SCHEMA.extend(
    {vol.Required("url"): cv.url, vol.Required("key"): cv.string}
)


async def async_setup_platform(hass, config, async_add_entities, discovery_info=None):
    parts = urlsplit(config["url"])
    screen_url = f"{parts.scheme}://{parts.netloc}/api/screen?display=0"
    headers = {"X-API-Token": config["key"]}
    session = async_get_clientsession(hass)

    async def fetch():
        async with session.get(screen_url, headers=headers) as resp:
            return resp.status, await resp.text()

    async_add_entities([BusyBarScreen(ScreenReader(fetch))])


class BusyBarScreen(Camera):
    _attr_name = "BUSY Bar screen"
    _attr_unique_id = "onair_bar_screen"
    _attr_icon = "mdi:dots-grid"
    _attr_should_poll = False  # nothing reads the bar unless a viewer asks
    _attr_frame_interval = 1.0  # the live view's pace; the reader's cache matches it

    def __init__(self, reader):
        super().__init__()
        self.content_type = "image/png"  # Camera.__init__ sets it, so not a class attribute
        self._reader = reader
        self._last_error = None

    async def async_camera_image(self, width=None, height=None):
        try:
            png = await self._reader.png()
        except ScreenError as err:
            if str(err) != self._last_error:  # once per kind of failure, not every frame
                _LOGGER.warning("BUSY Bar screen: %s", err)
                self._last_error = str(err)
            return None
        if self._last_error:
            _LOGGER.info("BUSY Bar screen: reading again")
            self._last_error = None
        return png
