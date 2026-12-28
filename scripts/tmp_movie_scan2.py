import io
for path in [r"lib\detail_screen.dart", r"lib\episode_browser.dart", r"lib\player_screen.dart", r"lib\main.dart", r"lib\widgets.dart", r"lib\downloads_screen.dart"]:
    lines = io.open(path, encoding="utf-8").read().split("\n")
    for i, l in enumerate(lines, 1):
        if "集" in l:
            print("%s:%d: %s" % (path.split("\\")[-1], i, l.strip()[:160]))
