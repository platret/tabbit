# dmgbuild layout for the Tabbit installer. Used by make-dmg.sh.
# Icon centres match the pads drawn in background.html (660 x 400 window).
import os

app = defines["app"]
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents/Resources/AppIcon.icns")
background = defines["bg"]
format = "UDZO"

window_rect = ((200, 140), (660, 488))  # frame incl. title + path + status bars
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False

icon_size = 112
text_size = 13
icon_locations = {"Tabbit.app": (180, 196), "Applications": (480, 196)}
