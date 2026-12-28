"""A small terminal emulator: feeds on program output, keeps a grid of styled characters."""
import codecs
import re
import unicodedata
from html import escape

PLAIN = (None, None, 0)  # foreground, background, flags
BOLD, DIM, ITALIC, UNDERLINE, REVERSE = 1, 2, 4, 8, 16
BLANK = (" ", PLAIN)

BASE = ["#3b3a4d", "#ff6b7d", "#7fe0a4", "#ffc861", "#7aa8ff", "#d58cff", "#6fdcea", "#d9d6e6",
        "#77738c", "#ff8f9d", "#a3f0c0", "#ffd98c", "#a0c2ff", "#e3b0ff", "#9beaf4", "#ffffff"]
LINES = dict(zip("jklmnqtuvwx`afgo~0", "┘┐┌└┼─├┤┴┬│◆▒°±⎺·█"))


def palette(n):
    if n < 16:
        return BASE[n]
    if n < 232:
        n -= 16
        return "#%02x%02x%02x" % tuple(0 if v == 0 else 55 + v * 40 for v in (n // 36, n // 6 % 6, n % 6))
    return "#" + "%02x" % (8 + (n - 232) * 10) * 3


def width(ch):
    if ch < "\u0300":
        return 1
    if unicodedata.combining(ch) or ch in "\u200b\u200d\ufe0e\ufe0f":
        return 0
    return 2 if unicodedata.east_asian_width(ch) in "WF" else 1


TOKEN = re.compile(
    r"\x1b\[([<-?]*)([0-9;:]*)([ -/]*)([@-~])"      # CSI
    r"|\x1b\]([^\x07\x1b]*)(?:\x07|\x1b\\)"         # OSC
    r"|\x1b[PX^_][^\x1b]*\x1b\\"                    # strings we ignore
    r"|\x1b([()*+])(.)"                             # character sets
    r"|\x1b([^\[\]PX^_()*+])"                       # two-character escapes
    r"|([\x00-\x1a\x1c-\x1f\x7f])"                  # control characters
    r"|([^\x00-\x1f\x7f]+)", re.S)                  # text


class Screen:
    KEEP = 5000

    def __init__(self, cols, rows, on_marker, reply):
        self.cols, self.rows = cols, rows
        self.on_marker, self.reply = on_marker, reply
        self.decode = codecs.getincrementaldecoder("utf-8")("replace").decode
        self.pending = ""
        self.mute = False
        self.history = []       # lines scrolled off the top
        self.alt = False
        self.app_keys = self.paste_marks = False
        self.saved_main = None
        self.reset_style()
        self.clear_grid()
        self.dirty, self.trimmed, self.fresh = set(), 0, True

    # ---- state ----
    def reset_style(self):
        self.style, self.lines_mode, self.cursor_on = PLAIN, False, True

    def clear_grid(self):
        self.grid = [[] for _ in range(self.rows)]
        self.r = self.c = 0
        self.top, self.bottom = 0, self.rows - 1
        self.saved = (0, 0, PLAIN)
        self.wrap = False

    def base(self):
        return 0 if self.alt else len(self.history)

    def touch(self, first, last=None):
        base = self.base()
        self.dirty.update(range(base + first, base + (first if last is None else last) + 1))

    def resize(self, cols, rows):
        if (cols, rows) == (self.cols, self.rows):
            return
        self.cols = cols
        if not self.alt:
            while len(self.grid) > rows and self.r >= rows:
                self.history.append(self.grid.pop(0))
                self.r -= 1
        self.grid = (self.grid + [[] for _ in range(rows)])[:rows]
        if self.saved_main:
            grid, r, c = self.saved_main
            while len(grid) > rows and r >= rows:
                self.history.append(grid.pop(0))
                r -= 1
            self.saved_main = ((grid + [[] for _ in range(rows)])[:rows], r, c)
        self.rows = rows
        self.r, self.c = min(self.r, rows - 1), min(self.c, cols - 1)
        self.top, self.bottom, self.wrap = 0, rows - 1, False
        self.fresh = True

    # ---- drawing ----
    def scroll_up(self, n=1):
        for _ in range(min(n, self.rows)):
            line = self.grid.pop(self.top)
            self.grid.insert(self.bottom, [])
            if self.top == 0 and not self.alt:
                self.history.append(line)
                if self.bottom == self.rows - 1:
                    self.touch(self.bottom)
                    continue
            self.touch(self.top, self.bottom)
        extra = len(self.history) - self.KEEP
        if extra > 1000:
            del self.history[:extra]
            self.trimmed += extra
            self.dirty = {i - extra for i in self.dirty if i >= extra}

    def scroll_down(self, n=1):
        for _ in range(min(n, self.rows)):
            self.grid.pop(self.bottom)
            self.grid.insert(self.top, [])
        self.touch(self.top, self.bottom)

    def newline(self):
        self.wrap = False
        if self.r == self.bottom:
            self.scroll_up()
        elif self.r < self.rows - 1:
            self.r += 1

    def line(self, upto):
        line = self.grid[self.r]
        if len(line) < upto:
            line.extend([BLANK] * (upto - len(line)))
        return line

    def put(self, text):
        if self.lines_mode:
            text = "".join(LINES.get(ch, ch) for ch in text)
        if text.isascii():
            while text:
                if self.wrap:
                    self.c = 0
                    self.newline()
                part, text = text[:self.cols - self.c], text[self.cols - self.c:]
                self.line(self.c)[self.c:self.c + len(part)] = [(ch, self.style) for ch in part]
                self.touch(self.r)
                self.c += len(part)
                if self.c >= self.cols:
                    self.c, self.wrap = self.cols - 1, True
            return
        for ch in text:
            w = width(ch)
            if w == 0:
                line = self.grid[self.r]
                at = min(self.c if self.wrap else self.c - 1, len(line) - 1)
                if at >= 0:
                    line[at] = (line[at][0] + ch, line[at][1])
                continue
            if self.wrap or self.c + w > self.cols:
                self.c = 0
                self.newline()
            self.line(self.c)[self.c:self.c + w] = [(ch, self.style)] + [("", self.style)] * (w - 1)
            self.touch(self.r)
            self.c += w
            if self.c >= self.cols:
                self.c, self.wrap = self.cols - 1, True

    def blank(self):
        return (" ", (None, self.style[1], 0)) if self.style[1] else BLANK

    def erase(self, row, start, end):
        line = self.grid[row]
        if end >= self.cols and not self.style[1]:
            del line[start:]
        else:
            if len(line) < end:
                line.extend([BLANK] * (end - len(line)))
            line[start:end] = [self.blank()] * (end - start)
        self.touch(row)

    # ---- input ----
    def feed(self, data):
        text = self.pending + self.decode(data)
        self.pending = ""
        pos = 0
        while pos < len(text):
            m = TOKEN.match(text, pos)
            if not m:
                # An escape cut in half: wait for the rest, unless it is nonsense.
                if len(text) - pos < 4096:
                    self.pending = text[pos:]
                    return
                pos += 1
                continue
            pos = m.end()
            private, args, _, final, osc, charset, which, esc, ctrl, plain = m.groups()
            if osc is not None:
                if osc.startswith("777;"):
                    self.on_marker(osc[4:])
            elif self.mute:
                pass
            elif plain:
                self.put(plain)
            elif ctrl:
                self.control(ctrl)
            elif final:
                self.csi(private, args, final)
            elif charset == "(":
                self.lines_mode = which == "0"
            elif esc:
                self.escape(esc)

    def control(self, ch):
        if ch in "\n\v\f":
            self.newline()
        elif ch == "\r":
            self.c, self.wrap = 0, False
        elif ch == "\b":
            self.c, self.wrap = max(0, self.c - 1), False
        elif ch == "\t":
            self.c = min(self.cols - 1, (self.c // 8 + 1) * 8)

    def escape(self, ch):
        if ch == "7":
            self.saved = (self.r, self.c, self.style)
        elif ch == "8":
            self.r, self.c, self.style = self.saved
            self.r, self.c = min(self.r, self.rows - 1), min(self.c, self.cols - 1)
        elif ch == "D":
            self.newline()
        elif ch == "E":
            self.c = 0
            self.newline()
        elif ch == "M":
            if self.r == self.top:
                self.scroll_down()
            else:
                self.r = max(0, self.r - 1)
        elif ch == "c":
            self.reset_style()
            self.clear_grid()
            self.fresh = True

    def csi(self, private, args, final):
        nums = [int(a) if a.isdigit() else 0 for a in re.split("[;:]", args)] if args else []
        n = max(1, nums[0]) if nums else 1
        kind = nums[0] if nums else 0
        if private:
            if private == "?" and final in "hl":
                for mode in nums:
                    self.private_mode(mode, final == "h")
            elif private == ">" and final == "c":
                self.reply("\x1b[>0;1;0c")
            return
        if final == "m":
            return self.sgr(args)
        wrap, self.wrap = self.wrap, False
        if final == "A":
            self.r = max(self.top if self.r >= self.top else 0, self.r - n)
        elif final in "Be":
            self.r = min(self.bottom if self.r <= self.bottom else self.rows - 1, self.r + n)
        elif final in "Ca":
            self.c = min(self.cols - 1, self.c + n)
        elif final == "D":
            self.c = max(0, self.c - n)
        elif final in "EF":
            self.r = min(self.rows - 1, self.r + n) if final == "E" else max(0, self.r - n)
            self.c = 0
        elif final in "G`":
            self.c = min(self.cols, n) - 1
        elif final == "d":
            self.r = min(self.rows, n) - 1
        elif final in "Hf":
            self.r = min(self.rows, n) - 1
            self.c = min(self.cols, max(1, nums[1] if len(nums) > 1 else 1)) - 1
        elif final == "J":
            if kind == 3:
                if not self.alt:
                    self.history.clear()
                    self.fresh = True
                return
            first, last = (self.r + 1, self.rows) if kind == 0 else (0, self.r) if kind == 1 else (0, self.rows)
            for row in range(first, last):
                self.erase(row, 0, self.cols)
            if kind == 0:
                self.erase(self.r, self.c, self.cols)
            elif kind == 1:
                self.erase(self.r, 0, self.c + 1)
        elif final == "K":
            self.erase(self.r, *((self.c, self.cols), (0, self.c + 1), (0, self.cols))[min(kind, 2)])
        elif final == "X":
            self.erase(self.r, self.c, min(self.cols, self.c + n))
        elif final == "P":
            del self.line(self.c)[self.c:self.c + n]
            self.touch(self.r)
        elif final == "@":
            line = self.line(self.c)
            line[self.c:self.c] = [self.blank()] * min(n, self.cols)
            del line[self.cols:]
            self.touch(self.r)
        elif final in "LM" and self.top <= self.r <= self.bottom:
            for _ in range(min(n, self.rows)):
                self.grid.pop(self.bottom if final == "L" else self.r)
                self.grid.insert(self.r if final == "L" else self.bottom, [])
            self.touch(self.r, self.bottom)
        elif final == "S":
            self.scroll_up(n)
        elif final == "T":
            self.scroll_down(n)
        elif final == "b":
            line = self.grid[self.r]
            if 0 < self.c <= len(line):
                self.wrap = wrap
                self.put(line[self.c - 1][0] * min(n, self.cols))
        elif final == "r":
            top, bottom = n - 1, (nums[1] if len(nums) > 1 and nums[1] else self.rows) - 1
            if top < bottom < self.rows:
                self.top, self.bottom = top, bottom
                self.r = self.c = 0
        elif final == "s":
            self.escape("7")
        elif final == "u":
            self.escape("8")
        elif final == "n" and kind == 6:
            self.reply("\x1b[%d;%dR" % (self.r + 1, self.c + 1))
        elif final == "n" and kind == 5:
            self.reply("\x1b[0n")
        elif final == "c":
            self.reply("\x1b[?62;22c")

    def private_mode(self, mode, on):
        if mode == 1:
            self.app_keys = on
        elif mode == 25:
            self.cursor_on = on
        elif mode == 2004:
            self.paste_marks = on
        elif mode in (47, 1047, 1049) and on != self.alt:
            if on:
                self.saved_main = (self.grid, self.r, self.c)
                self.alt = True
                self.clear_grid()
            else:
                self.alt = False
                self.clear_grid()
                self.grid, self.r, self.c = self.saved_main
                self.saved_main = None
                self.reset_style()
            self.fresh = True

    def sgr(self, args):
        fg, bg, flags = self.style
        codes = [int(a) if a.isdigit() else 0 for a in re.split("[;:]", args)] if args else [0]
        i = 0
        while i < len(codes):
            c = codes[i]
            if c == 0:
                fg, bg, flags = PLAIN
            elif c in (1, 2, 3, 4, 7):
                flags |= {1: BOLD, 2: DIM, 3: ITALIC, 4: UNDERLINE, 7: REVERSE}[c]
            elif c in (22, 23, 24, 27):
                flags &= ~{22: BOLD | DIM, 23: ITALIC, 24: UNDERLINE, 27: REVERSE}[c]
            elif 30 <= c <= 37 or 90 <= c <= 97:
                fg = BASE[c - 30 if c < 90 else c - 82]
            elif 40 <= c <= 47 or 100 <= c <= 107:
                bg = BASE[c - 40 if c < 100 else c - 92]
            elif c == 39:
                fg = None
            elif c == 49:
                bg = None
            elif c in (38, 48):
                color = None
                if codes[i + 1:i + 2] == [5] and i + 2 < len(codes):
                    color = palette(min(codes[i + 2], 255))
                    i += 2
                elif codes[i + 1:i + 2] == [2] and i + 4 < len(codes):
                    color = "#%02x%02x%02x" % tuple(min(v, 255) for v in codes[i + 2:i + 5])
                    i += 4
                if color:
                    fg, bg = (color, bg) if c == 38 else (fg, color)
            i += 1
        self.style = (fg, bg, flags)

    # ---- output ----
    def row(self, index):
        base = self.base()
        return self.history[index] if index < base else self.grid[index - base]

    def text(self, index):
        return "".join(ch for ch, _ in self.row(index))

    def render(self, index):
        """One line as [index, markup, plain text, needs rich text]."""
        out, plain, rich, run, style = [], [], False, [], PLAIN

        def close():
            nonlocal rich
            if not run:
                return
            fg, bg, flags = style
            if flags & REVERSE:
                fg, bg = bg or "#15131f", fg or "#f4f2fa"
            if flags & DIM and not bg:
                fg = "#8f8ba3"
            body = escape("".join(run)).replace(" ", "&nbsp;")
            if bg:
                rich = True
                body = '<span style="background-color:%s;color:%s">%s</span>' % (bg, fg or "#f4f2fa", body)
            elif fg:
                body = '<font color="%s">%s</font>' % (fg, body)
            for flag, tag in ((BOLD, "b"), (ITALIC, "i"), (UNDERLINE, "u")):
                if flags & flag:
                    body = "<%s>%s</%s>" % (tag, body, tag)
            out.append(body)

        for ch, st in self.row(index)[:self.cols]:
            if st != style:
                close()
                run, style = [], st
            run.append(ch)
            plain.append(ch)
        close()
        return [index, "".join(out), "".join(plain), rich]

    def total(self):
        if self.alt:
            return self.rows
        last = max((i for i, line in enumerate(self.grid) if any(c != BLANK for c in line)), default=-1)
        if self.c > 0:
            last = max(last, self.r)
        return len(self.history) + last + 1

    def changes(self):
        """Everything the window needs to catch up, or None."""
        if not (self.dirty or self.fresh or self.trimmed):
            return None
        total = self.total()
        rows = range(total) if self.fresh else sorted(i for i in self.dirty if i < total)
        update = {"t": "rows", "reset": self.fresh, "trim": self.trimmed, "total": total,
                  "rows": [self.render(i) for i in rows]}
        self.dirty, self.trimmed, self.fresh = set(), 0, False
        return update
