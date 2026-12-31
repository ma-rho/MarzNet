#!/usr/bin/env python3
"""Draws every MarzNet icon from one place.

Run it from the project folder after changing a shape here:

    python3 brand/make_icons.py

It writes brand/svg, brand/png, the iPhone, Android and web app icons, and
lib/widgets/marz_icon_paths.dart. It needs rsvg-convert (librsvg).
"""
import pathlib
import re
import subprocess

ROOT = pathlib.Path(__file__).resolve().parent.parent
OBSIDIAN, CORAL, CRATER = '#0F0E0E', '#FC5343', '#470112'
WARM, INK = '#F9F3EA', '#141413'


def circle(x, y, r):
    return f'M{x - r:g} {y:g} A{r:g} {r:g} 0 1 1 {x + r:g} {y:g} A{r:g} {r:g} 0 1 1 {x - r:g} {y:g} Z'


# --- Interface icons, on a 24 x 24 grid -----------------------------------
# Each part is (what, width, path):
#   ink    an outline in the text colour
#   inside a coral shape behind the outline, left out when the icon is off
#   mark   a coral detail that takes the text colour when the icon is off
# A width of 0 fills the shape.
STROKE = 2.3
BUBBLE = ('M7.4 3.7 L16.6 3.7 A4.1 4.1 0 0 1 20.7 7.8 L20.7 13 A4.1 4.1 0 0 1 16.6 17.1 '
          'L11.2 17.1 L6.9 20.6 L6.7 17 A4.1 4.1 0 0 1 3.3 13 L3.3 7.8 A4.1 4.1 0 0 1 7.4 3.7 Z')
HEART = ('M12 20.5 L4.5 13.1 C2.3 10.9 2.3 7.4 4.5 5.3 C6.6 3.2 10 3.4 12 6.2 '
         'C14 3.4 17.4 3.2 19.5 5.3 C21.7 7.4 21.7 10.9 19.5 13.1 Z')
BOOKMARK = 'M5.8 4.6 A1.2 1.2 0 0 1 7 3.4 L17 3.4 A1.2 1.2 0 0 1 18.2 4.6 L18.2 20.5 L12 15.7 L5.8 20.5 Z'
DOOR = 'M9.4 20.3 L9.4 16 A2.6 2.6 0 0 1 14.6 16 L14.6 20.3'
ARROW = 'M13.9 4.2 L20.8 9.6 L13.9 15 Z'
FRAME = ('M7.5 3.4 L16.5 3.4 A4.1 4.1 0 0 1 20.6 7.5 L20.6 16.5 A4.1 4.1 0 0 1 16.5 20.6 '
         'L7.5 20.6 A4.1 4.1 0 0 1 3.4 16.5 L3.4 7.5 A4.1 4.1 0 0 1 7.5 3.4 Z')
BAG = ('M6.9 8.3 L17.1 8.3 A1.4 1.4 0 0 1 18.5 9.4 L20.5 18.6 A1.4 1.4 0 0 1 19.1 20.4 '
       'L4.9 20.4 A1.4 1.4 0 0 1 3.5 18.6 L5.5 9.4 A1.4 1.4 0 0 1 6.9 8.3 Z')
HANDLE = 'M8.5 8.2 L8.5 6.9 A3.5 3.5 0 0 1 15.5 6.9 L15.5 8.2'
SPEAKER = ('M4.4 9.2 L7.2 9.2 L12 5 L12 19 L7.2 14.8 L4.4 14.8 A1 1 0 0 1 3.4 13.8 '
           'L3.4 10.2 A1 1 0 0 1 4.4 9.2 Z')
ICONS = {
    'home': [
        ('inside', 0, DOOR + ' Z'),
        ('ink', STROKE, DOOR),
        ('ink', STROKE, 'M12 3.1 L20.3 9.7 L20.3 18.8 A1.5 1.5 0 0 1 18.8 20.3 L5.2 20.3 '
                        'A1.5 1.5 0 0 1 3.7 18.8 L3.7 9.7 Z'),
    ],
    'search': [
        ('mark', 0, circle(12.5, 7.9, 1.5)),
        ('ink', STROKE, circle(10.3, 10.3, 6.9)),
        ('ink', STROKE, 'M15.4 15.4 L20.6 20.6'),
    ],
    'add': [
        ('ink', STROKE, FRAME),
        ('mark', STROKE, 'M12 8.2 L12 15.8 M8.2 12 L15.8 12'),
    ],
    'videos': [
        ('ink', STROKE, FRAME),
        ('mark', 0, 'M10.2 8.8 L15.4 12 L10.2 15.2 Z'),
        ('mark', 1.6, 'M10.2 8.8 L15.4 12 L10.2 15.2 Z'),
    ],
    'grid': [
        ('mark', 0, 'M5.2 3.4 L9 3.4 A1.6 1.6 0 0 1 10.6 5 L10.6 9 A1.6 1.6 0 0 1 9 10.6 L5 10.6 '
                    'A1.6 1.6 0 0 1 3.4 9 L3.4 5 A1.6 1.6 0 0 1 5 3.4 Z'),
        ('ink', 1.9, 'M15 3.9 L19 3.9 A1.1 1.1 0 0 1 20.1 5 L20.1 9 A1.1 1.1 0 0 1 19 10.1 L15 10.1 '
                     'A1.1 1.1 0 0 1 13.9 9 L13.9 5 A1.1 1.1 0 0 1 15 3.9 Z'),
        ('ink', 1.9, 'M5 13.9 L9 13.9 A1.1 1.1 0 0 1 10.1 15 L10.1 19 A1.1 1.1 0 0 1 9 20.1 L5 20.1 '
                     'A1.1 1.1 0 0 1 3.9 19 L3.9 15 A1.1 1.1 0 0 1 5 13.9 Z'),
        ('ink', 1.9, 'M15 13.9 L19 13.9 A1.1 1.1 0 0 1 20.1 15 L20.1 19 A1.1 1.1 0 0 1 19 20.1 L15 20.1 '
                     'A1.1 1.1 0 0 1 13.9 19 L13.9 15 A1.1 1.1 0 0 1 15 13.9 Z'),
    ],
    'tagged': [
        ('ink', STROKE, 'M3.4 8 L3.4 5.6 A2.2 2.2 0 0 1 5.6 3.4 L8 3.4 M16 3.4 L18.4 3.4 A2.2 2.2 0 0 1 20.6 5.6 L20.6 8 '
                        'M20.6 16 L20.6 18.4 A2.2 2.2 0 0 1 18.4 20.6 L16 20.6 M8 20.6 L5.6 20.6 A2.2 2.2 0 0 1 3.4 18.4 L3.4 16'),
        ('mark', 0, circle(12, 9.6, 2.5)),
        ('mark', 0, 'M7.6 17 A4.4 3.9 0 0 1 16.4 17 Z'),
    ],
    'orbit': [
        ('ink', STROKE, 'M20.5 9.72 A8.8 8.8 0 1 1 14.28 3.5'),
        ('mark', 0, circle(18.3, 5.7, 2.2)),
        ('mark', 0, 'M9.9 8.7 L15.3 12 L9.9 15.3 Z'),
        ('mark', 1.6, 'M9.9 8.7 L15.3 12 L9.9 15.3 Z'),
    ],
    'bell': [
        ('mark', 0, 'M8.9 18.4 L15.1 18.4 A3.1 3.3 0 0 1 8.9 18.4 Z'),
        ('ink', 0, circle(12, 3.3, 1.7)),
        ('ink', STROKE, 'M3.9 17.6 C6 15.4 6.3 13.6 6.3 10.2 A5.7 5.7 0 0 1 17.7 10.2 '
                        'C17.7 13.6 18 15.4 20.1 17.6 Z'),
    ],
    'person': [
        ('inside', 0, circle(12, 7.3, 4.2)),
        ('ink', STROKE, circle(12, 7.3, 4.2)),
        ('ink', STROKE, 'M3.9 20.4 C3.9 16.2 7.5 13.2 12 13.2 C16.5 13.2 20.1 16.2 20.1 20.4 Z'),
    ],
    'chat': [
        ('ink', STROKE, BUBBLE),
        ('mark', 0, ' '.join(circle(x, 10.5, 1.3) for x in (8, 12, 16))),
    ],
    'heart': [('inside', 0, HEART), ('ink', STROKE, HEART)],
    'comment': [
        ('ink', STROKE, BUBBLE),
        ('mark', 2, 'M8.2 8.9 L15.8 8.9 M8.2 12.4 L13.2 12.4'),
    ],
    'share': [
        ('inside', 0, ARROW),
        ('ink', STROKE, ARROW),
        ('ink', STROKE, 'M3.6 19.8 C3.9 13.6 7.6 9.6 13.4 9.6'),
    ],
    'bookmark': [('inside', 0, BOOKMARK), ('ink', STROKE, BOOKMARK)],
    'bag': [
        ('ink', STROKE, HANDLE),
        ('ink', STROKE, BAG),
        ('mark', 0, circle(15.7, 12.3, 1.4)),
    ],
    'music': [
        ('inside', 0, circle(6, 17.8, 2.6) + ' ' + circle(17, 15.7, 2.6)),
        ('ink', STROKE, circle(6, 17.8, 2.6)),
        ('ink', STROKE, circle(17, 15.7, 2.6)),
        ('ink', STROKE, 'M8.6 17.8 L8.6 6.6 L19.6 3.6 L19.6 15.7'),
    ],
    # Create, stories and the cart.
    'photo': [
        ('mark', 0, circle(8.7, 8.9, 1.6)),
        ('ink', 2, 'M4.2 17.8 L9.4 13 L12.7 16 L15.6 13.4 L20 17.4'),
        ('ink', STROKE, FRAME),
    ],
    'camera': [
        ('inside', 0, circle(12, 13.2, 3.2)),
        ('ink', STROKE, 'M5.4 7.2 L7.7 7.2 L9.3 4.6 L14.7 4.6 L16.3 7.2 L18.6 7.2 A2 2 0 0 1 20.6 9.2 '
                        'L20.6 17.6 A2 2 0 0 1 18.6 19.6 L5.4 19.6 A2 2 0 0 1 3.4 17.6 L3.4 9.2 '
                        'A2 2 0 0 1 5.4 7.2 Z'),
        ('ink', 2, circle(12, 13.2, 3.2)),
    ],
    'record': [
        ('inside', 0, 'M15.3 12 L20.8 7.6 L20.8 16.4 Z'),
        ('ink', STROKE, 'M15.3 12 L20.8 7.6 L20.8 16.4 Z'),
        ('ink', STROKE, 'M5.6 6 L12.9 6 A2.4 2.4 0 0 1 15.3 8.4 L15.3 15.6 A2.4 2.4 0 0 1 12.9 18 '
                        'L5.6 18 A2.4 2.4 0 0 1 3.2 15.6 L3.2 8.4 A2.4 2.4 0 0 1 5.6 6 Z'),
    ],
    'tag': [
        ('ink', STROKE, 'M12.6 3.5 L18.9 3.5 A1.6 1.6 0 0 1 20.5 5.1 L20.5 11.4 L11.7 20.2 '
                        'A1.6 1.6 0 0 1 9.4 20.2 L3.8 14.6 A1.6 1.6 0 0 1 3.8 12.3 Z'),
        ('mark', 0, circle(15.8, 8.2, 1.6)),
    ],
    'story': [
        ('ink', STROKE, circle(12, 12, 8.6)),
        ('mark', STROKE, 'M12 8.4 L12 15.6 M8.4 12 L15.6 12'),
    ],
    'eye': [
        ('ink', STROKE, 'M2.6 12 C5 7.6 8.2 5.6 12 5.6 C15.8 5.6 19 7.6 21.4 12 '
                        'C19 16.4 15.8 18.4 12 18.4 C8.2 18.4 5 16.4 2.6 12 Z'),
        ('mark', 0, circle(12, 12, 2.8)),
    ],
    'people': [
        ('inside', 0, circle(9, 8, 3.3)),
        ('ink', STROKE, circle(9, 8, 3.3)),
        ('ink', STROKE, 'M2.9 19.6 C2.9 16 5.5 13.7 9 13.7 C12.5 13.7 15.1 16 15.1 19.6 Z'),
        ('ink', STROKE, 'M15.2 4.8 A3.4 3.4 0 0 1 15.2 11.2 M17.9 14.3 C19.9 15.2 21.1 17.1 21.1 19.6'),
    ],
    'bin': [
        ('mark', 2, 'M10.1 11 L10.1 16.4 M13.9 11 L13.9 16.4'),
        ('ink', STROKE, 'M3.8 6.7 L20.2 6.7 M9 6.4 L9 4.6 A1.2 1.2 0 0 1 10.2 3.4 L13.8 3.4 '
                        'A1.2 1.2 0 0 1 15 4.6 L15 6.4'),
        ('ink', STROKE, 'M5.7 6.8 L6.6 18.9 A1.7 1.7 0 0 0 8.3 20.5 L15.7 20.5 '
                        'A1.7 1.7 0 0 0 17.4 18.9 L18.3 6.8'),
    ],
    'bagged': [
        ('ink', STROKE, HANDLE),
        ('ink', STROKE, BAG),
        ('mark', STROKE, 'M8.7 14.3 L11.1 16.6 L15.4 12.1'),
    ],
    # MarzNet Studio.
    'crop': [
        ('ink', STROKE, 'M6.6 2.8 L6.6 17.4 L21.2 17.4 M2.8 6.6 L17.4 6.6 L17.4 21.2'),
        ('mark', 0, circle(12, 12, 1.6)),
    ],
    'adjust': [
        ('ink', STROKE, 'M6 3.6 L6 20.4 M12 3.6 L12 20.4 M18 3.6 L18 20.4'),
        ('mark', 0, circle(6, 14.8, 2.6) + ' ' + circle(12, 8.2, 2.6) + ' ' + circle(18, 15.4, 2.6)),
    ],
    'filter': [
        ('mark', 0, circle(12, 12.9, 1.7)),
        ('ink', 2, circle(12, 8.7, 5.2)),
        ('ink', 2, circle(8.4, 15.1, 5.2)),
        ('ink', 2, circle(15.6, 15.1, 5.2)),
    ],
    'text': [
        ('ink', STROKE, 'M4.6 7 L4.6 4.4 L19.4 4.4 L19.4 7 M12 4.4 L12 19.6'),
        ('mark', STROKE, 'M8.8 19.8 L15.2 19.8'),
    ],
    'draw': [
        ('ink', STROKE, 'M3.9 18.6 L5 14.2 L15.2 4 L18.8 7.6 L8.6 17.8 Z'),
        ('mark', STROKE, 'M12.6 20.4 L20 20.4'),
    ],
    'sticker': [
        ('ink', STROKE, circle(12, 12, 8.6)),
        ('mark', 0, circle(9, 9.8, 1.35) + ' ' + circle(15, 9.8, 1.35)),
        ('mark', 2, 'M8.2 14.2 A4.6 4.6 0 0 0 15.8 14.2'),
    ],
    'undo': [
        ('ink', STROKE, 'M4.6 9 L14.4 9 A5.3 5.3 0 0 1 14.4 19.6 L9 19.6'),
        ('mark', STROKE, 'M8.6 4.6 L4.2 9 L8.6 13.4'),
    ],
    'redo': [
        ('ink', STROKE, 'M19.4 9 L9.6 9 A5.3 5.3 0 0 0 9.6 19.6 L15 19.6'),
        ('mark', STROKE, 'M15.4 4.6 L19.8 9 L15.4 13.4'),
    ],
    'compare': [
        ('mark', 0, 'M12 7.4 A4.6 4.6 0 0 1 12 16.6 Z'),
        ('ink', STROKE, FRAME),
        ('ink', STROKE, 'M12 3.4 L12 20.6'),
    ],
    'rotate': [
        ('ink', STROKE, 'M19.7 12.4 A7.7 7.7 0 1 1 16.6 6.2'),
        ('mark', STROKE, 'M17.2 2.6 L17 6.6 L13 6.6'),
    ],
    'flip': [
        ('ink', STROKE, 'M9.2 5 L9.2 19 L3.6 19 Z'),
        ('mark', 0, 'M14.8 5 L14.8 19 L20.4 19 Z'),
        ('mark', STROKE, 'M14.8 5 L14.8 19 L20.4 19 Z'),
    ],
    'close': [('ink', 2.6, 'M5.8 5.8 L18.2 18.2 M18.2 5.8 L5.8 18.2')],
    'sound': [
        ('ink', STROKE, SPEAKER),
        ('mark', STROKE, 'M15.6 9.2 A4.2 4.2 0 0 1 15.6 14.8 M18.2 6.2 A8.2 8.2 0 0 1 18.2 17.8'),
    ],
    'muted': [
        ('ink', STROKE, SPEAKER),
        ('mark', STROKE, 'M15.9 9.7 L20.5 14.3 M20.5 9.7 L15.9 14.3'),
    ],
}


def interface_svg(parts, ink=INK):
    lines = []
    for what, width, path in parts:
        colour = ink if what == 'ink' else CORAL
        look = (f'fill="none" stroke="{colour}" stroke-width="{width:g}" stroke-linecap="round" stroke-linejoin="round"'
                if width else f'fill="{colour}"')
        lines.append(f'  <path {look} d="{path}"/>')
    return ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">\n' + '\n'.join(lines) + '\n</svg>\n')


# --- Wordmark, with the arrow-shaped Z ------------------------------------
def outline(text):
    """Writes out H and V as L, so the app only has to read M, L, C and Z."""
    out, x, y = [], 0, 0
    for step, numbers in re.findall(r'([MLHVCZ])([^MLHVCZ]*)', text):
        n = [float(v) for v in numbers.split()]
        if step == 'H':
            step, n = 'L', [n[0], y]
        elif step == 'V':
            step, n = 'L', [x, n[0]]
        if n:
            x, y = n[-2:]
        out.append(step + ' '.join(f'{v:g}' for v in n))
    return ' '.join(out)


WORDMARK_BOX = (0, 0, 1880, 346)
LETTERS = outline(
    # M
    'M0 5 H100 L187 148 L274 5 H374 V346 H278 V172 L207 290 H168 L96 172 V346 H0 Z '
    # a, and the hole in it
    'M549 346 V332 C533 344 514 349 491 349 C436 349 398 316 398 263 C398 211 438 179 495 179 '
    'C517 179 534 181 549 186 V172 C549 155 537 145 516 145 C495 145 479 154 469 167 L417 145 V117 '
    'C439 92 476 78 522 78 C592 78 633 112 633 174 V346 Z '
    'M549 238 V272 C540 280 527 284 513 284 C492 284 479 275 479 260 C479 245 493 235 514 235 '
    'C527 235 539 236 549 238 Z '
    # r
    'M665 82 H750 V103 C765 88 785 79 809 79 C823 79 835 81 846 86 L834 163 C822 156 810 153 798 153 '
    'C768 153 750 171 750 205 V346 H665 Z '
    # N
    'M1139 5 H1227 L1330 180 V5 H1420 V346 H1327 L1227 181 V346 H1139 Z '
    # e, and the hole in it
    'M1696 238 H1531 C1536 266 1554 281 1580 281 C1599 281 1614 273 1627 256 L1684 293 '
    'C1661 329 1624 349 1576 349 C1500 349 1446 293 1446 214 C1446 135 1499 78 1573 78 '
    'C1645 78 1697 131 1697 206 C1697 217 1697 228 1696 238 Z '
    'M1531 186 H1616 C1611 160 1596 146 1574 146 C1552 146 1537 160 1531 186 Z '
    # t
    'M1736 30 L1825 21 V82 H1876 V155 H1825 V236 C1825 263 1838 276 1865 276 H1876 V346 H1835 '
    'C1773 346 1736 310 1736 248 V155 H1708 V82 H1736 Z')
ARROWS = outline(
    'M872 82 H1022 C1016 74 1012 67 1011 59 C1010 51 1015 44 1022 41 L1111 100 C1120 106 1120 118 1113 124 '
    'L927 278 H1091 V346 H887 C891 354 895 361 896 369 C897 376 891 384 883 386 L797 326 '
    'C789 320 789 309 796 303 L981 148 H872 Z')


def logo_svg(ink, stacked):
    word = f'<path fill-rule="evenodd" fill="{ink}" d="{LETTERS}"/><path fill="{CORAL}" d="{ARROWS}"/>'
    if not stacked:
        return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1880 390">{word}</svg>\n'
    art = planet(CORAL, CRATER).replace('translate(512 512) scale(1)', 'translate(940 700) scale(1.75)')
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1880 1900">{art}'
            f'<g transform="translate(0 1500)">{word}</g></svg>\n')


# --- App icon, on a 1024 x 1024 grid --------------------------------------
# The craters spell a Z: three, two on the diagonal, three. Each is (x, y, r).
DOTS = [(-190, -200, 64), (0, -200, 64), (190, -200, 64), (62, -62, 56),
        (-62, 62, 56), (-190, 200, 64), (0, 200, 64), (190, 200, 64)]


def planet(body, dots, scale=1.0):
    shapes = [f'<circle r="400" fill="{body}"/>'] if body else []
    shapes += [f'<circle cx="{x}" cy="{y}" r="{r}" fill="{dots}"/>' for x, y, r in DOTS]
    return f'<g transform="translate(512 512) scale({scale:g})">' + ''.join(shapes) + '</g>'


def tile(background, art, radius=0):
    behind = f'<rect width="1024" height="1024" rx="{radius}" fill="{background}"/>' if background else ''
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">{behind}{art}</svg>\n'


APP = {
    'dark': (OBSIDIAN, planet(CORAL, CRATER)),
    'light': (WARM, planet(CORAL, CRATER)),
    'minimal': (CORAL, planet(None, CRATER, 1.1)),
    'monochrome': (WARM, planet('#000000', WARM)),
}


def png(svg, target, size, opaque=False, height=None):
    target.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(['rsvg-convert', '-w', str(size), '-h', str(height or size), '-o', str(target)],
                   input=svg.encode(), check=True)
    if opaque:  # The App Store refuses an icon with transparency.
        subprocess.run(['convert', str(target), '-alpha', 'off', '-strip', str(target)], check=True)


def android_path(path, colour):
    return f'    <path android:fillColor="{colour}" android:pathData="{path}"/>'


def android_vector(parts):
    """Android masks the icon and may move it, so the planet stays in the middle two thirds."""
    return ('<?xml version="1.0" encoding="utf-8"?>\n'
            '<!-- Made by brand/make_icons.py -->\n'
            '<vector xmlns:android="http://schemas.android.com/apk/res/android"\n'
            '    android:width="108dp" android:height="108dp"\n'
            '    android:viewportWidth="1024" android:viewportHeight="1024">\n'
            '  <group android:translateX="512" android:translateY="512" android:scaleX="0.72" android:scaleY="0.72">\n'
            + '\n'.join(parts) + '\n  </group>\n</vector>\n')


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


def main():
    out = ROOT / 'brand'
    for name, parts in ICONS.items():
        write(out / 'svg' / 'interface' / f'{name}.svg', interface_svg(parts))
        write(out / 'svg' / 'interface-on-dark' / f'{name}.svg', interface_svg(parts, WARM))
        png(interface_svg(parts), out / 'png' / 'interface' / f'{name}.png', 192)
        png(interface_svg(parts, WARM), out / 'png' / 'interface-on-dark' / f'{name}.png', 192)
    for name, (background, art) in APP.items():
        write(out / 'svg' / 'app-icon' / f'{name}.svg', tile(background, art))
        png(tile(background, art), out / 'png' / 'app-icon' / f'{name}-1024.png', 1024, opaque=True)

    for name, ink in {'on-light': INK, 'on-dark': '#FFFFFF'}.items():
        for shape, stacked in {'wordmark': False, 'logo': True}.items():
            svg = logo_svg(ink, stacked)
            write(out / 'svg' / 'logo' / f'{shape}-{name}.svg', svg)
            png(svg, out / 'png' / 'logo' / f'{shape}-{name}.png', 1880, height=1900 if stacked else 390)

    background, art = APP['dark']
    dark = tile(background, art)

    ios = ROOT / 'ios/Runner/Assets.xcassets/AppIcon.appiconset'
    for file in ios.glob('Icon-App-*.png'):
        points, times = file.stem.removeprefix('Icon-App-').split('@')
        png(dark, file, round(float(points.split('x')[0]) * int(times[0])), opaque=True)

    res = ROOT / 'android/app/src/main/res'
    rounded = tile(background, art, radius=230)
    for density, size in {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192}.items():
        png(rounded, res / f'mipmap-{density}' / 'ic_launcher.png', size)
    dots = ' '.join(circle(x, y, r) for x, y, r in DOTS)
    write(res / 'drawable' / 'ic_launcher_foreground.xml', android_vector([
        android_path(circle(0, 0, 400), CORAL), android_path(dots, CRATER)]))
    # Android tints this one, so the craters are holes.
    write(res / 'drawable' / 'ic_launcher_monochrome.xml', android_vector([
        '    <path android:fillColor="#000000" android:fillType="evenOdd"\n'
        f'        android:pathData="{circle(0, 0, 400)} {dots}"/>']))
    write(res / 'values' / 'ic_launcher_background.xml',
          '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
          f'    <color name="ic_launcher_background">{OBSIDIAN}</color>\n</resources>\n')
    write(res / 'mipmap-anydpi-v26' / 'ic_launcher.xml',
          '<?xml version="1.0" encoding="utf-8"?>\n'
          '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
          '    <background android:drawable="@color/ic_launcher_background"/>\n'
          '    <foreground android:drawable="@drawable/ic_launcher_foreground"/>\n'
          '    <monochrome android:drawable="@drawable/ic_launcher_monochrome"/>\n'
          '</adaptive-icon>\n')

    web = ROOT / 'web'
    inset = tile(OBSIDIAN, planet(CORAL, CRATER, 0.9))
    for size in (192, 512):
        png(rounded, web / 'icons' / f'Icon-{size}.png', size)
        png(inset, web / 'icons' / f'Icon-maskable-{size}.png', size)
    png(rounded, web / 'favicon.png', 64)

    lines = ["// Made by brand/make_icons.py. Change the shapes there, not here.",
             "part of 'marz_icon.dart';", '',
             'const _parts = <MarzIcons, List<_Part>>{']
    for name, parts in ICONS.items():
        lines.append(f'  MarzIcons.{name}: [')
        for what, width, path in parts:
            lines += ['    _Part(', f'      _Role.{what},', f'      {width:g},', f"      '{path}',", '    ),']
        lines.append('  ],')
    lines += ['};', '',
              '/// The wordmark, 1880 wide and 390 high.',
              f"const _letters =\n    '{LETTERS}';", '',
              f"const _arrows =\n    '{ARROWS}';", '',
              "/// The planet's craters, for a planet 800 across: x, y and radius.",
              'const _craters = [',
              *[f'  ({x:.1f}, {y:.1f}, {r:.1f}),' for x, y, r in DOTS], '];', '']
    write(ROOT / 'lib/widgets/marz_icon_paths.dart', '\n'.join(lines))


if __name__ == '__main__':
    main()
