#!/usr/bin/env python3
# Makes DinoGame.js and the pictures in dino/: Chromium's dino game, taken from the offline error
# page inside a Chromium resource pack already on this computer (linux-wallpaperengine's bundled
# Chromium by default), put between awl's stand-in page (dino/page.js) and its starter
# (dino/start.js). The sprite sheet is recolored to awl's text colors: dark grey becomes the text
# color, the white outlines become clear, light grey becomes faint.
#   python3 tools/dino.py [resources.pak]
# Chromium's code and pictures are under its BSD license: dino/LICENSE.
import base64
import gzip
import io
import os
import re
import struct
import sys

from PIL import Image

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PACKS = ['/opt/linux-wallpaperengine/resources.pak', '/usr/lib/claude-desktop/resources.pak']
INKS = ['f4f2fa', '15131f']  # Theme.text on dark glass and on light glass


def entries(path):
    d = open(path, 'rb').read()
    version = struct.unpack('<I', d[:4])[0]
    if version == 5:
        _, n, _ = struct.unpack('<IHH', d[4:12])
        start = 12
    elif version == 4:
        n, _ = struct.unpack('<IB', d[4:9])
        start = 9
    else:
        return
    table = [struct.unpack('<HI', d[start + 6 * i:start + 6 * i + 6]) for i in range(n + 1)]
    for i in range(n):
        blob = d[table[i][1]:table[i + 1][1]]
        if blob[:2] == b'\x1f\x8b':
            try:
                blob = gzip.decompress(blob)
            except OSError:
                continue
        yield blob


def find_page(paths):
    for path in paths:
        if not os.path.exists(path):
            continue
        for blob in entries(path):
            if b'offline-resources-2x' in blob and b'function Runner(' in blob:
                return path, blob.decode('utf-8')
    sys.exit('No Chromium resource pack with the offline page found in: ' + ', '.join(paths))


def game_code(page):
    # From the license line above the first shared constant to the end of the line that defines
    # Runner (the last part of the game; what follows is the error page's own script)
    first = page.index('const HIDDEN_CLASS')
    begin = page.rindex('// Copyright', 0, first)
    runner = page.index('function Runner(')
    end = page.index('\n', runner)
    code = page[begin:end + 1]
    for name in ('class DistanceMeter', 'class Trex', 'class Horizon', 'Runner.prototype', 'spriteDefinitionByType'):
        if name not in code:
            sys.exit('The game in this pack is laid out differently: ' + name + ' is missing')
    return code


def no_fields(code):
    """Qt's JavaScript doesn't know class fields (`name;` or `name=value;` among a class's methods):
    each is set at the start of its class's constructor instead, which comes to the same."""
    field_run = re.compile(r'\}((?:[A-Za-z_$][\w$]*(?:=[^;{}()]*)?;)+)(?=(?:static |get |set )?[A-Za-z_$][\w$]*\()')
    while True:
        m = field_run.search(code)
        if not m:
            return code
        owner = list(re.finditer(r'class ([A-Za-z_$][\w$]*)\{', code[:m.start()]))[-1]
        ctor = code.index('constructor(', owner.end())
        body = code.index('{', code.index(')', ctor)) + 1
        if body > m.start() or ' extends ' in owner.group(0):
            sys.exit('Class fields in ' + owner.group(1) + ' that this tool cannot move')
        sets = ''.join('this.' + (f if '=' in f else f + '=undefined') + ';' for f in m.group(1).rstrip(';').split(';'))
        code = code[:m.start() + 1] + code[m.end():]
        code = code[:body] + sets + code[body:]


def recolor(png, ink):
    im = Image.open(io.BytesIO(png)).convert('RGBA')
    r, g, b = (int(ink[i:i + 2], 16) for i in (0, 2, 4))
    out = Image.new('RGBA', im.size)
    src, dst = im.load(), out.load()
    for y in range(im.height):
        for x in range(im.width):
            pr, pg, pb, pa = src[x, y]
            lum = (pr + pg + pb) / 3
            # #535353 and darker: solid; white: clear; the greys between: faint
            t = 0 if lum >= 235 else min(1, (235 - lum) / (235 - 83)) ** 0.6
            dst[x, y] = (r, g, b, round(pa * t))
    buf = io.BytesIO()
    out.save(buf, 'PNG', optimize=True)
    return buf.getvalue()


def main():
    pack, page = find_page(sys.argv[1:] or PACKS)
    code = no_fields(game_code(page))
    head = open(os.path.join(HERE, 'dino', 'page.js')).read()
    tail = open(os.path.join(HERE, 'dino', 'start.js')).read()
    with open(os.path.join(HERE, 'DinoGame.js'), 'w') as out:
        out.write('// Made by tools/dino.py from ' + pack + ': change dino/page.js, dino/start.js or that, not this.\n')
        out.write("// Chromium's dino game (its offline page), under Chromium's BSD license: see dino/LICENSE.\n")
        out.write(head + code + tail)
    sheet = re.search(r'id="offline-resources-2x" src="data:image/png;base64,([^"]+)"', page)
    png = base64.b64decode(sheet.group(1))
    for ink in INKS:
        with open(os.path.join(HERE, 'dino', 'ink-' + ink + '.png'), 'wb') as f:
            f.write(recolor(png, ink))
    print('from', pack + ':', len(code), 'characters of game,', Image.open(io.BytesIO(png)).size, 'sprite sheet')


main()
