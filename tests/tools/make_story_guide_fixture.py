"""Writes the story guide fixture the unit test reads: tests/fixtures/story_guide/guide.json
(a story guide file in its plain JSON form, for the invented text in book.txt beside it) and
vectors.json (letters and fingerprints of a few short texts, other scripts among them).

Run from the repository root:  python3 tests/tools/make_story_guide_fixture.py

This is a second, independent reading of the file format's published description (the letter
rule, the two hashes, the packed lists), in Python, so that the numbers the Lua module is held
against were not made by the Lua module. Change book.txt or the guide below, run it again, and
commit what it wrote.

In book.txt a line that starts with "## " opens a chapter and is its title; the first chapter
is the edition's own pages and is not part of the story.

It also writes novel.txt and novel_guide.json: a longer invented text (made here, from a fixed
seed, so the file can be made again) and its guide, for the headless scenario
tests/scenarios/s18_story_guide.lua, which makes a book of it and reads that book page by page
in KOReader's own engine. Its first and last chapters are the edition's own pages.
"""
import base64
import json
import os
import unicodedata

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "fixtures", "story_guide")
M32 = 0xFFFFFFFF
WINDOW, SPOT = 60, 24
PA, PB = 0x01000193, 0x2C1B3C6D


def fold(text):
    """Letters and numbers, decomposed, lower case, no marks, the low 16 bits of each."""
    out = []
    for ch in text:
        if unicodedata.category(ch)[0] not in "LN":
            continue
        for part in unicodedata.normalize("NFKD", ch):
            for low in part.lower():
                if unicodedata.category(low)[0] in "LN":
                    out.append(ord(low) & 0xFFFF)
    return out


def mix(h):
    h ^= h >> 16
    h = (h * 0x85EBCA6B) & M32
    h ^= h >> 13
    h = (h * 0xC2B2AE35) & M32
    return h ^ (h >> 16)


def window_hash(letters):
    a = b = 0
    for l in letters:
        a = (a * PA + mix((l + 0x9E3779B9) & M32)) & M32
        b = (b * PB + mix((l + 0x7F4A7C15) & M32)) & M32
    return mix(a) * 65536 + (mix(b) & 0xFFFF)


def spot_hash(letters):
    h = 0x811C9DC5
    for l in letters:
        h = ((h ^ l) * 0x01000193) & M32
    return mix(h) & 0xFFFFFF


def varint(n):
    out = bytearray()
    while n >= 128:
        out.append((n & 0x7F) | 0x80)
        n >>= 7
    out.append(n)
    return bytes(out)


def main():
    raw = open(os.path.join(OUT, "book.txt"), encoding="utf-8").read()
    # chapters: (title, text with its title line)
    chapters, current = [], None
    for line in raw.splitlines(keepends=True):
        if line.startswith("## "):
            current = [line[3:].strip(), ""]
            chapters.append(current)
        if current is not None:
            current[1] += line
    text = "".join(c[1] for c in chapters)
    letters = fold(text)
    bounds, at = [], 0
    for title, body in chapters:
        n = len(fold(body))
        bounds.append((title, at, at + n))
        at += n
    assert at == len(letters)

    def before(needle, chapter):
        """Letters before the first use of `needle` in chapter number `chapter` (1 = the edition's pages)."""
        offset = sum(len(c[1]) for c in chapters[:chapter - 1])
        found = text.index(needle, offset)
        assert found < offset + len(chapters[chapter - 1][1]), needle
        return len(fold(text[:found]))

    # every place the guide points at, in reading order
    places = {
        "mara": before("Mara", 2), "oslet": before("Oslet", 2), "ferryman": before("the ferryman", 2),
        "mara_venn": before("Mara Venn", 2), "end1": bounds[1][2],
        "watch": before("Harbour Watch", 3), "dorn": before("Captain Ilse Dorn", 3),
        "lantern": before("brass lantern", 3), "end2": bounds[2][2],
        "teodor": before("Teodor Brask", 4), "end3": bounds[3][2],
        "grey": before("Greywater", 5), "flood": before("the flood", 5), "end4": bounds[4][2],
    }
    ordered = sorted(places.items(), key=lambda kv: kv[1])
    spot_of = {name: i for i, (name, _pos) in enumerate(ordered)}
    packed, last = bytearray(), 0
    for name, pos in ordered:
        is_end = name.startswith("end")
        after = spot_hash(letters[pos:pos + SPOT]) if pos + SPOT <= len(letters) else 0
        earlier = spot_hash(letters[pos - SPOT:pos]) if pos >= SPOT else 0
        packed += varint(pos - last) + varint(0 if is_end else 12)
        packed += after.to_bytes(3, "big") + earlier.to_bytes(3, "big") + bytes([1 if is_end else 0])
        last = pos
    spots = base64.b64encode(bytes(packed)).decode()

    # a landmark every 60 letters of the story (a real guide has one about every 250)
    hashes = [window_hash(letters[p:p + WINDOW]) for p in range(len(letters) - WINDOW + 1)]
    counts = {}
    for h in hashes:
        counts[h] = counts.get(h, 0) + 1
    marks, packed, last = [], bytearray(), 0
    for p in range(bounds[1][1], len(letters) - WINDOW + 1, 60):
        assert counts[hashes[p]] == 1
        marks.append(p)
        packed += varint(p - last) + hashes[p].to_bytes(6, "big")
        last = p
    marks_b64 = base64.b64encode(bytes(packed)).decode()
    sketch = b"".join(h.to_bytes(6, "big") for h in sorted(set(hashes))[:64])

    s = spot_of
    guide = {
        "format": "bookorbit-story-guide", "version": 1, "minReader": 1, "exportedOn": "2026-12-08",
        "app": {"name": "fixture", "version": "1"},
        "book": {"title": "The Lantern at Oslet", "authors": ["A. Fixture"], "isbns": [], "language": "en",
                 "words": len(text.split()), "letters": len(letters)},
        "guide": {
            "pipeline": "fixture", "builtOn": "2026-12-08", "models": {"careful": "careful-model", "fast": "fast-model"},
            "coverage": 1,
            "entities": [
                {"key": "e1", "kind": "character", "name": "Mara Venn",
                 "names": [{"text": "Mara Venn", "at": s["mara_venn"]}, {"text": "Mara", "at": s["mara"]}],
                 "lines": [{"through": s["end1"], "text": "A river pilot, new to the town."},
                           {"through": s["end3"], "text": "A river pilot who has learned who the ferryman is."}],
                 "profiles": [{"through": s["end2"], "text": "Six winters on the northern reaches. Works for the watch."}],
                 "joins": []},
                {"key": "e2", "kind": "character", "name": "Teodor Brask",
                 "names": [{"text": "Teodor Brask", "at": s["teodor"]}, {"text": "Teodor", "at": s["teodor"]}],
                 "lines": [{"through": s["end3"], "text": "The pilot said to have drowned with the barge."}],
                 "profiles": [],
                 "joins": [{"key": "j1", "name": "the ferryman", "at": s["teodor"],
                            "names": [{"text": "the ferryman", "at": s["ferryman"]}],
                            "lines": [{"through": s["end1"], "text": "A man who mends nets by the river."}],
                            "profiles": []}]},
                {"key": "e3", "kind": "place", "name": "Oslet", "names": [{"text": "Oslet", "at": s["oslet"]}],
                 "lines": [{"through": s["end1"], "text": "A river town that is not friendly to strangers."}],
                 "profiles": [], "joins": []},
                {"key": "e4", "kind": "group", "name": "Harbour Watch", "names": [{"text": "Harbour Watch", "at": s["watch"]}],
                 "lines": [{"through": s["end2"], "text": "The town's river authority."}], "profiles": [], "joins": []},
                {"key": "e5", "kind": "object", "name": "brass lantern", "names": [{"text": "brass lantern", "at": s["lantern"]}],
                 "lines": [{"through": s["end2"], "text": "A cracked lantern found lit on an empty barge."},
                           {"through": s["end4"], "text": "The lantern that is put out after the crossing."}],
                 "profiles": [], "joins": []},
                {"key": "e6", "kind": "character", "name": "Ilse Dorn", "names": [{"text": "Captain Ilse Dorn", "at": s["dorn"]}],
                 "lines": [], "profiles": [], "joins": []},
                {"key": "e7", "kind": "place", "name": "Greywater", "names": [{"text": "Greywater", "at": s["grey"]}],
                 "lines": [{"through": s["end4"], "text": "Where the old channel runs under the bridge."}],
                 "profiles": [], "joins": []},
                {"key": "e8", "kind": "song", "name": "the flood", "names": [{"text": "the flood", "at": s["flood"]}],
                 "lines": [{"through": s["end4"], "text": "After it nobody crossed at the old channel."}],
                 "profiles": [], "joins": []},
            ],
            "ties": [
                {"key": "j1|friend_of|e1", "a": "j1", "b": "e1", "type": "friend_of", "label": "friend of",
                 "quotes": [s["ferryman"]], "count": 1},
                {"key": "e1|works_for|e4", "a": "e1", "b": "e4", "type": "works_for", "label": "works for",
                 "quotes": [s["watch"]], "count": 1},
                {"key": "e2|owns|e5", "a": "e2", "b": "e5", "type": "owns", "label": "owns", "quotes": [s["teodor"]], "count": 1},
                {"key": "e1|friend_of|zz", "a": "e1", "b": "zz", "type": "friend_of", "label": "friend of",
                 "quotes": [s["mara"]], "count": 1},
            ],
            "summaries": [
                {"through": s["end1"], "text": "A pilot arrives in a river town and meets the ferryman."},
                {"through": s["end2"], "text": "The watch takes her on, and she finds a lantern lit on an empty barge."},
                {"through": s["end3"], "text": "She learns who the ferryman is."},
                {"through": s["grey"], "text": "They take the barge across."},
                {"through": s["end4"], "text": "They land on the far side."},
            ],
        },
        "text": {
            "fold": 1, "sketch": base64.b64encode(sketch).decode(), "marks": marks_b64, "spots": spots,
            "chapters": [{"title": t, "from": a, "to": b} for t, a, b in bounds[1:]],
        },
        "fixes": [],
        "fixture": {"places": {name: {"spot": spot_of[name], "letters": pos} for name, pos in ordered},
                    "landmarks": marks, "first_pages": bounds[0][2]},
    }
    with open(os.path.join(OUT, "guide.json"), "w", encoding="utf-8") as f:
        json.dump(guide, f, ensure_ascii=False, indent=1)
        f.write("\n")

    samples = ["The quick brown fox, 42 times.", "Café — naïve “résumé”",
               "مرحبا بالعالم ١٢٣",
               "東京都 カタカナ ＡＢＣ", "ﬁne ½ ① Ǆ"]
    vectors = []
    for sample in samples:
        l = fold(sample)
        vectors.append({"text": sample, "letters": l, "spot": spot_hash(l[:SPOT]) if len(l) >= SPOT else None})
    long_text = text[:400]
    ll = fold(long_text)
    vectors.append({"text": long_text, "letters": ll, "window": window_hash(ll[:WINDOW]), "spot": spot_hash(ll[:SPOT])})
    with open(os.path.join(OUT, "vectors.json"), "w", encoding="utf-8") as f:
        json.dump(vectors, f, ensure_ascii=True, indent=1)
        f.write("\n")
    print("letters %d, chapters %d, places %d, landmarks %d" % (len(letters), len(bounds) - 1, len(ordered), len(marks)))
    for name, pos in ordered:
        print("  %-10s spot %2d at %d" % (name, spot_of[name], pos))


PEOPLE = ["Mara Venn", "Teodor Brask", "Ilse Dorn", "Zoë Marlowe", "Señor Ibáñez", "Bjørn Ask"]
SHORT = {"Mara Venn": "Mara", "Teodor Brask": "Teodor", "Ilse Dorn": "Dorn", "Zoë Marlowe": "Zoë",
         "Señor Ibáñez": "Ibáñez", "Bjørn Ask": "Bjørn"}
VERBS = ["watched", "carried", "counted", "mended", "followed", "weighed", "untied", "remembered",
         "measured", "painted", "sold", "borrowed", "hid", "found", "lost", "kept", "burned", "read"]
THINGS = ["lantern", "ledger", "rope", "barge", "net", "bell", "crate", "letter", "map", "coat",
          "anchor", "ladder", "kettle", "oar", "seal", "tally stick", "chart", "key"]
KINDS = ["brass", "wet", "cracked", "borrowed", "heavy", "painted", "old", "narrow", "grey", "quiet",
         "half-empty", "naïve", "tarred", "splintered", "salt-stained", "second-hand"]
SPOTS = ["the quay", "the customs shed", "the old channel", "the lock", "the café by the bridge",
         "the upper reach", "the watch house", "the ferry stairs", "the mill race", "the far bank"]
WHENS = ["Before dawn", "At noon", "After the bell", "That evening", "On the 3rd day", "By the 2nd tide",
         "Later", "In the rain", "At low water", "Near midnight", "For 40 minutes", "Twice that week"]
SAID = ["“Not today,” said {p}.", "“Ask the watch,” {p} said — and laughed.", "“Seventeen,” said {p}, “or 18.”",
        "{p} said nothing at all.", "“It was never ours,” said {p}.", "“Then we cross at night,” {p} said."]
NOVEL = [  # title, who is in it (the first named is new in that chapter), paragraphs
    ("A Note on This Edition", [], 3),
    ("One: The Quay", ["Mara Venn", "Ilse Dorn"], 14),
    ("Two: The Ledger", ["Zoë Marlowe", "Mara Venn", "Ilse Dorn"], 17),
    ("Three: The Ferryman", ["Teodor Brask", "Mara Venn", "Zoë Marlowe"], 15),
    ("Four: Low Water", ["Señor Ibáñez", "Teodor Brask", "Mara Venn", "Ilse Dorn"], 18),
    ("Five: The Crossing", ["Bjørn Ask", "Mara Venn", "Teodor Brask", "Zoë Marlowe"], 16),
    ("About the Text", [], 4),
]


class Dice:
    """A fixed-seed generator, the same numbers on every machine."""

    def __init__(self, seed):
        self.state = seed

    def roll(self, n):
        self.state = (self.state * 1103515245 + 12345) & 0x7FFFFFFF
        return (self.state >> 8) % n

    def pick(self, items):
        return items[self.roll(len(items))]


def novel_text():
    dice = Dice(20261208)
    chapters = []
    for title, cast, paragraphs in NOVEL:
        seen = set()
        paras = []
        for n in range(paragraphs):
            sentences = []
            for _k in range(4 + dice.roll(4)):
                if not cast:
                    sentences.append("%s the %s %s was %s at %s." % (
                        dice.pick(WHENS), dice.pick(KINDS), dice.pick(THINGS), dice.pick(VERBS), dice.pick(SPOTS)))
                    continue
                # the chapter's new person comes in with the second paragraph, under the full name
                who = cast[0] if n == 1 and not seen else dice.pick(cast[1:] if n == 0 else cast)
                name = SHORT[who] if who in seen and dice.roll(3) else who
                seen.add(who)
                kind = dice.roll(5)
                if kind == 0:
                    sentences.append(dice.pick(SAID).replace("{p}", name))
                elif kind == 1:
                    sentences.append("%s %s %s the %s %s at %s." % (
                        dice.pick(WHENS), name, dice.pick(VERBS), dice.pick(KINDS), dice.pick(THINGS), dice.pick(SPOTS)))
                else:
                    sentences.append("%s %s the %s %s, and the %s %s by %s." % (
                        name, dice.pick(VERBS), dice.pick(KINDS), dice.pick(THINGS), dice.pick(THINGS),
                        dice.pick(["waited", "sank", "stayed", "was gone", "lay open"]), dice.pick(SPOTS)))
            paras.append(" ".join(sentences))
        chapters.append((title, paras))
    return chapters


def pack_spots(ordered, letters, ends):
    packed, last = bytearray(), 0
    for name, pos in ordered:
        is_end = name in ends
        after = spot_hash(letters[pos:pos + SPOT]) if pos + SPOT <= len(letters) else 0
        earlier = spot_hash(letters[pos - SPOT:pos]) if pos >= SPOT else 0
        packed += varint(pos - last) + varint(0 if is_end else 12)
        packed += after.to_bytes(3, "big") + earlier.to_bytes(3, "big") + bytes([1 if is_end else 0])
        last = pos
    return base64.b64encode(bytes(packed)).decode()


def novel():
    chapters = novel_text()
    with open(os.path.join(OUT, "novel.txt"), "w", encoding="utf-8") as f:
        for title, paras in chapters:
            f.write("## %s\n\n" % title)
            for para in paras:
                f.write(para + "\n\n")
    bodies = [title + "\n" + "\n".join(paras) + "\n" for title, paras in chapters]
    text = "".join(bodies)
    letters = fold(text)
    bounds, at = [], 0
    for (title, _paras), body in zip(chapters, bodies):
        n = len(fold(body))
        bounds.append((title, at, at + n))
        at += n
    assert at == len(letters)

    def letters_before(index):
        return len(fold(text[:index]))

    places, ends, came = {}, set(), {}
    for i in range(1, len(chapters) - 1):
        places["end%d" % i] = bounds[i][2]
        ends.add("end%d" % i)
    for who in PEOPLE:
        short = SHORT[who]
        found = text.index(who, len(bodies[0]))
        places["full:" + who] = letters_before(found)
        came[who] = next(i for i, (_t, a, b) in enumerate(bounds) if a <= places["full:" + who] < b)
        # the short name's first use on its own after that
        at = text.find(short, found + len(who))
        while at >= 0:
            inside = text.startswith(who, at) or text.startswith(who, at - (len(who) - len(short)))
            if not inside:
                places["short:" + who] = letters_before(at)
                break
            at = text.find(short, at + len(short))
    ordered = sorted(places.items(), key=lambda kv: (kv[1], kv[0]))
    spot_of = {name: i for i, (name, _pos) in enumerate(ordered)}

    # a landmark about every 250 letters of the story, as a real guide has, each on text the
    # book has once
    hashes = [window_hash(letters[p:p + WINDOW]) for p in range(len(letters) - WINDOW + 1)]
    counts = {}
    for h in hashes:
        counts[h] = counts.get(h, 0) + 1
    marks, packed, last = [], bytearray(), 0
    p = bounds[1][1]
    while p <= bounds[-2][2] - WINDOW:
        q = p
        while counts[hashes[q]] != 1:
            q += 1
        marks.append(q)
        packed += varint(q - last) + hashes[q].to_bytes(6, "big")
        last = q
        p = q + 250
    sketch = b"".join(h.to_bytes(6, "big") for h in sorted(set(hashes))[:64])

    s = spot_of
    story = list(range(1, len(chapters) - 1))
    entities = []
    for n, who in enumerate(PEOPLE):
        first = came[who]
        names = [{"text": who, "at": s["full:" + who]}]
        if "short:" + who in s:
            names.append({"text": SHORT[who], "at": s["short:" + who]})
        lines = [{"through": s["end%d" % i], "text": "%s as chapter %d leaves them." % (SHORT[who], i)}
                 for i in story if i >= first and who in NOVEL[i][1]]
        entities.append({"key": "p%d" % (n + 1), "kind": "character", "name": who, "names": names,
                         "lines": lines,
                         "profiles": [{"through": s["end%d" % first],
                                       "text": "First met in chapter %d of this invented book." % first}],
                         "joins": []})
    guide = {
        "format": "bookorbit-story-guide", "version": 1, "minReader": 1, "exportedOn": "2026-12-08",
        "app": {"name": "fixture", "version": "1"},
        "book": {"title": "Low Water at Oslet", "authors": ["A. Fixture"], "isbns": [], "language": "en",
                 "words": len(text.split()), "letters": len(letters)},
        "guide": {
            "pipeline": "fixture", "builtOn": "2026-12-08", "models": {"careful": "careful-model", "fast": "fast-model"},
            "coverage": 1, "entities": entities,
            "ties": [{"key": "p1|friend_of|p2", "a": "p1", "b": "p2", "type": "friend_of", "label": "friend of",
                      "quotes": [s["full:Teodor Brask"]], "count": 1}],
            "summaries": [{"through": s["end%d" % i], "text": "What chapter %d tells, in a sentence." % i} for i in story],
        },
        "text": {
            "fold": 1, "sketch": base64.b64encode(sketch).decode(),
            "marks": base64.b64encode(bytes(packed)).decode(), "spots": pack_spots(ordered, letters, ends),
            "chapters": [{"title": t, "from": a, "to": b} for t, a, b in bounds[1:-1]],
        },
        "fixes": [],
        "fixture": {"places": {name: {"spot": spot_of[name], "letters": pos} for name, pos in ordered},
                    "landmarks": len(marks), "first_pages": bounds[0][2], "story_ends": bounds[-2][2],
                    "bounds": [[t, a, b] for t, a, b in bounds]},
    }
    with open(os.path.join(OUT, "novel_guide.json"), "w", encoding="utf-8") as f:
        json.dump(guide, f, ensure_ascii=False, indent=1)
        f.write("\n")
    print("novel: letters %d, words %d, chapters %d, places %d, landmarks %d" % (
        len(letters), len(text.split()), len(bounds) - 2, len(ordered), len(marks)))


if __name__ == "__main__":
    main()
    novel()
