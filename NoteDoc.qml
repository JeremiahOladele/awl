import Quickshell
import Quickshell.Io
import QtQuick
import org.kde.syntaxhighlighting

// One tab of Notes: a file, or a note not saved anywhere yet. It is a list of blocks: words, voice
// memos and pictures. A plain file is one block of words; a note (.nt) can hold the rest, and its
// voice memos and pictures are kept in `folder` while it is open (scripts/notes.py).
QtObject {
	id: doc
	required property string uid
	required property string folder
	property string path: ""
	property string language: "" // how its code is coloured; "" = plain words
	property bool languagePicked: false // chosen by hand, not from the file's name
	property bool dirty: false
	property bool ready: false
	property bool busy: false // a note opening or saving
	property bool changedOnDisk: false
	property bool gone: false // its file was removed while it was open
	property string problem: ""
	property string savedText: "" // what the file held when last read or written
	property string diskText: ""
	property int extras: 0 // voice memos and pictures in it
	property int cursor: 0
	property int cursorBlock: 0
	property real scrollY: 0
	property bool restored: false // its blocks came from the last session

	readonly property string name: path === "" ? "Untitled" : path.slice(path.lastIndexOf("/") + 1)
	readonly property string ext: name.includes(".") ? name.slice(name.lastIndexOf(".") + 1).toLowerCase() : ""
	readonly property bool isNote: ext === "nt"
	readonly property bool code: language !== "" && language !== "Markdown"
	readonly property string helper: Quickshell.shellPath("scripts/notes.py")
	property ListModel blocks: ListModel {}

	signal changed // something the session should keep
	signal reloading // its words are about to be replaced from the file
	signal reloaded
	signal said(string text)
	signal needsSpeech // speech to words isn't set up
	signal saveDone(string path)

	function textBlock(t: string): var {
		return { type: "text", text: t, file: "", seconds: 0, peaks: "[]", transcript: "", state: "" };
	}
	function asRow(b: var): var {
		return { type: b.type, text: b.text ?? "", file: b.file ?? "", seconds: b.seconds ?? 0,
			peaks: typeof b.peaks === "string" ? b.peaks : JSON.stringify(b.peaks ?? []), transcript: b.transcript ?? "", state: "" };
	}
	// Words before and after every voice memo and picture, never two blocks of words in a row
	function setBlocks(list: var): void {
		const rows = [];
		for (const b of list ?? []) {
			if (b.type !== "text" && b.type !== "voice" && b.type !== "picture") continue;
			const last = rows[rows.length - 1];
			if (b.type === "text" && last?.type === "text") last.text += (last.text && b.text ? "\n" : "") + b.text;
			else {
				if (b.type !== "text" && (!last || last.type !== "text")) rows.push(textBlock(""));
				rows.push(asRow(b));
			}
		}
		if (!rows.length || rows[rows.length - 1].type !== "text") rows.push(textBlock(""));
		blocks.clear();
		for (const r of rows) blocks.append(r);
		extras = rows.filter(r => r.type !== "text").length;
	}
	function blockList(): var {
		const out = [];
		for (let i = 0; i < blocks.count; i++) {
			const b = blocks.get(i);
			if (b.type === "text") out.push({ type: "text", text: b.text });
			else if (b.type === "voice") out.push({ type: "voice", file: b.file, seconds: b.seconds, peaks: JSON.parse(b.peaks || "[]"), transcript: b.transcript });
			else if (b.type === "picture") out.push({ type: "picture", file: b.file });
		}
		return out;
	}
	function plainText(): string {
		const out = [];
		for (let i = 0; i < blocks.count; i++) if (blocks.get(i).type === "text") out.push(blocks.get(i).text);
		return out.join("\n");
	}
	function touch(): void {
		dirty = extras > 0 || isNote || path === "" ? true : plainText() !== savedText;
		if (path === "" && extras === 0 && plainText() === "") dirty = false;
		changed();
	}
	function setText(i: int, t: string): void {
		if (i < blocks.count && blocks.get(i).text !== t) { blocks.setProperty(i, "text", t); touch(); }
	}
	function setTranscript(i: int, t: string): void {
		if (i < blocks.count && blocks.get(i).transcript !== t) { blocks.setProperty(i, "transcript", t); touch(); }
	}
	// Puts a voice memo or picture into block i's words at `pos`; returns where it went
	function insertAt(i: int, pos: int, b: var): int {
		if (i < 0 || i >= blocks.count || blocks.get(i).type !== "text") { i = blocks.count - 1; pos = blocks.get(i).text.length; }
		const t = blocks.get(i).text;
		blocks.setProperty(i, "text", t.slice(0, pos).replace(/\n$/, ""));
		blocks.insert(i + 1, asRow(b));
		blocks.insert(i + 2, textBlock(t.slice(pos).replace(/^\n/, "")));
		extras++;
		touch();
		return i + 1;
	}
	// Takes out a voice memo or picture, joining the words around it
	function removeBlock(i: int): void {
		if (i <= 0 || i >= blocks.count - 1 || blocks.get(i).type === "text") return;
		const before = blocks.get(i - 1).text, after = blocks.get(i + 1).text;
		blocks.setProperty(i - 1, "text", before + (before && after ? "\n" : "") + after);
		blocks.remove(i, 2);
		extras--;
		touch();
	}
	// The words of a memo put into the note, under it
	function wordsBelow(i: int): void {
		const w = blocks.get(i)?.transcript ?? "";
		if (!w || i + 1 >= blocks.count) return;
		const after = blocks.get(i + 1).text;
		blocks.setProperty(i + 1, "text", w + (after ? "\n" + after : ""));
		touch();
	}
	function indexOfFile(file: string): int {
		for (let i = 0; i < blocks.count; i++) if (blocks.get(i).file === file && blocks.get(i).type !== "text") return i;
		return -1;
	}

	function detect(): string {
		if (path === "" || isNote) return "";
		const d = Repository.definitionForFileName(name);
		if (d && d.name && d.name !== "None") return d.name;
		const first = (blocks.count ? blocks.get(0).text : "").split("\n", 1)[0];
		if (first.startsWith("#!")) {
			for (const [word, lang] of [["python", "Python"], ["bash", "Bash"], ["zsh", "Zsh"], ["fish", "Fish"], ["node", "JavaScript"], ["lua", "Lua"], ["perl", "Perl"], ["ruby", "Ruby"], ["sh", "Bash"]])
				if (first.includes(word)) return lang;
		}
		return "";
	}

	// ------------------------------------------------------------ reading
	function load(): void {
		problem = ""; changedOnDisk = false; gone = false;
		if (path === "") { if (!restored) setBlocks([]); ready = true; return; }
		if (isNote) {
			if (restored) { ready = true; return; }
			busy = true;
			opener.running = true;
		}
		// a plain file is read by `file` as soon as it has its path
	}
	property FileView file: FileView {
		path: doc.path !== "" && !doc.isNote ? doc.path : ""
		watchChanges: true
		printErrors: false
		onFileChanged: reload()
		onLoaded: {
			const t = text();
			if (t.indexOf("\u0000") >= 0) { doc.problem = "This file isn't words, so Notes can't show it."; doc.ready = true; return; }
			doc.gone = false;
			if (!doc.ready) {
				doc.savedText = t;
				if (!doc.restored) doc.setBlocks([{ type: "text", text: t }]);
				if (!doc.languagePicked) doc.language = doc.detect();
				doc.ready = true;
				doc.touch();
				return;
			}
			if (t === doc.savedText) return; // its own save, or nothing new
			if (doc.dirty) { doc.diskText = t; doc.changedOnDisk = true; return; }
			doc.savedText = t;
			doc.reloading();
			doc.blocks.setProperty(0, "text", t);
			doc.reloaded();
		}
		onLoadFailed: error => {
			if (doc.ready) { doc.gone = true; doc.dirty = true; return; }
			doc.problem = error === FileViewError.FileNotFound ? "This file isn't there any more." : "Notes can't read this file.";
			doc.ready = true;
		}
		onSaved: doc.finishSave(doc.path)
		onSaveFailed: error => doc.said("It couldn't be saved: " + (error === FileViewError.PermissionDenied ? "this place can't be written to." : "something went wrong."))
	}
	// Takes the file's own words, dropping the ones typed here
	function takeDisk(): void {
		savedText = diskText;
		changedOnDisk = false;
		dirty = false;
		reloading();
		blocks.setProperty(0, "text", diskText);
		reloaded();
		changed();
	}
	function keepMine(): void { changedOnDisk = false; }

	property Process opener: Process {
		command: ["python3", doc.helper, "open", doc.path, doc.folder]
		stdout: StdioCollector {
			onStreamFinished: {
				let m = {};
				try { m = JSON.parse(text.trim().split("\n").pop()); } catch (e) {}
				doc.busy = false;
				if (m.error || !m.blocks) { doc.problem = m.error || "This note can't be opened."; doc.setBlocks([]); }
				else doc.setBlocks(m.blocks);
				doc.ready = true;
				doc.dirty = false;
				doc.changed();
			}
		}
	}

	// ------------------------------------------------------------ saving
	// Saves it as `to` (its own path for a plain save). A note keeps everything; a file of words
	// can't hold voice memos or pictures, so then a copy is made with the memos as words and the
	// pictures beside it, and this stays as it was.
	property string saving: ""
	function saveTo(to: string): void {
		const toExt = to.includes(".") ? to.slice(to.lastIndexOf(".") + 1).toLowerCase() : "";
		if (toExt === "nt" || extras > 0 || !code && (toExt === "html" || toExt === "htm")) { // a web page shows the marks as they look
			saving = to;
			busy = true;
			saver.command = ["python3", helper, "save", to];
			saver.running = true;
			return;
		}
		const t = plainText();
		if (to === path) { savedText = t; file.setText(t); return; }
		writer.path = to;
		writer.setText(t);
	}
	property FileView writer: FileView {
		blockWrites: true
		printErrors: false
		preload: false
		onSaved: {
			doc.savedText = doc.plainText();
			doc.path = path;
			if (!doc.languagePicked) doc.language = doc.detect();
			doc.finishSave(path);
		}
		onSaveFailed: error => doc.said("It couldn't be saved: " + (error === FileViewError.PermissionDenied ? "this place can't be written to." : "something went wrong."))
	}
	function finishSave(to: string): void {
		dirty = false;
		gone = false;
		changedOnDisk = false;
		changed();
		said("Saved");
		saveDone(to);
	}
	property Process saver: Process {
		stdinEnabled: true
		onRunningChanged: if (running) write(JSON.stringify({ blocks: doc.blockList(), dir: doc.folder }) + "\n")
		stdout: SplitParser {
			onRead: line => {
				let m;
				try { m = JSON.parse(line); } catch (e) { return; }
				if (m.error) { doc.busy = false; doc.said("It couldn't be saved: " + m.error); return; }
				if (!m.done) return;
				doc.busy = false;
				if (m.done.toLowerCase().endsWith(".nt")) {
					doc.path = m.done;
					doc.language = "";
					doc.finishSave(m.done);
				} else {
					const name = m.done.slice(m.done.lastIndexOf("/") + 1);
					const aside = (m.extra ?? []).map(p => p.slice(p.lastIndexOf("/") + 1));
					doc.said(`Saved a copy as ${name}` + (aside.length ? `, with its pictures and recordings in “${aside[0]}”` : "") + ". This note stays as it is.");
					doc.changed();
				}
			}
		}
	}

	// ------------------------------------------------------------ speech to words
	property var waiting: [] // files of voice memos to turn into words, in turn
	function transcribe(i: int): void {
		const b = blocks.get(i);
		if (!b || b.type !== "voice" || b.state === "working") return;
		blocks.setProperty(i, "state", "working");
		waiting = waiting.concat([b.file]);
		nextWords();
	}
	function nextWords(): void {
		if (listener.running || !waiting.length) return;
		listener.file = waiting[0];
		waiting = waiting.slice(1);
		listener.command = ["python3", helper, "transcribe", folder + "/" + listener.file];
		listener.running = true;
	}
	property Process listener: Process {
		property string file
		stdout: StdioCollector {
			onStreamFinished: {
				let m = {};
				try { m = JSON.parse(text.trim().split("\n").pop()); } catch (e) { m = { error: "It couldn't be turned into words." }; }
				const i = doc.indexOfFile(doc.listener.file);
				if (i >= 0) {
					doc.blocks.setProperty(i, "state", "");
					if (m.text !== undefined) {
						doc.setTranscript(i, m.text || "");
						if (!m.text) doc.said("No words were made out in that memo.");
					}
				}
				if (m.error) {
					if (/whisper|model/i.test(m.error)) { doc.waiting = []; doc.needsSpeech(); }
					doc.said(m.error);
				}
				Qt.callLater(doc.nextWords);
			}
		}
	}

	// ------------------------------------------------------------ the session
	function keep(): var {
		const k = { uid: uid, path: path, language: language, picked: languagePicked, dirty: dirty, cursor: cursor, cursorBlock: cursorBlock, scrollY: scrollY };
		if (dirty || path === "") k.blocks = blockList();
		if (k.blocks && isNote) k.dirty = true;
		return k;
	}
	function restore(k: var): void {
		languagePicked = !!k.picked;
		if (k.picked || !k.path) language = k.language ?? "";
		cursor = k.cursor ?? 0;
		cursorBlock = k.cursorBlock ?? 0;
		scrollY = k.scrollY ?? 0;
		if (k.blocks) { setBlocks(k.blocks); restored = true; dirty = !!k.dirty; }
		path = k.path ?? "";
		load();
		if (k.blocks) dirty = !!k.dirty || path === "" && plainText() !== "";
	}
}
