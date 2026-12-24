"""Build fonts/KOAssistantMarks-Regular.ttf: the marks beside an action's name
(ActionService.MARKS), each crossed out, one glyph per mark at a private code
point. koassistant/ui/mark_font.lua says how the plugin uses it.

    python scripts/build_marks_font.py            # from the repository's root

Reads the emoji font the plugin ships (Noto Emoji, SIL Open Font License 1.1,
fonts/OFL.txt; it reserves no font name) and writes a font of these glyphs
alone, under the same licence and a name of its own. Needs fontTools and
skia-pathops (pip install fonttools skia-pathops), at build time only: the
result is committed, and readers never run this. The same input gives the same
file, byte for byte.

A new mark: add its line to MARKS here and to MarkFont.CROSSED in
koassistant/ui/mark_font.lua, run this, commit all three
(tests/unit/test_mark_font.lua holds them together).
"""
import math
import os

from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.subset import Options, Subsetter
from fontTools.ttLib import TTFont, newTable
from fontTools.ttLib.tables._c_m_a_p import CmapSubtable
from pathops import Path, PathOp, op

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE = os.path.join(ROOT, "fonts", "NotoEmoji-Regular.ttf")
OUT = os.path.join(ROOT, "fonts", "KOAssistantMarks-Regular.ttf")

# (the mark's name in ActionService.MARKS, its emoji, the crossed copy's code
# point). Plane 16 is private use to its end, and neither the fonts KOReader
# ships nor Nerd Fonts (plane 15) put anything there.
MARKS = [
    ("book_text", 0x1F4C4, 0x10E001),
    ("book_search", 0x1F50D, 0x10E002),
    ("highlights", 0x1F516, 0x10E003),
    ("notes", 0x1F4DD, 0x10E004),
    ("notebook", 0x1F4D3, 0x10E005),
    ("library", 0x1F4DA, 0x10E006),
    ("habits", 0x1F4CA, 0x10E007),
    ("web", 0x1F310, 0x10E008),
    ("quick", 0x26A1, 0x10E009),
]

# The look: the mark at full size, a bar from its lower left to its upper
# right, and the mark's own lines cut away beside the bar, so that the bar
# stands free at button size. In parts of the mark's larger side.
BAR = 0.095
GAP = 0.13
OVERSHOOT = 1.04
# The other way, from the upper left to the lower right, for a mark whose own
# strokes rise with the bar: beside them it would be one stroke more. (The
# magnifying glass is why the bar rises: its handle falls to the right, and a
# bar along the handle took it away.)
FALLING = {"quick"}

# The box for a character that no font has. KOReader draws it from the LAST of
# its fallback fonts, which is this one from the moment it is registered: a
# plain box with the room and the place of the box of the font that is last in
# KOReader's own list (FreeSerif's advance and extent), so that no text of
# KOReader's changes its width. In parts of an em: advance, left, right,
# bottom, top, the line's thickness.
NOTDEF = (0.600, 0.034, 0.566, -0.071, 0.750, 0.034)

FAMILY = "KOAssistant Marks"


def bar(cx, cy, length, thick, falling):
    """A straight bar through (cx, cy) at 45 degrees, rising to the right (or falling)."""
    a = math.radians(-45 if falling else 45)
    ux, uy = math.cos(a), math.sin(a)          # along the bar
    vx, vy = -uy, ux                            # across it
    h, t = length / 2.0, thick / 2.0
    path = Path()
    pen = path.getPen()
    pen.moveTo((cx - ux * h - vx * t, cy - uy * h - vy * t))
    pen.lineTo((cx + ux * h - vx * t, cy + uy * h - vy * t))
    pen.lineTo((cx + ux * h + vx * t, cy + uy * h + vy * t))
    pen.lineTo((cx - ux * h + vx * t, cy - uy * h + vy * t))
    pen.closePath()
    return path


def crossed_out(glyph_set, name, box, falling):
    x_min, y_min, x_max, y_max = box
    cx, cy = (x_min + x_max) / 2.0, (y_min + y_max) / 2.0
    w, h = x_max - x_min, y_max - y_min
    size, length = max(w, h), math.hypot(w, h) * OVERSHOOT
    whole = Path()
    glyph_set[name].draw(whole.getPen(glyphSet=glyph_set))
    result = op(whole, bar(cx, cy, length, size * (BAR + GAP), falling), PathOp.DIFFERENCE, clockwise=True)
    result = op(result, bar(cx, cy, length, size * BAR, falling), PathOp.UNION, clockwise=True)
    pen = TTGlyphPen(None)
    result.draw(pen)
    return pen.glyph()


def missing_box(upm):
    advance, left, right, bottom, top, line = (round(v * upm) for v in NOTDEF)
    pen = TTGlyphPen(None)
    # (the outer edge clockwise, the inner one the other way: a hole)
    for ring in (
        ((left, bottom), (left, top), (right, top), (right, bottom)),
        ((left + line, bottom + line), (right - line, bottom + line), (right - line, top - line), (left + line, top - line)),
    ):
        pen.moveTo(ring[0])
        for point in ring[1:]:
            pen.lineTo(point)
        pen.closePath()
    return pen.glyph(), advance


def main():
    font = TTFont(SOURCE, recalcTimestamp=False)
    names = {mark: font.getBestCmap()[emoji] for mark, emoji, _to in MARKS}

    options = Options()
    options.layout_features = []
    options.drop_tables += ["GSUB", "GPOS", "GDEF", "STAT"]
    options.name_IDs = ["*"]
    options.notdef_outline = True
    options.glyph_names = False
    subsetter = Subsetter(options)
    subsetter.populate(unicodes=[emoji for _mark, emoji, _to in MARKS])
    subsetter.subset(font)

    glyf, glyph_set = font["glyf"], font.getGlyphSet()
    made = {}
    for mark, _emoji, _to in MARKS:
        g = glyf[names[mark]]
        made[mark] = crossed_out(glyph_set, names[mark], (g.xMin, g.yMin, g.xMax, g.yMax), mark in FALLING)
    for mark, glyph in made.items():
        glyf[names[mark]] = glyph
        glyph.recalcBounds(glyf)
        # (the advance stays the emoji's own, so a crossed mark takes its room)
        advance, _lsb = font["hmtx"][names[mark]]
        font["hmtx"][names[mark]] = (advance, glyph.xMin)
    box, advance = missing_box(font["head"].unitsPerEm)
    glyf[".notdef"] = box
    box.recalcBounds(glyf)
    font["hmtx"][".notdef"] = (advance, box.xMin)

    # the crossed copies' code points alone: a mark itself is never drawn from here
    table = CmapSubtable.newSubtable(12)
    table.platformID, table.platEncID, table.language = 3, 10, 0
    table.cmap = {to: names[mark] for mark, _emoji, to in MARKS}
    font["cmap"] = newTable("cmap")
    font["cmap"].tableVersion = 0
    font["cmap"].tables = [table]

    name = font["name"]
    name.names = [n for n in name.names if n.nameID in (0, 13, 14)]
    for name_id, text in (
        (1, FAMILY),
        (2, "Regular"),
        (3, FAMILY + " Regular"),
        (4, FAMILY),
        (6, "KOAssistantMarks-Regular"),
        (10, "Marks of Noto Emoji, each crossed out (scripts/build_marks_font.py)"),
        (13, "Licensed under the SIL Open Font License, Version 1.1"),
    ):
        name.setName(text, name_id, 3, 1, 0x409)

    font.save(OUT, reorderTables=True)
    print("wrote %s: %d marks, %d bytes" % (os.path.relpath(OUT, ROOT), len(MARKS), os.path.getsize(OUT)))


if __name__ == "__main__":
    main()
