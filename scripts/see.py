"""What is in pictures, for Files Plus: a small CLIP model (OpenAI's ViT-B/32, made smaller by Xenova)
that runs on this computer with onnxruntime. Nothing leaves the computer.

A picture becomes 512 numbers that say what it shows; a search becomes 512 numbers the same way, and
pictures whose numbers point the same way as the search's are what was asked for. That finds a cat
from "cat", a beach from "beach", and "hello world" written in fancy lettering. The same numbers,
held against a list of everyday things, give each picture a few words ("cat", "car", "beach").

Needs python-numpy and python-onnxruntime-cpu, and the model (about 155 MB) in MODEL. get() fetches it.
"""
import gzip
import html
import json
import os
import re
import subprocess
import sys
import urllib.request
from functools import lru_cache

HOME = os.path.expanduser("~")
DATA = os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.join(HOME, ".local/share"), "awl")
MODEL = os.path.join(DATA, "models", "clip-vit-b32")
SOURCE = "https://huggingface.co/Xenova/clip-vit-base-patch32/resolve/main/"
PARTS = {  # file: (where it comes from, about how big)
    "vision.onnx": ("onnx/vision_model_quantized.onnx", 89_117_001),
    "text.onnx": ("onnx/text_model_quantized.onnx", 64_504_507),
    "vocab.json": ("vocab.json", 862_328),
    "merges.txt": ("merges.txt", 524_619),
}
SIZE = 224
MEAN = (0.48145466, 0.4578275, 0.40821073)
STD = (0.26862954, 0.26130258, 0.27577711)

# Everyday things a picture is held against for its words. Kept short and plain: they are searchable.
THINGS = sorted(set(t.strip() for t in """
cat, kitten, dog, puppy, bird, fish, horse, cow, sheep, rabbit, hamster, turtle, snake, lizard, insect, butterfly, spider,
person, man, woman, child, baby, group of people, crowd, selfie, portrait, face, family, wedding, party, concert,
car, truck, bus, motorcycle, bicycle, train, airplane, boat, ship, road, street, traffic, parking lot,
house, building, skyscraper, city, town, village, bridge, church, castle, temple, room, bedroom, kitchen, bathroom, living room, office, classroom,
beach, sea, ocean, lake, river, waterfall, mountain, hill, forest, tree, flower, garden, park, field, desert, snow, sky, sunset, sunrise, night sky, stars, moon, clouds, rain,
food, pizza, burger, cake, bread, fruit, vegetables, salad, rice, pasta, coffee, tea, drink, meal, restaurant,
phone, laptop, computer, keyboard, screen, television, camera, headphones, watch, book, newspaper, magazine,
document, text, page, receipt, invoice, form, letter, handwriting, signature, table, chart, graph, diagram, map,
screenshot, website, app, code, terminal, video game, meme, cartoon, anime, comic, drawing, painting, sketch, illustration, logo, icon, poster, sign,
shoes, clothes, dress, shirt, bag, jewelry, glasses, hat,
football, soccer, basketball, tennis, gym, running, swimming,
christmas, birthday, holiday, airport, hotel,
robot, toy, doll, furniture, chair, bed, sofa, lamp, window, door,
fire, smoke, water, ice, planet, earth, space
""".split(",") if t.strip()))


def ready():
    """The packages and the model are there."""
    try:
        import numpy  # noqa: F401
        import onnxruntime  # noqa: F401
    except Exception:
        return False
    return all(os.path.exists(os.path.join(MODEL, f)) for f in PARTS)


def missing():
    """What is still needed, in words."""
    out = []
    try:
        import numpy  # noqa: F401
    except Exception:
        out.append("python-numpy")
    try:
        import onnxruntime  # noqa: F401
    except Exception:
        out.append("python-onnxruntime-cpu")
    if not all(os.path.exists(os.path.join(MODEL, f)) for f in PARTS):
        out.append("model")
    return out


def get():
    """Fetches the model, showing how far along it is (run from the terminal)."""
    os.makedirs(MODEL, exist_ok=True)
    total = sum(size for _, size in PARTS.values())
    done = 0
    for name, (src, size) in PARTS.items():
        dest = os.path.join(MODEL, name)
        if os.path.exists(dest) and os.path.getsize(dest) == size:
            done += size
            continue
        tmp = dest + ".part"
        with urllib.request.urlopen(SOURCE + src, timeout=60) as r, open(tmp, "wb") as f:
            while True:
                chunk = r.read(1 << 16)
                if not chunk:
                    break
                f.write(chunk)
                done += len(chunk)
                sys.stdout.write(f"\rFetching the picture model: {done / total * 100:5.1f}%  ({done >> 20} of {total >> 20} MB)")
                sys.stdout.flush()
        os.replace(tmp, dest)
    print("\nThe picture model is ready. Files Plus starts looking at your pictures now.")


# ----------------------------------------------------------------------------------- the model

@lru_cache(maxsize=1)
def _vision():
    import onnxruntime as ort
    o = ort.SessionOptions()
    o.intra_op_num_threads = 1  # gentle: the engine runs in the background
    o.inter_op_num_threads = 1
    return ort.InferenceSession(os.path.join(MODEL, "vision.onnx"), o, providers=["CPUExecutionProvider"])


@lru_cache(maxsize=1)
def _text():
    import onnxruntime as ort
    o = ort.SessionOptions()
    o.intra_op_num_threads = 2
    return ort.InferenceSession(os.path.join(MODEL, "text.onnx"), o, providers=["CPUExecutionProvider"])


def pixels(path, nice=19):
    """The picture as 224×224 colours, the way CLIP was taught: short side to 224, the middle kept."""
    import numpy as np
    out = subprocess.run(["nice", "-n", str(nice), "ffmpeg", "-v", "error", "-i", path, "-frames:v", "1", "-vf",
                          f"scale={SIZE}:{SIZE}:force_original_aspect_ratio=increase:flags=bicubic,crop={SIZE}:{SIZE}",
                          "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], capture_output=True, timeout=60).stdout
    if len(out) != SIZE * SIZE * 3:
        return None
    a = np.frombuffer(out, dtype=np.uint8).reshape(SIZE, SIZE, 3).astype(np.float32) / 255.0
    a = (a - np.array(MEAN, dtype=np.float32)) / np.array(STD, dtype=np.float32)
    return a.transpose(2, 0, 1)[None]


def look(path, nice=19):
    """The 512 numbers for a picture (made length 1), or None."""
    import numpy as np
    px = pixels(path, nice)
    if px is None:
        return None
    s = _vision()
    names = [i.name for i in s.get_inputs()]
    out = s.run(None, {names[0]: px})
    v = _pick(s, out, "image_embeds")
    return (v / (np.linalg.norm(v) + 1e-9)).astype(np.float32)


def say(texts):
    """The 512 numbers for each text."""
    import numpy as np
    s = _text()
    ids = np.array([tokens(t) for t in texts], dtype=np.int64)
    feed = {}
    for i in s.get_inputs():
        if "mask" in i.name:
            feed[i.name] = (ids != PAD).astype(np.int64) | (np.arange(ids.shape[1]) == 0)
        else:
            feed[i.name] = ids
    out = s.run(None, feed)
    v = _pick(s, out, "text_embeds")
    return v / (np.linalg.norm(v, axis=1, keepdims=True) + 1e-9)


def _pick(session, out, want):
    names = [o.name for o in session.get_outputs()]
    v = out[names.index(want)] if want in names else out[0]
    return v[0] if v.shape[0] == 1 and want == "image_embeds" else v


# ------------------------------------------------------------------- CLIP's words into numbers

START, END, PAD = 49406, 49407, 49407
CONTEXT = 77


@lru_cache(maxsize=1)
def _bpe():
    with open(os.path.join(MODEL, "vocab.json")) as f:
        vocab = json.load(f)
    with open(os.path.join(MODEL, "merges.txt"), encoding="utf-8") as f:
        merges = [tuple(l.split()) for l in f.read().split("\n")[1:] if len(l.split()) == 2]
    ranks = {m: i for i, m in enumerate(merges)}
    bs = list(range(ord("!"), ord("~") + 1)) + list(range(ord("¡"), ord("¬") + 1)) + list(range(ord("®"), ord("ÿ") + 1))
    cs = bs[:]
    n = 0
    for b in range(256):
        if b not in bs:
            bs.append(b)
            cs.append(256 + n)
            n += 1
    byte_char = dict(zip(bs, map(chr, cs)))
    return vocab, ranks, byte_char


@lru_cache(maxsize=4096)
def _word(word):
    _, ranks, _ = _bpe()
    parts = list(word[:-1]) + [word[-1] + "</w>"]
    while len(parts) > 1:
        pairs = {(parts[i], parts[i + 1]) for i in range(len(parts) - 1)}
        best = min(pairs, key=lambda p: ranks.get(p, 1 << 30))
        if best not in ranks:
            break
        merged, i = [], 0
        while i < len(parts):
            if i < len(parts) - 1 and (parts[i], parts[i + 1]) == best:
                merged.append(parts[i] + parts[i + 1])
                i += 2
            else:
                merged.append(parts[i])
                i += 1
        parts = merged
    return tuple(parts)


def tokens(text):
    vocab, _, byte_char = _bpe()
    text = " ".join(html.unescape(html.unescape(text)).split()).lower()
    out = [START]
    for piece in re.findall(r"'s|'t|'re|'ve|'m|'ll|'d|[^\W\d_]+|\d|[^\s\w]+", text):
        word = "".join(byte_char[b] for b in piece.encode("utf-8"))
        out += [vocab[p] for p in _word(word) if p in vocab]
    out = out[:CONTEXT - 1] + [END]
    return out + [PAD] * (CONTEXT - len(out))


# ------------------------------------------------------------------------------- words for it

@lru_cache(maxsize=1)
def _things():
    """The everyday things, as numbers (worked out once and kept)."""
    import numpy as np
    keep = os.path.join(MODEL, "things.npy")
    names = os.path.join(MODEL, "things.json")
    try:
        if json.load(open(names)) == THINGS:
            return np.load(keep)
    except Exception:
        pass
    v = say([f"a photo of {'an' if t[0] in 'aeiou' else 'a'} {t}." for t in THINGS])
    np.save(keep, v)
    json.dump(THINGS, open(names, "w"))
    return v


def words_for(vec, most=4, floor=0.12):
    """The everyday things a picture most likely shows, best first (floor: how sure, at least)."""
    import numpy as np
    sims = _things() @ vec
    p = np.exp(100 * (sims - sims.max()))
    p = p / p.sum()
    order = np.argsort(-p)
    return [THINGS[i] for i in order[:most] if p[i] >= floor]


@lru_cache(maxsize=1)
def _neutral():
    return say(["a photo.", "a picture.", "an image.", "a photo of something.", "a picture of a thing."])


def search(query, vectors, floor):
    """How well each picture fits the words typed: {file id: fit}, for those at least floor. The fit is
    how much better the picture matches the search than it matches a plain "a photo.", so a picture
    that matches everything a bit doesn't come up for everything."""
    import numpy as np
    if not vectors:
        return {}
    ids = list(vectors)
    m = np.stack([vectors[i] for i in ids])
    q = say([query, f"a photo of {query}", f"a picture with the words \"{query}\""])
    fit = (m @ q.T).max(axis=1) - (m @ _neutral().T).mean(axis=1)
    return {ids[i]: float(fit[i]) for i in np.argsort(-fit) if fit[i] >= floor}


if __name__ == "__main__":
    if sys.argv[1:] == ["get"]:
        get()
    elif sys.argv[1:2] == ["try"]:  # see.py try picture.jpg "a cat"
        import numpy as np
        v = look(sys.argv[2])
        print("words:", words_for(v))
        for q in sys.argv[3:]:
            print(q, float(say([q])[0] @ v))
