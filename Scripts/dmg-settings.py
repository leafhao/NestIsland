# "defines" is supplied by dmgbuild. Coordinates are in Finder points.
app = defines["app"]
files = [app]
symlinks = {"Applications": "/Applications"}
icon = app + "/Contents/Resources/NestIsland.icns"
background = defines["background"]
window_rect = ((180, 145), (600, 352))
icon_locations = {"NestIsland.app": (154, 189), "Applications": (446, 189)}
icon_size = 104
text_size = 13
format = "UDZO"
filesystem = "HFS+"
