"""Check the default Nimi palette in README.md with Python 3."""
from pathlib import Path
import re

colors = dict()
for name, light, dark in re.findall(
    r'^\|(\w+)\|#([0-9A-F]{6})\|#([0-9A-F]{6})\|',
    Path(__file__).with_name('README.md').read_text(encoding='utf-8'), re.M
):
    colors[name] = (light, dark)


def luminance(rgb):
    channels = [int(rgb[i:i+2], 16) / 255 for i in (0, 2, 4)]
    return sum(weight * (v / 12.92 if v <= .04045 else ((v + .055) / 1.055) ** 2.4)
               for weight, v in zip((.2126, .7152, .0722), channels))


pairs = []
for fg in ('text', 'muted'):
    for bg in 'surface canvas sidebar hover press selected selectedHover'.split():
        pairs.append((fg, bg, 4.5))
for base in ('accent', 'danger'):
    for suffix in ('', 'Hover', 'Press'):
        pairs.append(('on' + base.title(), base + suffix, 4.5))
    for bg in ('surface', 'canvas'):
        pairs.append((base, bg, 4.5))
for fg in ('danger', 'warning', 'success'):
    pairs.append((fg, fg + 'Soft', 4.5))
for fg in ('outline', 'accent'):
    for bg in 'surface canvas sidebar hover press selected selectedHover'.split():
        pairs.append((fg, bg, 3))
for bg in ('outline', 'muted', 'text'):
    pairs.append(('onAccent', bg, 3))

failed = 0
for index, theme in enumerate(('light', 'dark')):
    for fg, bg, minimum in pairs:
        lo, hi = sorted(luminance(colors[key][index]) for key in (fg, bg))
        ratio = (hi + .05) / (lo + .05)
        if ratio < minimum:
            print(theme, fg, bg, round(ratio, 3), '<', minimum)
            failed += 1
print(f'{2 * len(pairs)} checks, {failed} failed')
raise SystemExit(bool(failed))
