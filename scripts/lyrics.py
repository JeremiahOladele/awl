#!/usr/bin/env python3
"""Lyrics for the top panel's Media tab, from LRCLIB (lrclib.net: free, no account needed).

lyrics.py TITLE ARTIST ALBUM SECONDS

Prints one line of JSON:
  {"synced": [[seconds, "line"], ...]}   lines with their times: the panel lights the one being sung
  {"plain": "text"}                      only the words
  {"instrumental": true}                 known to have none
  {"none": true}                         not found
  {"error": "why"}                       couldn't ask (offline): asked again next time

Only the song's title, artist, album and length are sent. Answers are kept in
~/.cache/awl/lyrics, so each song is asked about once; a miss is asked again after a day.
AWL_LYRICS_FAKE=FILE answers from that file (LRCLIB's reply) instead, for tests.
"""
import hashlib, json, os, re, sys, time, urllib.parse, urllib.request

API = "https://lrclib.net/api"
AGENT = "awl-shell (Hyprland desktop shell, media panel)"
MISS_KEPT = 24 * 3600


def clean(title):
    """A video's title without the usual extras: (Official Video), [Lyrics], | channel, ft. X"""
    t = re.sub(r"\s*[\(\[][^)\]]*(official|video|audio|lyric|visuali[sz]er|music video|hd|4k|remaster|live)[^)\]]*[\)\]]", "", title, flags=re.I)
    t = re.sub(r"\s*\|.*$", "", t)
    t = re.sub(r"\s+(ft\.?|feat\.?|featuring)\s+.*$", "", t, flags=re.I)
    return t.strip() or title.strip()


def ask(path, **query):
    url = f"{API}/{path}?" + urllib.parse.urlencode({k: v for k, v in query.items() if v not in ("", None)})
    req = urllib.request.Request(url, headers={"User-Agent": AGENT})
    try:
        with urllib.request.urlopen(req, timeout=8) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        if e.code == 404:
            return None
        raise


def parse(found):
    if not found:
        return {"none": True}
    if found.get("instrumental"):
        return {"instrumental": True}
    synced = found.get("syncedLyrics") or ""
    lines = []
    for raw in synced.splitlines():
        stamps = re.findall(r"\[(\d+):(\d+(?:\.\d+)?)\]", raw)
        text = re.sub(r"\[\d+:\d+(?:\.\d+)?\]", "", raw).strip()
        for m, s in stamps:
            lines.append([round(int(m) * 60 + float(s), 2), text or "♪"])
    if lines:
        lines.sort(key=lambda l: l[0])
        return {"synced": lines}
    plain = (found.get("plainLyrics") or "").strip()
    return {"plain": plain} if plain else {"none": True}


def best(results, seconds):
    """The search result that fits: about as long, with times if there are any"""
    def score(r):
        off = abs((r.get("duration") or 0) - seconds) if seconds else 0
        return (off > 4 if seconds else False, not r.get("syncedLyrics"), off)
    usable = [r for r in results or [] if r.get("syncedLyrics") or r.get("plainLyrics") or r.get("instrumental")]
    return min(usable, key=score) if usable else None


def look(title, artist, album, seconds):
    fake = os.environ.get("AWL_LYRICS_FAKE")
    if fake:
        with open(fake) as f:
            return parse(json.load(f))
    name = clean(title)
    if artist and seconds:
        found = ask("get", track_name=name, artist_name=artist, album_name=album, duration=round(seconds))
        if found:
            return parse(found)
    found = best(ask("search", track_name=name, artist_name=artist), seconds) if artist else None
    if not found and " - " in name:
        # "Artist - Title" in one, as videos often are
        found = best(ask("search", q=name.replace(" - ", " ")), seconds)
    if not found and not artist:
        found = best(ask("search", q=name), seconds)
    return parse(found)


def main():
    title, artist, album, seconds = (sys.argv[1:5] + ["", "", "", "0"])[:4]
    try:
        seconds = float(seconds or 0)
    except ValueError:
        seconds = 0
    if not title.strip():
        print(json.dumps({"none": True}))
        return
    cache = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "awl", "lyrics")
    key = hashlib.sha1("\n".join([title, artist, album, str(round(seconds))]).encode()).hexdigest()
    path = os.path.join(cache, key + ".json")
    try:
        with open(path) as f:
            kept = json.load(f)
        if not kept.get("answer", {}).get("none") or time.time() - kept.get("at", 0) < MISS_KEPT:
            print(json.dumps(kept["answer"]))
            return
    except (OSError, ValueError, KeyError):
        pass
    try:
        answer = look(title, artist, album, seconds)
    except Exception as e:  # offline, timed out, a bad reply: say so, keep nothing
        print(json.dumps({"error": type(e).__name__}))
        return
    os.makedirs(cache, exist_ok=True)
    with open(path + ".part", "w") as f:
        json.dump({"at": time.time(), "answer": answer}, f)
    os.replace(path + ".part", path)
    print(json.dumps(answer))


main()
