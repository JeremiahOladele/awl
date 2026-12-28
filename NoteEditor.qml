import Quickshell.Widgets
import QtQuick
import org.kde.syntaxhighlighting

// One tab's page in Notes. Code is one block of words with line numbers, coloured by its language
// and not wrapped; a note is words with voice memos and pictures between them, in a column that is
// easy to read. Backspace at the start of some words (or Delete at their end) picks the memo or
// picture next to them, and pressing it again takes that out.
Item {
	id: ed
	required property var doc
	required property var app
	property real zoom: 1
	property Item activeEdit: null // the block of words the cursor is in, or was last
	property int activeIndex: 0
	property Item firstEdit: null // the first block of words, which is all of it in code
	readonly property Item codeEdit: code ? firstEdit : null
	property int marked: -1 // a memo or picture picked to be taken out
	property int line: 1
	property int col: 1
	readonly property bool code: doc.code
	readonly property real pad: code ? 16 : 44
	readonly property real fontSize: (code ? 14.5 : 16.5) * zoom
	readonly property string unit: code && usesTabs ? "\t" : code ? "    " : "\t"
	property bool usesTabs: false
	visible: app.doc === doc

	function partAt(i: int): Item { return rep.itemAt(i)?.part ?? null; }
	function caret(): var {
		if (activeEdit && activeIndex < doc.blocks.count && doc.blocks.get(activeIndex).type === "text")
			return { block: activeIndex, pos: activeEdit.cursorPosition };
		const last = doc.blocks.count - 1;
		return { block: last, pos: doc.blocks.get(last).text.length };
	}
	function focusBlock(i: int, pos: var): void {
		Qt.callLater(() => {
			const e = partAt(Math.max(0, Math.min(i, doc.blocks.count - 1)));
			if (!e || e.cursorPosition === undefined) return;
			e.forceActiveFocus();
			e.cursorPosition = pos === "end" ? e.length : Math.max(0, Math.min(pos, e.length));
			follow(e);
		});
	}
	function focusCaret(): void { focusBlock(doc.cursorBlock, doc.cursor); }
	// Words said or typed elsewhere, put in where the cursor is
	function insertText(t: string): void {
		let e = activeEdit;
		if (!e || e.cursorPosition === undefined) { const c = caret(); e = partAt(c.block); }
		if (!e || !t) return;
		if (e.selectedText !== "") e.remove(e.selectionStart, e.selectionEnd);
		const p = e.cursorPosition, before = e.getText(Math.max(0, p - 1), p);
		e.insert(p, (before !== "" && !/\s/.test(before) ? " " : "") + t);
		e.forceActiveFocus();
	}
	// Words still being said (dictation): put in where the cursor was, greyed and picked, and replaced
	// as more is made out; `last` settles them as ordinary words ("" takes them out again)
	property Item hearEdit: null
	property int hearAt: 0
	property string hearing: "" // what is in the words now for them
	function hearStart(): void {
		let e = activeEdit;
		if (!e || e.cursorPosition === undefined) { const c = caret(); e = partAt(c.block); }
		if (!e) return;
		if (e.selectedText !== "") e.remove(e.selectionStart, e.selectionEnd);
		hearEdit = e;
		hearAt = e.cursorPosition;
		hearing = "";
		e.forceActiveFocus();
	}
	function heard(t: string, last: bool): void {
		const e = hearEdit;
		if (!e || e.getText(hearAt, hearAt + hearing.length) !== hearing) { // gone, or moved by a reload
			hearEdit = null;
			hearing = "";
			if (last && t) insertText(t);
			return;
		}
		const before = e.getText(Math.max(0, hearAt - 1), hearAt), after = e.getText(hearAt + hearing.length, hearAt + hearing.length + 1);
		const s = t === "" ? "" : (before !== "" && !/\s/.test(before) ? " " : "") + t + (after !== "" && !/\s/.test(after) ? " " : "");
		if (s !== hearing) {
			e.remove(hearAt, hearAt + hearing.length);
			e.insert(hearAt, s);
			hearing = s;
		}
		if (last) {
			e.deselect();
			e.cursorPosition = hearAt + s.length;
			hearEdit = null;
			hearing = "";
		} else if (s) e.select(hearAt, hearAt + s.length);
		else { e.deselect(); e.cursorPosition = hearAt; }
	}
	// Keeps the cursor in sight
	function follow(e: Item): void {
		if (!e || !visible) return;
		const r = e.mapToItem(flick.contentItem, e.cursorRectangle.x, e.cursorRectangle.y, e.cursorRectangle.width, e.cursorRectangle.height);
		const m = 30;
		if (r.y < flick.contentY + m) flick.contentY = Math.max(0, r.y - m);
		else if (r.y + r.height > flick.contentY + flick.height - m) flick.contentY = Math.min(flick.contentHeight - flick.height, r.y + r.height - flick.height + m);
		if (code) {
			if (r.x < flick.contentX + m) flick.contentX = Math.max(0, r.x - m * 2);
			else if (r.x > flick.contentX + flick.width - m) flick.contentX = Math.min(flick.contentWidth - flick.width, r.x - flick.width + m * 2);
		}
	}
	function where(): void {
		const e = activeEdit;
		if (!e || e.cursorPosition === undefined) return;
		const t = e.text, p = e.cursorPosition;
		let n = 1;
		for (let k = t.indexOf("\n"); k >= 0 && k < p; k = t.indexOf("\n", k + 1)) n++;
		line = n;
		col = p - (t.lastIndexOf("\n", p - 1) + 1) + 1;
	}

	// ------------------------------------------------------------ keys
	function key(e: Item, i: int, event: var): void {
		if (app.speechKey(doc, event)) return;
		const shift = event.modifiers & Qt.ShiftModifier, ctrl = event.modifiers & Qt.ControlModifier;
		if (ctrl && !code) {
			const kind = shift ? { [Qt.Key_X]: "strike" }[event.key] : { [Qt.Key_B]: "bold", [Qt.Key_I]: "italic", [Qt.Key_U]: "underline" }[event.key];
			const line = !shift ? { [Qt.Key_1]: "# ", [Qt.Key_2]: "## ", [Qt.Key_3]: "### " }[event.key] : undefined;
			if (kind) { wrap(kind); event.accepted = true; return; }
			if (line) { lineMark(line); event.accepted = true; return; }
		}
		if (marked >= 0 && event.key !== Qt.Key_Backspace && event.key !== Qt.Key_Delete) marked = -1;
		if (event.key === Qt.Key_Backspace && !ctrl && e.cursorPosition === 0 && e.selectedText === "" && i > 0) {
			if (marked === i - 1) {
				const keep = doc.blocks.get(i - 2).text.length + (doc.blocks.get(i - 2).text && e.text ? 1 : 0);
				marked = -1;
				doc.removeBlock(i - 1);
				focusBlock(i - 2, keep);
			} else marked = i - 1;
			event.accepted = true;
		} else if (event.key === Qt.Key_Delete && !ctrl && e.cursorPosition === e.length && e.selectedText === "" && i < doc.blocks.count - 1) {
			if (marked === i + 1) {
				const keep = e.cursorPosition;
				marked = -1;
				doc.removeBlock(i + 1);
				focusBlock(i, keep);
			} else marked = i + 1;
			event.accepted = true;
		} else if (event.key === Qt.Key_Up && !shift && i > 0 && e.cursorRectangle.y < e.cursorRectangle.height / 2) {
			focusBlock(i - 2, "end");
			event.accepted = true;
		} else if (event.key === Qt.Key_Down && !shift && i < doc.blocks.count - 1 && e.cursorRectangle.y + e.cursorRectangle.height * 1.5 > e.contentHeight) {
			focusBlock(i + 2, 0);
			event.accepted = true;
		} else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
			indent(e, event.key === Qt.Key_Backtab || shift);
			event.accepted = true;
		} else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && !shift && !ctrl) {
			event.accepted = newLine(e);
		}
	}
	// Tab: in by one step (every picked line, when lines are picked); Shift+Tab: out
	function indent(e: Item, back: bool): void {
		const t = e.text, s = e.selectionStart, end = e.selectionEnd;
		if (s === end && !back) { e.insert(s, unit); return; }
		const from = t.lastIndexOf("\n", s - 1) + 1;
		let to = t.indexOf("\n", end > s ? end - 1 : end);
		if (to < 0) to = t.length;
		const lines = t.slice(from, to).split("\n");
		const changed = lines.map(l => back ? l.replace(/^(\t| {1,4})/, "") : unit + l).join("\n");
		if (changed === t.slice(from, to)) return;
		e.remove(from, to);
		e.insert(from, changed);
		if (s !== end) e.select(from, from + changed.length);
		else e.cursorPosition = Math.max(from, s - (t.slice(from, to).length - changed.length));
	}
	// Enter keeps the line's indent (one step more after a colon or an open bracket, in code), and
	// carries a list on: "- ", "* ", "1. ", "- [ ] "; on an empty list line it ends the list.
	function newLine(e: Item): bool {
		if (e.selectedText !== "") e.remove(e.selectionStart, e.selectionEnd);
		const t = e.text, p = e.cursorPosition;
		const from = t.lastIndexOf("\n", p - 1) + 1, head = t.slice(from, p);
		let add = head.match(/^[ \t]*/)[0];
		if (code) {
			if (/[:{(\[]\s*$/.test(head)) add += unit;
		} else {
			const m = head.match(/^([ \t]*)(- \[[ xX]\] |[-*•] |(\d+)([.)]) )/);
			if (m) {
				if (head.trim() === m[2].trim()) { e.remove(from, p); return true; } // an empty point ends the list
				add = m[1] + (m[3] ? (parseInt(m[3]) + 1) + m[4] + " " : m[2].startsWith("- [") ? "- [ ] " : m[2]);
			}
		}
		if (add === "") return false;
		e.insert(p, "\n" + add);
		return true;
	}

	// ------------------------------------------------------------ finding
	function matches(q: string): var {
		const out = [], low = q.toLowerCase();
		for (let i = 0; i < doc.blocks.count; i++) {
			if (doc.blocks.get(i).type !== "text") continue;
			const t = doc.blocks.get(i).text.toLowerCase();
			for (let k = t.indexOf(low); k >= 0; k = t.indexOf(low, k + low.length)) out.push({ i: i, at: k });
		}
		return out;
	}
	// Picks the next (or the one before) place these words are; returns { n, at } for "at of n"
	function find(q: string, back: bool): var {
		if (!q) return { n: 0, at: 0 };
		const all = matches(q);
		if (!all.length) return { n: 0, at: 0 };
		const hereI = activeEdit ? activeIndex : 0;
		const hereP = activeEdit ? (back ? activeEdit.selectionStart : activeEdit.selectionEnd) : 0;
		let k;
		if (!back) {
			k = all.findIndex(m => m.i > hereI || m.i === hereI && m.at >= hereP);
			if (k < 0) k = 0;
		} else {
			k = -1;
			for (let j = all.length - 1; j >= 0; j--) if (all[j].i < hereI || all[j].i === hereI && all[j].at + q.length <= hereP) { k = j; break; }
			if (k < 0) k = all.length - 1;
		}
		const e = partAt(all[k].i);
		if (activeEdit && activeEdit !== e && activeEdit.deselect) activeEdit.deselect();
		activeEdit = e;
		activeIndex = all[k].i;
		e.select(all[k].at, all[k].at + q.length);
		follow(e);
		return { n: all.length, at: k + 1 };
	}
	function replaceOne(q: string, by: string): var {
		const e = activeEdit;
		if (e && q && e.selectedText.toLowerCase() === q.toLowerCase()) {
			const s = e.selectionStart;
			e.remove(s, e.selectionEnd);
			e.insert(s, by);
			e.cursorPosition = s + by.length;
		}
		return find(q, false);
	}
	function replaceAll(q: string, by: string): int {
		const all = matches(q);
		for (let j = all.length - 1; j >= 0; j--) {
			const e = partAt(all[j].i);
			e.remove(all[j].at, all[j].at + q.length);
			e.insert(all[j].at, by);
		}
		return all.length;
	}

	// ------------------------------------------------------------ formatting: marks in the words
	// **bold**  *italic*  __underline__ (<u></u> in Markdown)  ~~struck~~  `code`, and at a line's
	// start "# ", "## ", "### ", "- ", "> ". Typed by hand, or put round the picked words (and taken
	// off again) with the bar over them or Ctrl+B, Ctrl+I, Ctrl+U.
	readonly property bool markdown: doc.language === "Markdown"
	function marksOf(kind: string): var {
		const m = { bold: "**", italic: "*", underline: markdown ? ["<u>", "</u>"] : "__", strike: "~~", code: "`" }[kind];
		return Array.isArray(m) ? m : [m, m];
	}
	readonly property string linePrefix: "^([ \\t]*(?:#{1,3} |> |(?:[-*•]|\\d+[.)]) (?:\\[[ xX]\\] )?)?)"
	// The parts of the picked words that marks go round: one per line, without the spaces at their
	// ends or the marks that start a line ({a, b} in e's words)
	function cores(e: Item): var {
		let s = e.selectionStart, end = e.selectionEnd;
		const t = e.text;
		if (s === end) { // nothing picked: the word the cursor is in
			while (s > 0 && /[\w'’-]/.test(t[s - 1])) s--;
			while (end < t.length && /[\w'’-]/.test(t[end])) end++;
		}
		const out = [];
		let a = s;
		while (a <= end) {
			let nl = t.indexOf("\n", a);
			if (nl < 0 || nl > end) nl = end;
			let x = a, y = nl;
			const lineStart = t.lastIndexOf("\n", x - 1) + 1;
			const pre = t.slice(lineStart).match(new RegExp(linePrefix))[0].length;
			if (x < lineStart + pre) x = lineStart + pre;
			while (x < y && /\s/.test(t[x])) x++;
			while (y > x && /\s/.test(t[y - 1])) y--;
			if (y > x || s === end) out.push({ a: x, b: Math.max(x, y) });
			a = nl + 1;
		}
		return out;
	}
	// Whether marks of this kind are round a part: the marks just outside it, or just inside its ends
	function markedAt(t: string, c: var, kind: string): var {
		const [o, cl] = marksOf(kind);
		if (o === "*" || o === "**") { // asterisks: one for italic, two for bold, three for both
			const run = (from, step) => { let n = 0; for (let k = from; k >= 0 && k < t.length && t[k] === "*" && n < 3; k += step) n++; return n; };
			let a = c.a, b = c.b;
			const inA = run(a, 1), inB = run(b - 1, -1);
			if (b - a > inA + inB) { a += inA; b -= inB; } // marks picked too, at either end
			const n = Math.min(run(a - 1, -1), run(b, 1));
			const on = o === "**" ? n >= 2 : n % 2 === 1;
			return { on: on, a: a, b: b, n: n };
		}
		let a = c.a, b = c.b;
		if (t.slice(a, a + o.length) === o && b - a > o.length) a += o.length;
		if (t.slice(b - cl.length, b) === cl && b - a > cl.length) b -= cl.length;
		return { on: t.slice(a - o.length, a) === o && t.slice(b, b + cl.length) === cl, a: a, b: b };
	}
	function wrap(kind: string): void {
		const e = activeEdit;
		if (code || !e || e.selectionStart === undefined || hearEdit) return;
		const parts = cores(e), t = e.text;
		if (!parts.length) return;
		const at = parts.map(c => markedAt(t, c, kind));
		const off = at.every(m => m.on);
		const [o, cl] = marksOf(kind);
		const w = o === "*" || o === "**" ? o.length : 0;
		let shift = 0, first = -1, last = -1;
		for (const m of at) {
			let a = m.a + shift, b = m.b + shift;
			if (off) {
				const k = w || o.length, kc = w || cl.length;
				e.remove(b, b + kc);
				e.remove(a - k, a);
				a -= k; b -= k;
				shift -= k + kc;
			} else if (!m.on) {
				if (a === b) { e.insert(a, o + cl); a += o.length; b = a; shift += o.length + cl.length; }
				else {
					e.insert(b, cl);
					e.insert(a, o);
					a += o.length; b += o.length;
					shift += o.length + cl.length;
				}
			}
			if (first < 0) first = a;
			last = b;
		}
		if (first === last) e.cursorPosition = first; else e.select(first, last);
	}
	// "# ", "## ", "### ", "- " or "> " at the start of every picked line (or the cursor's), or off again
	function lineMark(mark: string): void {
		const e = activeEdit;
		if (code || !e || e.selectionStart === undefined || hearEdit) return;
		const t = e.text, s = e.selectionStart, end = e.selectionEnd;
		const from = t.lastIndexOf("\n", s - 1) + 1;
		let to = t.indexOf("\n", end > s ? end - 1 : end);
		if (to < 0) to = t.length;
		const lines = t.slice(from, to).split("\n");
		const kind = /^#/.test(mark) ? /^#{1,3} / : mark === "- " ? /^(?:[-*•]|\d+[.)]) (?:\[[ xX]\] )?/ : /^> /;
		const off = lines.every(l => l.trim() === "" || l.startsWith(mark) && (mark !== "# " && mark !== "## " || !l.startsWith(mark.trim() + "#")));
		const changed = lines.map(l => l.trim() === "" && lines.length > 1 ? l : off ? l.replace(kind, "") : mark + l.replace(kind, "")).join("\n");
		if (changed === t.slice(from, to)) return;
		e.remove(from, to);
		e.insert(from, changed);
		if (s !== end) e.select(from, from + changed.length);
		else e.cursorPosition = Math.max(from, Math.min(from + changed.length, s + (changed.length - (to - from))));
	}
	// Which marks the picked words have, for the bar
	readonly property var marksOn: {
		const e = activeEdit, none = { bold: false, italic: false, underline: false, strike: false, code: false, h1: false, h2: false, list: false, quote: false };
		if (code || !e || e.selectionStart === undefined || e.selectionStart === e.selectionEnd) return none;
		const t = e.text, c = cores(e)[0];
		if (!c) return none;
		const line = t.slice(t.lastIndexOf("\n", e.selectionStart - 1) + 1);
		const on = k => markedAt(t, c, k).on;
		return { bold: on("bold"), italic: on("italic"), underline: on("underline"), strike: on("strike"), code: on("code"),
			h1: /^# /.test(line), h2: /^## /.test(line), list: /^(?:[-*•]|\d+[.)]) /.test(line), quote: /^> /.test(line) };
	}

	// ------------------------------------------------------------ the page
	property int lastCursor: 0
	Connections {
		target: ed.doc
		function onReloading() { ed.lastCursor = ed.activeEdit?.cursorPosition ?? 0; }
		function onReloaded() {
			const keepY = flick.contentY;
			Qt.callLater(() => {
				const e = ed.partAt(0);
				if (e && e.cursorPosition !== undefined) e.cursorPosition = Math.min(ed.lastCursor, e.length);
				flick.contentY = Math.min(keepY, Math.max(0, flick.contentHeight - flick.height));
			});
		}
		function onReadyChanged() { if (ed.doc.ready) ed.settle(); }
	}
	function settle(): void {
		usesTabs = code && /^\t/m.test(doc.plainText()) && !/^ {2,}\S/m.test(doc.plainText());
		Qt.callLater(() => { flick.contentY = Math.min(doc.scrollY, Math.max(0, flick.contentHeight - flick.height)); if (visible) focusCaret(); });
	}
	Component.onCompleted: if (doc.ready) settle()

	// line numbers
	Item {
		id: gutter
		visible: ed.code
		width: ed.code ? numbers.implicitWidth + 30 : 0
		height: parent.height
		clip: true
		Rectangle {
			visible: !!ed.codeEdit && ed.codeEdit.activeFocus
			width: parent.width
			y: ed.pad - flick.contentY + (ed.codeEdit?.cursorRectangle.y ?? 0)
			height: ed.codeEdit?.cursorRectangle.height ?? 0
			color: Qt.alpha(Theme.text, 0.045)
		}
		Text {
			id: numbers
			x: 14
			y: ed.pad - flick.contentY
			property int count: ed.codeEdit?.lineCount ?? 1
			text: { let s = []; for (let k = 1; k <= Math.max(1, count); k++) s.push(k); return s.join("\n"); }
			horizontalAlignment: Text.AlignRight
			color: Qt.alpha(Theme.text, 0.32)
			font { family: AppLook.mono; pixelSize: ed.fontSize }
		}
		Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: AppLook.line }
	}

	Flickable {
		id: flick
		anchors { left: gutter.right; right: parent.right; top: parent.top; bottom: parent.bottom }
		interactive: false
		clip: true
		contentWidth: ed.code ? Math.max(width, column.width + ed.pad * 2) : width
		contentHeight: column.height + ed.pad * 2 + height * 0.35
		onContentYChanged: ed.doc.scrollY = contentY

		// a click under the words puts the cursor at their end
		MouseArea {
			width: flick.contentWidth
			height: flick.contentHeight
			cursorShape: Qt.IBeamCursor
			onPressed: mouse => {
				for (let i = 0; i < ed.doc.blocks.count; i++) {
					const d = rep.itemAt(i);
					if (!d || mouse.y > d.y + column.y + d.height) continue;
					if (ed.doc.blocks.get(i).type !== "text") return; // a memo or picture: its own buttons
					const e = d.part, at = e.positionAt(mouse.x - column.x, mouse.y - column.y - d.y);
					e.forceActiveFocus();
					e.cursorPosition = at;
					return;
				}
				ed.focusBlock(ed.doc.blocks.count - 1, "end");
			}
		}
		// the line the cursor is on, in code
		Rectangle {
			visible: !!ed.codeEdit && ed.codeEdit.activeFocus
			width: flick.contentWidth
			y: column.y + (ed.codeEdit?.cursorRectangle.y ?? 0)
			height: ed.codeEdit?.cursorRectangle.height ?? 0
			color: Qt.alpha(Theme.text, 0.045)
		}

		Column {
			id: column
			x: ed.code ? ed.pad : Math.max(ed.pad, (flick.width - width) / 2)
			y: ed.pad
			width: ed.code ? Math.max(flick.width - ed.pad * 2, (ed.codeEdit?.implicitWidth ?? 0) + 40) : Math.min(flick.width - ed.pad * 2, 780 * ed.zoom)
			spacing: ed.code ? 0 : 16

			Repeater {
				id: rep
				model: ed.doc.blocks
				delegate: Item {
					id: blk
					required property int index
					required property var model
					readonly property Item part: loader.item
					width: column.width
					height: loader.height
					Loader {
						id: loader
						width: parent.width
						sourceComponent: blk.model.type === "text" ? textPart : blk.model.type === "picture" ? picturePart : voicePart
					}

					Component {
						id: textPart
						TextEdit {
							id: edit
							text: blk.model.text
							textFormat: TextEdit.PlainText
							wrapMode: ed.code ? TextEdit.NoWrap : TextEdit.Wrap
							color: Theme.text
							font { family: ed.code ? AppLook.mono : Qt.application.font.family; pixelSize: ed.fontSize }
							selectByMouse: true
							persistentSelection: true
							// words still being said show greyed
							selectionColor: ed.hearEdit === edit ? "transparent" : Qt.alpha(AppLook.accent, 0.45)
							selectedTextColor: ed.hearEdit === edit ? Qt.tint(AppLook.base, Qt.alpha(Theme.text, 0.4)) : Theme.text // solid: a see-through colour is ignored here
							tabStopDistance: metrics.advanceWidth(" ") * 4
							FontMetrics { id: metrics; font: edit.font }
							onTextChanged: if (text !== blk.model.text) ed.doc.setText(blk.index, text)
							onActiveFocusChanged: if (activeFocus) {
								if (ed.activeEdit && ed.activeEdit !== edit && ed.activeEdit.deselect) ed.activeEdit.deselect();
								ed.activeEdit = edit;
								ed.activeIndex = blk.index;
								ed.marked = -1;
								ed.where();
							}
							onCursorPositionChanged: if (activeFocus) {
								ed.doc.cursor = cursorPosition;
								ed.doc.cursorBlock = blk.index;
								ed.where();
							}
							onCursorRectangleChanged: if (activeFocus) ed.follow(edit)
							Keys.onPressed: event => ed.key(edit, blk.index, event)
							Component.onCompleted: if (blk.index === 0) ed.firstEdit = edit
							SyntaxHighlighter {
								textEdit: edit
								definition: ed.doc.language !== "" ? ed.doc.language : "awl Note" // notes show their own marks
								theme: Repository.theme(Theme.light ? "awl Light" : "awl Dark")
							}
							Text {
								visible: ed.doc.blocks.count === 1 && edit.text === "" && ed.doc.ready
								text: ed.code ? "" : "Start writing, or talk: the microphone at the bottom types what you say"
								color: Qt.alpha(Theme.text, 0.35)
								font: edit.font
								width: parent.width
								wrapMode: Text.Wrap
							}
						}
					}
					Component {
						id: voicePart
						NoteVoice {
							doc: ed.doc
							index: blk.index
							block: blk.model
							app: ed.app
							zoom: ed.zoom
							marked: ed.marked === blk.index
						}
					}
					Component {
						id: picturePart
						Item {
							id: pic
							height: frame.height
							HoverHandler { id: over }
							TapHandler { onTapped: { ed.marked = blk.index; ed.forceActiveFocus(); } }
							ClippingRectangle {
								id: frame
								readonly property real natural: img.implicitWidth > 0 ? img.implicitWidth / Theme.scale : 480 // its own size on screen
								width: Math.min(pic.width, natural)
								height: img.implicitWidth > 0 ? width * img.implicitHeight / img.implicitWidth : 200
								radius: 16
								color: AppLook.surface
								Image {
									id: img
									anchors.fill: parent
									source: "file://" + ed.doc.folder + "/" + blk.model.file
									fillMode: Image.PreserveAspectFit
									asynchronous: true
									mipmap: true
								}
							}
							Rectangle {
								anchors.fill: frame
								radius: 16
								color: "transparent"
								border { width: ed.marked === blk.index ? 3 : 1; color: ed.marked === blk.index ? AppLook.accent : AppLook.line }
							}
							Rectangle {
								visible: over.hovered
								anchors { right: frame.right; top: frame.top; margins: 10 }
								width: 38
								height: 38
								radius: 12
								color: Qt.alpha(Theme.light ? "#f6f4fa" : "#16141f", 0.85)
								NoteButton { anchors.centerIn: parent; icon: "trash"; tip: "Take this picture out"; onClicked: ed.doc.removeBlock(blk.index) }
							}
						}
					}
				}
			}
		}
	}

	// a picked memo or picture: Backspace or Delete takes it out
	Keys.onPressed: event => {
		if (app.speechKey(doc, event)) return;
		if (marked >= 0 && (event.key === Qt.Key_Backspace || event.key === Qt.Key_Delete)) {
			const i = marked, keep = doc.blocks.get(i - 1).text.length;
			marked = -1;
			doc.removeBlock(i);
			focusBlock(i - 1, keep);
			event.accepted = true;
		} else if (event.key === Qt.Key_Escape && marked >= 0) {
			marked = -1;
			event.accepted = true;
		}
	}

	// ------------------------------------------------------------ the bar over picked words
	Rectangle {
		id: formatBar
		readonly property Item e: ed.activeEdit
		readonly property bool picked: !ed.code && ed.visible && !!e && e.selectionStart !== undefined && e.selectionStart !== e.selectionEnd
			&& (e.activeFocus || barHover.hovered) && !ed.hearEdit
		property bool settled: false // shown once the picking has stopped for a moment, not while dragging
		readonly property string pick: picked ? e.selectionStart + ":" + e.selectionEnd : ""
		onPickChanged: { if (!barHover.hovered) settled = false; settleTimer.restart(); }
		Timer { id: settleTimer; interval: 260; onTriggered: formatBar.settled = formatBar.picked }
		// where the picked words start and end, in the page
		readonly property var ends: {
			if (!picked) return null;
			flick.contentY; flick.contentX; column.x; ed.zoom; ed.width; e.text;
			const r1 = e.positionToRectangle(e.selectionStart), r2 = e.positionToRectangle(e.selectionEnd);
			const p1 = e.mapToItem(ed, r1.x, r1.y), p2 = e.mapToItem(ed, r2.x, r2.y + r2.height);
			return { x1: p1.x, y1: p1.y, x2: p2.x, y2: p2.y, one: Math.abs(r1.y - r2.y) < 2 };
		}
		visible: picked && settled && !!ends
		z: 40
		width: barRow.width + 12
		height: 44
		radius: 13
		color: Theme.light ? "#ffffff" : "#25222f"
		border { width: 1; color: AppLook.edge }
		x: !ends ? 0 : Math.max(6, Math.min(ed.width - width - 6, (ends.one ? (ends.x1 + ends.x2) / 2 : ends.x1 + 40) - width / 2))
		y: !ends ? 0 : ends.y1 - height - 10 >= 4 ? ends.y1 - height - 10 : Math.min(ed.height - height - 4, ends.y2 + 10)
		HoverHandler { id: barHover }
		Row {
			id: barRow
			anchors.centerIn: parent
			spacing: 2
			NoteButton { text: "B"; textBold: true; textSize: 15; on: ed.marksOn.bold; tip: "Bold: **words** (Ctrl+B)"; onClicked: ed.wrap("bold") }
			NoteButton { text: "I"; textItalic: true; textSize: 15; textFamily: "serif"; on: ed.marksOn.italic; tip: "Italic: *words* (Ctrl+I)"; onClicked: ed.wrap("italic") }
			NoteButton { text: "U"; textUnderline: true; textSize: 15; on: ed.marksOn.underline; tip: ed.markdown ? "Underline: <u>words</u> (Ctrl+U)" : "Underline: __words__ (Ctrl+U)"; onClicked: ed.wrap("underline") }
			NoteButton { text: "S"; textStrike: true; textSize: 15; on: ed.marksOn.strike; tip: "Struck through: ~~words~~ (Ctrl+Shift+X)"; onClicked: ed.wrap("strike") }
			Rectangle { width: 1; height: 22; anchors.verticalCenter: parent.verticalCenter; color: AppLook.line }
			NoteButton { text: "H1"; textBold: true; on: ed.marksOn.h1; tip: "Heading: # at the start of the line (Ctrl+1)"; onClicked: ed.lineMark("# ") }
			NoteButton { text: "H2"; textBold: true; textSize: 12; on: ed.marksOn.h2; tip: "Smaller heading: ## (Ctrl+2)"; onClicked: ed.lineMark("## ") }
			NoteButton { text: "•"; textSize: 17; on: ed.marksOn.list; tip: "Points: - at the start of each line"; onClicked: ed.lineMark("- ") }
			NoteButton { text: "❝"; textSize: 15; on: ed.marksOn.quote; tip: "Quote: > at the start of the line"; onClicked: ed.lineMark("> ") }
			NoteButton { text: "</>"; textFamily: AppLook.mono; textSize: 12; on: ed.marksOn.code; tip: "Code: `words`"; tipLeft: true; onClicked: ed.wrap("code") }
		}
	}

	// the wheel scrolls (Ctrl: makes the words bigger or smaller; Shift: sideways)
	WheelHandler {
		target: null
		acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
		property real zoomTurned: 0 // Ctrl: one size a notch; a touchpad's small steps add up to one
		onWheel: event => {
			const dy = event.pixelDelta.y !== 0 ? event.pixelDelta.y : event.angleDelta.y / 120 * 100;
			const dx = event.pixelDelta.x !== 0 ? event.pixelDelta.x : event.angleDelta.x / 120 * 100;
			if (event.modifiers & Qt.ControlModifier) {
				zoomTurned += event.angleDelta.y;
				const notches = Math.trunc(zoomTurned / 120);
				if (notches !== 0) { zoomTurned -= notches * 120; ed.app.zoomBy(notches > 0 ? 1 : -1); }
				return;
			}
			const sideways = event.modifiers & Qt.ShiftModifier;
			flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height, flick.contentY - (sideways ? 0 : dy)));
			flick.contentX = Math.max(0, Math.min(flick.contentWidth - flick.width, flick.contentX - (sideways ? dy : dx)));
		}
	}

	// how far down it is
	Rectangle {
		visible: flick.contentHeight > flick.height + 1
		anchors.right: parent.right
		anchors.rightMargin: 4
		y: flick.contentY / flick.contentHeight * parent.height
		width: bar.pressed || bar.containsMouse ? 8 : 5
		height: Math.max(40, parent.height * flick.height / flick.contentHeight)
		radius: 4
		color: Qt.alpha(Theme.text, bar.pressed ? 0.4 : 0.2)
		MouseArea {
			id: bar
			anchors { fill: parent; leftMargin: -6; rightMargin: -4 }
			hoverEnabled: true
			property real from: 0
			property real start: 0
			onPressed: mouse => { from = mapToItem(ed, mouse.x, mouse.y).y; start = flick.contentY; }
			onPositionChanged: mouse => {
				if (!pressed) return;
				const dy = mapToItem(ed, mouse.x, mouse.y).y - from;
				flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height, start + dy * flick.contentHeight / ed.height));
			}
		}
	}

	// files dropped here: pictures and sound go into the note, other files open as tabs
	DropArea {
		anchors.fill: parent
		onDropped: drop => {
			if (!drop.hasUrls) return;
			ed.app.dropped(drop.urls.map(u => decodeURIComponent(u.toString().replace(/^file:\/\//, ""))), ed.doc, ed.caret());
			drop.accept(Qt.CopyAction);
		}
	}
}
