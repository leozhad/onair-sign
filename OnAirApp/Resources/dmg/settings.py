# dmgbuild settings for On Air's installer window (see scripts/make-dmg.sh). make-dmg.sh passes
# app (the path to On Air.app) and background (the .tiff) with -D.
import os

app = defines["app"]  # noqa: F821 (dmgbuild provides `defines`)
background = defines["background"]  # noqa: F821

format = "UDZO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
hide_extension = ["On Air.app"]

window_rect = ((200, 120), (660, 420))
icon_size = 112
text_size = 13
icon_locations = {
    os.path.basename(app): (180, 210),
    "Applications": (480, 210),
}
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
default_view = "icon-view"
