# Окошко, которое видит человек, когда открывает Asha.dmg.
import os
here = defines["here"]
app = defines["app"]
name = os.path.basename(app)
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(here, "..", "AppIcon.icns")
background = os.path.join(here, "background.png")  # рядом @2x для чётких экранов
format = "ULFO"
filesystem = "HFS+"
window_rect = ((240, 200), (660, 448))
default_view = "icon-view"
show_toolbar = show_sidebar = show_status_bar = show_tab_view = show_pathbar = False
icon_size = 128
text_size = 13
arrange_by = None
icon_locations = {name: (160, 205), "Applications": (500, 205)}
