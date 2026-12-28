#!/usr/bin/env python3
"""What Lex has learned from you as you go: words you say, and what you mean by them.

Lex learns three ways:
  taught     "when I say movie time, open Netflix"
  corrected  "no, I meant open Files Plus", right after Lex got something wrong
  brain      the brain worked out what you meant, and you didn't say it was wrong

Next time, the same words (or nearly the same) work at once, without the brain. The brain is also
shown what you taught and corrected, so it understands what you say like that. Kept in
~/.local/share/awl/lex-learned.json, on this computer only.

    python3 learned.py list          everything learned, as JSON (Config shows it)
    python3 learned.py forget WORDS  forgets what those words mean
    python3 learned.py clear         forgets everything
"""
import difflib
import json
import os
import re
import sys
import time

DATA = os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "awl")
PATH = os.path.join(DATA, "lex-learned.json")
MOST = 300      # the least used go first beyond this
LOOSE = 0.86    # how alike other words must be to count as the same ("brain of the computer")


def plain(words):
    """The words as they're matched: lower case, no punctuation."""
    words = re.sub(r"[^\w\s']", " ", str(words).lower())
    return re.sub(r"\s+", " ", words).strip()


def load():
    try:
        with open(PATH, encoding="utf-8") as f:
            items = json.load(f)
        return [i for i in items if isinstance(i, dict) and i.get("said") and i.get("what")]
    except (OSError, ValueError):
        return []


def save(items):
    os.makedirs(DATA, exist_ok=True)
    tmp = PATH + ".new"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(items, f, indent=1)
    os.replace(tmp, PATH)


def find(said, loose=False):
    """What `said` was learned to mean, or None. `loose`: nearly the same words count too."""
    said = plain(said)
    if not said:
        return None
    items = load()
    for i in items:
        if i["said"] == said:
            return i
    if not loose or len(said) < 6:
        return None
    best, score = None, LOOSE
    for i in items:
        s = difflib.SequenceMatcher(None, said, i["said"]).ratio()
        if s >= score:
            best, score = i, s
    return best


def learn(said, do, what, how, label=""):
    """Remembers that `said` means the brain-style answer (do, what): "lex" and one of Lex's own
    commands, or "key"/"shell"/"config" and its id. Learning the same words again replaces it."""
    said = plain(said)
    if not said or not what:
        return None
    items = [i for i in load() if i["said"] != said]
    now = int(time.time())
    item = {"said": said, "do": do, "what": what, "label": label or what, "how": how, "times": 0, "added": now, "last": now}
    items.insert(0, item)
    if len(items) > MOST:  # taught ones are kept over guesses
        items.sort(key=lambda i: (i["how"] != "brain", i["times"], i["last"]), reverse=True)
        items = items[:MOST]
    save(items)
    return item


def used(said):
    said = plain(said)
    items = load()
    for i in items:
        if i["said"] == said:
            i["times"] = i.get("times", 0) + 1
            i["last"] = int(time.time())
            save(items)
            return


def forget(said):
    """Forgets `said` (or the nearest learned words); what was forgotten, or None."""
    hit = find(said, loose=True)
    if not hit:
        return None
    save([i for i in load() if i["said"] != hit["said"]])
    return hit


def clear():
    n = len(load())
    save([])
    return n


def examples(most=40):
    """What you taught and corrected, for the brain: (said, do, what), the most used first."""
    items = [i for i in load() if i["how"] != "brain"]
    items.sort(key=lambda i: (i.get("times", 0), i.get("last", 0)), reverse=True)
    return [(i["said"], i["do"], i["what"]) for i in items[:most]]


if __name__ == "__main__":
    args = sys.argv[1:]
    if args[:1] == ["list"]:
        print(json.dumps(load()))
    elif args[:1] == ["forget"] and len(args) > 1:
        hit = forget(" ".join(args[1:]))
        print(json.dumps({"forgot": hit["said"] if hit else None}))
    elif args[:1] == ["clear"]:
        print(json.dumps({"forgot": clear()}))
    else:
        print(__doc__.strip())
        sys.exit(0 if args[:1] in (["-h"], ["--help"]) else 2)
