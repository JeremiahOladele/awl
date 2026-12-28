#!/usr/bin/env python3
# Makes Glyphs.js: the solid icons (Icon { solid: true }), in the style of the Wi-Fi fan: one clean
# filled shape with soft corners, details cut out of it rather than drawn on. Each is built from
# simple shapes with Qt's own path maths and written out as an SVG path on the 24x24 grid.
#   python3 tools/glyphs.py            writes Glyphs.js next to Icon.qml
#   python3 tools/glyphs.py sheet.png  also draws them all, big, to look at
import json
import math
import os
import sys

from PyQt6.QtCore import QPointF, QRectF, Qt
from PyQt6.QtGui import QColor, QGuiApplication, QImage, QPainter, QPainterPath, QPainterPathStroker


def poly(*pts):
    p = QPainterPath()
    p.moveTo(*pts[0])
    for q in pts[1:]:
        p.lineTo(*q)
    p.closeSubpath()
    return p


def circle(cx, cy, r):
    p = QPainterPath()
    p.addEllipse(QPointF(cx, cy), r, r)
    return p


def rrect(x, y, w, h, r):
    p = QPainterPath()
    p.addRoundedRect(QRectF(x, y, w, h), r, r)
    return p


def line(*pts):
    p = QPainterPath()
    p.moveTo(*pts[0])
    for q in pts[1:]:
        p.lineTo(*q)
    return p


def arc(cx, cy, r, a0, a1):
    """An open arc, angles in degrees clockwise from 3 o'clock (as on screen)."""
    p = QPainterPath()
    p.arcMoveTo(QRectF(cx - r, cy - r, 2 * r, 2 * r), -a0)
    p.arcTo(QRectF(cx - r, cy - r, 2 * r, 2 * r), -a0, -(a1 - a0))
    return p


def wedge(cx, cy, r, a0, a1):
    """A slice of a disc from its middle, angles as in arc()."""
    p = QPainterPath()
    p.moveTo(cx, cy)
    p.arcTo(QRectF(cx - r, cy - r, 2 * r, 2 * r), -a0, -(a1 - a0))
    p.lineTo(cx, cy)  # back explicitly: closing straight from the arc's end leaves a speck when rounded
    p.closeSubpath()
    return p


def thick(path, width):
    """The shape a line of this width with round ends makes along the path."""
    s = QPainterPathStroker()
    s.setWidth(width)
    s.setCapStyle(Qt.PenCapStyle.RoundCap)
    s.setJoinStyle(Qt.PenJoinStyle.RoundJoin)
    return s.createStroke(path).simplified()


def union(*ps):
    out = QPainterPath()
    for p in ps:
        out = out.united(p)
    return out.simplified()


def cut(p, *holes):
    for h in holes:
        p = p.subtracted(h)
    return p.simplified()


def grow(p, r):
    return p.united(thick(p, 2 * r)).simplified()


def shrink(p, r):
    return p.subtracted(thick(p, 2 * r)).simplified()


def soft(p, r):
    """Rounds the outer corners by r and the inner ones a little less."""
    p = grow(shrink(p, r), r)
    return shrink(grow(p, r * 0.6), r * 0.6)


def svg(p):
    out = []
    i = 0
    n = p.elementCount()
    f = lambda v: ('%.2f' % v).rstrip('0').rstrip('.')
    while i < n:
        e = p.elementAt(i)
        if e.type == QPainterPath.ElementType.MoveToElement:
            if out:
                out.append('Z')
            out.append('M%s %s' % (f(e.x), f(e.y)))
            i += 1
        elif e.type == QPainterPath.ElementType.LineToElement:
            out.append('L%s %s' % (f(e.x), f(e.y)))
            i += 1
        else:  # a curve: this point and the next two
            a, b = p.elementAt(i + 1), p.elementAt(i + 2)
            out.append('C%s %s %s %s %s %s' % (f(e.x), f(e.y), f(a.x), f(a.y), f(b.x), f(b.y)))
            i += 3
    out.append('Z')
    return ' '.join(out)


def glyphs():
    g = {}
    # ---- System ----
    g['wifi'] = soft(wedge(12, 20.5, 16.5, -135.01, -44.99), 1.0)  # a hair off the exact quarter: Qt's rounding leaves a nick there
    rune = line((8.3, 8.4), (15.4, 14.9), (12, 18.2), (12, 5.8), (15.4, 9.1), (8.3, 15.6))
    g['bluetooth'] = soft(cut(rrect(5.2, 1.8, 13.6, 20.4, 6.8), thick(rune, 2.0)), 0.5)
    g['plane'] = soft(union(
        rrect(10.4, 1.8, 3.2, 18, 1.6),
        poly((10.6, 8.8), (2.8, 13.4), (2.8, 15.8), (10.6, 13.6)),
        poly((13.4, 8.8), (21.2, 13.4), (21.2, 15.8), (13.4, 13.6)),
        poly((10.6, 17.2), (7.6, 19.6), (7.6, 21.4), (12, 20.2), (16.4, 21.4), (16.4, 19.6), (13.4, 17.2))), 0.7)
    phone = rrect(8.8, 14.4, 6.4, 8, 1.8)
    g['hotspot'] = soft(union(phone, cut(wedge(12, 18.4, 16.4, -135, -45), grow(phone, 1.3))), 0.8)
    g['antenna'] = soft(poly((3, 21), (21, 21), (21, 3)), 1.4)
    front = rrect(2.2, 4, 14, 10.4, 2.4)
    g['project'] = soft(front, 0.4)
    g['project~'] = soft(cut(rrect(7.8, 9.6, 14, 10.4, 2.4), grow(front, 1.4)), 0.4)
    cup = union(rrect(3.6, 8.6, 12.4, 11.6, 4.4), poly((3.6, 8.6), (16, 8.6), (16, 13), (3.6, 13)))
    handle = cut(circle(16, 13.2, 4.2), circle(16, 13.2, 2.1), poly((12, 4), (16, 4), (16, 22), (12, 22)))
    g['coffee'] = soft(union(cup, handle, rrect(3, 20.2, 15.6, 2.2, 1.1)), 0.6)
    pad = union(rrect(2, 7, 20, 9.6, 4.8), circle(6.4, 15.4, 3.6), circle(17.6, 15.4, 3.6))
    g['gamepad'] = soft(cut(pad, thick(line((5.2, 11.6), (9.6, 11.6)), 1.9), thick(line((7.4, 9.4), (7.4, 13.8)), 1.9),
                            circle(15.6, 10.6, 1.25), circle(18, 12.8, 1.25)), 0.5)
    dome = QPainterPath()
    dome.moveTo(5.4, 17)
    dome.lineTo(5.4, 11)
    dome.arcTo(QRectF(5.4, 4.4, 13.2, 13.2), 180, -180)
    dome.lineTo(18.6, 17)
    dome.lineTo(20.4, 18.8)
    dome.lineTo(3.6, 18.8)
    dome.closeSubpath()
    clapper = cut(circle(12, 18.6, 3), poly((8, 14), (16, 14), (16, 18.6), (8, 18.6)))
    g['bell'] = soft(union(dome, clapper, circle(12, 4, 1.6)), 0.7)
    capsule = rrect(8.6, 2.4, 6.8, 12, 3.4)
    g['mic'] = soft(union(capsule, thick(arc(12, 11, 6.4, 0, 180), 2.2), thick(line((12, 17.4), (12, 21.2)), 2.2),
                          thick(line((8.6, 21.2), (15.4, 21.2)), 2.2)), 0.3)
    g['ethernet'] = soft(union(rrect(8.4, 2.4, 7.2, 5.8, 1.6), rrect(2.4, 15.8, 7.2, 5.8, 1.6), rrect(14.4, 15.8, 7.2, 5.8, 1.6),
                               thick(line((12, 7), (12, 12), (6, 12), (6, 16.5)), 2.2), thick(line((12, 12), (18, 12), (18, 16.5)), 2.2)), 0.4)
    # ---- Dock ----
    house = union(poly((12, 2.6), (22, 11.4), (2, 11.4)), rrect(4.4, 9, 15.2, 12.4, 2.6))
    g['home'] = soft(cut(house, rrect(9.8, 14.6, 4.4, 9, 1.6)), 0.9)
    g['pin'] = soft(union(
        rrect(7.6, 2.4, 8.8, 2.8, 1.4),
        poly((9.4, 4.6), (14.6, 4.6), (14.6, 9.6), (18, 13.4), (18, 15.6), (6, 15.6), (6, 13.4), (9.4, 9.6)),
        thick(line((12, 15), (12, 21.2)), 2.2)), 0.6)
    pts = []
    for k in range(10):
        a = math.radians(-90 + k * 36)
        r = 9.6 if k % 2 == 0 else 4.4
        pts.append((12 + r * math.cos(a), 12.8 + r * math.sin(a)))
    g['star'] = soft(poly(*pts), 1.1)
    g['history'] = cut(circle(12, 12, 9.6), thick(line((12, 6.6), (12, 12.4), (15.8, 14.8)), 2.4))
    g['power'] = cut(circle(12, 12, 9.8), thick(arc(12, 12.8, 5.2, -50, 230), 2.4), thick(line((12, 4.6), (12, 11.2)), 2.4))
    # ---- Level icons' parts (VolumeIcon) ----
    g['speaker'] = soft(union(rrect(2.2, 8.6, 6, 6.8, 1.4), poly((5, 8.6), (11.4, 4), (11.4, 20), (5, 15.4))), 0.7)
    return g


def main():
    app = QGuiApplication(sys.argv[:1])
    g = glyphs()
    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    paths = {k: svg(v) for k, v in g.items() if not k.endswith('~')}
    faint = {k[:-1]: svg(v) for k, v in g.items() if k.endswith('~')}
    with open(os.path.join(here, 'Glyphs.js'), 'w') as out:
        out.write('.pragma library\n// Made by tools/glyphs.py: change that, not this.\n')
        out.write('// Solid icons on the 24x24 grid, drawn with the odd-even rule; `faint`: a part drawn see-through behind.\n')
        out.write('var paths = ' + json.dumps(paths, indent='\t') + ';\n')
        out.write('var faint = ' + json.dumps(faint, indent='\t') + ';\n')
    print('wrote', len(paths), 'glyphs,', sum(len(v) for v in paths.values()), 'characters')
    if len(sys.argv) > 1:
        names = [k for k in g if not k.endswith('~')]
        cell = 120
        img = QImage(cell * len(names), cell + 60, QImage.Format.Format_ARGB32)
        img.fill(QColor('#2a2738'))
        p = QPainter(img)
        p.setRenderHint(QPainter.RenderHint.Antialiasing)
        for i, k in enumerate(names):
            for big, size, y in ((True, 96, 12), (False, 20, cell + 20)):
                p.save()
                p.translate(i * cell + (cell - size) / 2, y)
                p.scale(size / 24, size / 24)
                path = g[k]
                path.setFillRule(Qt.FillRule.OddEvenFill)
                if k + '~' in g:
                    p.fillPath(g[k + '~'], QColor(244, 242, 250, 90))
                p.fillPath(path, QColor('#f4f2fa'))
                p.restore()
        p.end()
        img.save(sys.argv[1])


main()
