"""Plain phrases in a Files Plus search: "pdf from last week", "big videos", "photos of cats from June",
"downloads today". The parts it understands become filters, each shown as a chip that can be
removed; whatever is left is searched as words. A search in "quotes" is taken word for word.

understand(text) -> {"rest": words still to search, "where": [(sql, args)], "chips": [{label, at, to}],
                     "sort": a sort it implies, or None, "kind": the kind of file it asks for, or None}
"""
import calendar
import datetime as dt
import os
import re

HOME = os.path.expanduser("~")
MB = 1 << 20

KIND_WORDS = [  # (pattern, kind, chip)
    (r"photos?|pictures?|pics|images?|photographs?", "image", "Pictures"),
    (r"videos?|movies?|clips|films?", "video", "Videos"),
    (r"music|songs?|audio|recordings?|podcasts?|tracks", "audio", "Audio"),
    (r"documents|docs", "document", "Documents"),
    (r"code|scripts|source files?", "code", "Code"),
    (r"apps|applications|programs|installers", "app", "Apps"),
    (r"archives?|zips|compressed files?", "archive", "Archives"),
]
EXT_WORDS = [  # (pattern, endings, chip)
    (r"pdfs?", "pdf", "PDFs"),
    (r"word (?:documents?|docs?|files?)", "doc docx odt rtf", "Word files"),
    (r"spreadsheets?|excel(?: files?)?", "xls xlsx ods csv tsv", "Spreadsheets"),
    (r"slides|presentations?|powerpoints?", "ppt pptx odp key", "Slides"),
    (r"e-?books?", "epub mobi azw3", "eBooks"),
    (r"gifs", "gif", "GIFs"),
]
PLAIN_EXTS = ("png jpg jpeg gif webp svg heic avif mp3 flac wav ogg opus m4a mp4 mkv mov webm avi pdf docx xlsx pptx odt ods odp "
              "csv zip rar 7z tar iso jar exe msi deb rpm appimage flatpak epub json yaml toml py js ts html css qml md txt").split()
QUICK = {  # "cats -i": only pictures. The letter -> (kinds, chip)
    "i": (("image",), "Pictures"), "v": (("video",), "Videos"), "a": (("audio",), "Audio"), "m": (("audio",), "Audio"),
    "t": (("document", "code"), "Text"),
}
MONTHS = {m.lower(): i for i, m in enumerate(calendar.month_name) if m}
MONTHS.update({m.lower(): i for i, m in enumerate(calendar.month_abbr) if m and m.lower() not in ("may", "mar", "jun", "jan")})
UNITS = {"b": 1, "kb": 1 << 10, "k": 1 << 10, "mb": MB, "m": MB, "gb": 1 << 30, "g": 1 << 30, "tb": 1 << 40}
BIG = {"video": 300 * MB, "app": 200 * MB, "archive": 200 * MB, "audio": 20 * MB, "image": 8 * MB, "document": 10 * MB}
FILLER = set("""of from in on with the my a an all show me find get files file that which i are is were was at during since
taken made downloaded modified created saved some any and or to for by about""".split())
WHEN = r"(?:(?P<how>opened|used|viewed|edited|changed|modified|made|created|taken|downloaded|saved)\s+)?(?:(?:from|in|during|on|since)\s+)?"


def _day(d):
    return dt.datetime.combine(d, dt.time()).timestamp()


def parts(text):
    """A search with commas ("images, png, clouds"), cut at them: [(part, where it starts)]. A comma
    in "quotes" doesn't count. None when there is no comma to cut at."""
    q = text.strip()
    if "," not in q or (len(q) >= 2 and q[0] == q[-1] == '"' and '"' not in q[1:-1]):
        return None
    cut = [m for m in re.finditer(r'(?:"[^"]*"|[^,])+', text)]
    if len(cut) == 1 and cut[0].group(0) == text:
        return None
    return [(m.group(0).strip(), m.start() + len(m.group(0)) - len(m.group(0).lstrip())) for m in cut if m.group(0).strip()]


def understand_all(text, tag_of, now=None):
    """understand(), for each part between commas: a file has to fit every one. A part that is a tag's
    name is that tag; tag_of(name) gives (sql, args, label) for it, or None."""
    cut = parts(text)
    if cut is None:
        return understand(text, now)
    out = {"rest": "", "where": [], "chips": [], "sort": None, "kind": None}
    rest = []
    for part, at in cut:
        name = re.sub(r"^(?:#|tag:\s*|(?:with\s+)?(?:the\s+)?tag\s+)|\s+tag$", "", part, flags=re.I).strip()
        tag = tag_of(re.sub(r"^the\s+", "", name, flags=re.I)) if name and part[0] != '"' else None
        if tag:
            out["where"].append(tag[:2])
            out["chips"].append({"label": tag[2], "at": at, "to": at + len(part)})
            continue
        u = understand(part, now, alone=False)
        out["where"] += u["where"]
        out["chips"] += [dict(c, at=c["at"] + at, to=c["to"] + at) for c in u["chips"]]
        out["sort"], out["kind"] = out["sort"] or u["sort"], out["kind"] or u["kind"]
        rest.append(u["rest"])
    out["rest"] = " ".join(r for r in rest if r)
    return out


def understand(text, now=None, alone=True):
    out = {"rest": text, "where": [], "chips": [], "sort": None, "kind": None}
    q = text.strip()
    if len(q) >= 2 and q[0] == q[-1] == '"':
        out["rest"] = q[1:-1]
        return out
    today = (now or dt.datetime.now()).date()
    low = text.lower()
    taken = []  # spans used

    def grab(pattern, flags=0):
        """Each place pattern matches, as a whole phrase, where no other part was understood yet."""
        for m in re.finditer(r"(?<![\w.])(?:" + pattern + r")(?![\w])", low, flags):
            if not any(a < m.end() and m.start() < b for a, b in taken):
                yield m

    def chip(m, label, sql=None, args=()):
        taken.append((m.start(), m.end()))
        out["chips"].append({"label": label, "at": m.start(), "to": m.end()})
        if sql:
            out["where"].append((sql, list(args)))

    def when(m, start, end, label):
        col = "f.last" if (m.groupdict().get("how") or "") in ("opened", "used", "viewed") else "f.mtime"
        if col == "f.last":
            label = "Opened " + label[0].lower() + label[1:]
        chip(m, label, f"{col} >= ? and {col} < ?", (start, end))

    # --- shortcuts: a dash and one letter standing alone; two of them mean either -------------------
    quick = []
    for m in re.finditer(r"(?<!\S)-([" + "".join(QUICK) + r"])(?!\S)", low):
        chip(m, QUICK[m[1]][1])
        quick += QUICK[m[1]][0]
    if quick:
        out["where"].append((f"f.kind in ({','.join('?' * len(quick))})", quick))
        out["kind"] = quick[0]

    # --- when -------------------------------------------------------------------------------
    for m in grab(WHEN + r"(?P<w>today|yesterday)"):
        d = today if m["w"] == "today" else today - dt.timedelta(days=1)
        when(m, _day(d), _day(d + dt.timedelta(days=1)), m["w"].capitalize())
    for m in grab(WHEN + r"(?P<w>this|last|past)\s+(?P<u>week|month|year)"):
        u, w = m["u"], m["w"]
        if u == "week":
            start = today - dt.timedelta(days=today.weekday())
            start, end = (start, today + dt.timedelta(days=1)) if w == "this" else (start - dt.timedelta(days=7), start)
            if w == "past":
                start, end = today - dt.timedelta(days=7), today + dt.timedelta(days=1)
        elif u == "month":
            first = today.replace(day=1)
            prev = (first - dt.timedelta(days=1)).replace(day=1)
            start, end = (first, today + dt.timedelta(days=1)) if w == "this" else (prev, first)
            if w == "past":
                start, end = today - dt.timedelta(days=30), today + dt.timedelta(days=1)
        else:
            first = today.replace(month=1, day=1)
            start, end = (first, today + dt.timedelta(days=1)) if w == "this" else (first.replace(year=first.year - 1), first)
            if w == "past":
                start, end = today - dt.timedelta(days=365), today + dt.timedelta(days=1)
        when(m, _day(start), _day(end), f"{w.capitalize()} {u}")
    for m in grab(WHEN + r"(?:the\s+)?(?:last|past)\s+(?P<n>\d+)\s+(?P<u>days?|weeks?|months?|years?)"):
        days = int(m["n"]) * {"d": 1, "w": 7, "m": 30, "y": 365}[m["u"][0]]
        when(m, _day(today - dt.timedelta(days=days)), _day(today + dt.timedelta(days=1)), f"Last {m['n']} {m['u']}")
    for m in grab(r"(?P<o>older|newer)\s+than\s+(?:a\s+|an\s+|(?P<n>\d+)\s+)?(?P<u>days?|weeks?|months?|years?)"):
        days = int(m["n"] or 1) * {"d": 1, "w": 7, "m": 30, "y": 365}[m["u"][0]]
        cut = _day(today - dt.timedelta(days=days))
        chip(m, f"{m['o'].capitalize()} than {m['n'] or 1} {m['u']}", "f.mtime < ?" if m["o"] == "older" else "f.mtime >= ?", (cut,))
    for m in grab(r"recent(?:ly)?(?:\s+(?:added|downloaded|made|changed))?|new(?:est)?\s+(?=files?\b|photos?\b|pictures?\b|videos?\b|downloads?\b)"):
        chip(m, "Recent", "f.mtime >= ?", (_day(today - dt.timedelta(days=14)),))
        out["sort"] = out["sort"] or "modified"
    names = "|".join(sorted(MONTHS, key=len, reverse=True))
    for m in grab(WHEN + r"(?P<mon>" + names + r"|(?<=from |..in )may|(?<=during )may)(?:\s+(?P<y>(?:19|20)\d\d))?"):
        mon = MONTHS.get(m["mon"], 5)
        year = int(m["y"]) if m["y"] else (today.year if mon <= today.month else today.year - 1)
        start = dt.date(year, mon, 1)
        end = dt.date(year + (mon == 12), mon % 12 + 1, 1)
        when(m, _day(start), _day(end), f"{calendar.month_name[mon]} {year}")
    for m in grab(r"(?:(?P<how>opened|taken|made|from|in|during|since|before)\s+)(?:(?:from|in)\s+)?(?P<y>(?:19|20)\d\d)s?"):
        y = int(m["y"])
        if m["how"] == "since":
            chip(m, f"Since {y}", "f.mtime >= ?", (_day(dt.date(y, 1, 1)),))
        elif m["how"] == "before":
            chip(m, f"Before {y}", "f.mtime < ?", (_day(dt.date(y, 1, 1)),))
        else:
            when(m, _day(dt.date(y, 1, 1)), _day(dt.date(y + 1, 1, 1)), str(y))

    # --- what kind ------------------------------------------------------------------------------
    for pattern, exts, label in EXT_WORDS:
        for m in grab(pattern):
            e = exts.split()
            chip(m, label, f"f.ext in ({','.join('?' * len(e))})", e)
    for m in grab(r"\.?(?P<e>" + "|".join(PLAIN_EXTS) + r")s?(?:\s+files?)?"):
        # a lone ending as the only word is more likely a name ("py") than a filter: only with other words
        if alone and low.strip(" .") in (m["e"], m["e"] + "s") and m["e"] not in ("pdf", "png", "jpg", "mp3", "mp4", "zip"):
            continue
        chip(m, m["e"].upper() + " files", "f.ext = ?", (m["e"] if m["e"] != "jpg" else "jpg",))
        if m["e"] in ("jpg", "jpeg"):
            out["where"][-1] = ("f.ext in ('jpg', 'jpeg', 'jfif')", [])
    for pattern, kind, label in KIND_WORDS:
        for m in grab(pattern):
            chip(m, label, "f.kind = ?", (kind,))
            out["kind"] = kind

    # --- how big --------------------------------------------------------------------------------
    for m in grab(r"(?P<w>over|above|bigger than|larger than|more than|at least|>|under|below|smaller than|less than|<)\s*(?P<n>\d+(?:\.\d+)?)\s*(?P<u>[kmgt]?b|[kmg])"):
        n = int(float(m["n"]) * UNITS[m["u"]])
        big = m["w"] in ("over", "above", "bigger than", "larger than", "more than", "at least", ">")
        chip(m, ("Over " if big else "Under ") + m["n"] + " " + m["u"].upper().rstrip("B") + "B", "f.size >= ?" if big else "f.size < ?", (n,))
    for m in grab(r"(?P<w>huge|biggest|largest|big|large|heavy)"):
        n = 1 << 30 if m["w"] == "huge" else BIG.get(out["kind"], 50 * MB)
        label = m["w"].capitalize() + ("" if m["w"] in ("biggest", "largest") else f" (over {_size(n)})")
        chip(m, label, "f.size >= ?" if m["w"] not in ("biggest", "largest") else None, (n,))
        if m["w"] in ("biggest", "largest", "huge"):
            out["sort"] = "size"
    for m in grab(r"(?P<w>tiny|small)"):
        chip(m, m["w"].capitalize(), "f.size < ?", (200 << 10 if out["kind"] == "image" else 100 << 10,))
    for m in grab(r"empty(?:\s+files?)?"):
        chip(m, "Empty", "f.size = 0")

    # --- where and how used ---------------------------------------------------------------------
    for m in grab(r"(?:(?:in|on|from)\s+(?:the\s+|my\s+)?)?(?P<f>downloads|desktop)(?:\s+folder)?"):
        if m["f"] == "desktop" and not m.group(0).startswith(("in", "on", "from")) and len(low.split()) > 1:
            continue
        folder = os.path.join(HOME, m["f"].capitalize())
        chip(m, "In " + m["f"].capitalize(), "f.path like ? escape '\\'", (_like(folder),))
    for m in grab(r"(?:in|from)\s+(?:the\s+|my\s+)?(?P<f>[\w .-]+?)\s+folder"):
        folder = _folder(m["f"])
        if folder:
            chip(m, "In " + os.path.basename(folder), "f.path like ? escape '\\'", (_like(folder),))
    for m in grab(r"never\s+opened|unopened|not\s+(?:yet\s+)?opened|never\s+used|unused"):
        chip(m, "Never opened", "f.last is null")
    for m in grab(r"untagged|without\s+(?:a\s+)?tags?|with\s+no\s+tags?|no\s+tags?"):
        chip(m, "No tags", "f.id not in (select file from file_tags)")
    for m in grab(r"most\s+used|favou?rites?|used\s+(?:the\s+)?most"):
        chip(m, "Most used")
        out["sort"] = "prominence"
    for m in grab(r"(?:latest|newest)"):
        chip(m, "Newest first")
        out["sort"] = "modified"
    for m in grab(r"oldest"):
        chip(m, "Oldest first")
        out["sort"] = "oldest"

    if out["chips"]:
        keep = []
        last = 0
        for a, b in sorted(taken):
            keep.append(text[last:a])
            last = b
        keep.append(text[last:])
        words = " ".join(keep).split()
        out["rest"] = " ".join(w for w in words if w.lower().strip(",.") not in FILLER)
        out["chips"].sort(key=lambda c: c["at"])
    return out


def _size(n):
    return f"{n >> 30} GB" if n >= 1 << 30 else f"{n >> 20} MB"


def _like(folder):
    return folder.rstrip("/").replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "/%"


def _folder(name):
    """A folder in home (or one level down) with this name, any case."""
    name = name.strip().lower()
    for base in (HOME, *(os.path.join(HOME, d) for d in ("Documents", "Pictures", "Projects", "Music", "Videos"))):
        try:
            for d in os.listdir(base):
                if d.lower() == name and os.path.isdir(os.path.join(base, d)):
                    return os.path.join(base, d)
        except OSError:
            pass
    return None


if __name__ == "__main__":
    import sys
    for q in sys.argv[1:]:
        u = understand(q)
        print(f"{q!r:40} -> rest={u['rest']!r} sort={u['sort']} chips={[c['label'] for c in u['chips']]}")
