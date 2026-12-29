import Quickshell
import Quickshell.Io
import QtQuick
import QtMultimedia

// Files Plus: every file in one list, most used first, found by tags and search instead of folders.
// The top row searches (tags picked there narrow it down), the left side picks tags, the middle
// lists files or shows one of the pages, and the right side tells about the file picked.
AppWindow {
	id: root
	focus: true

	// What is shown
	property string page: "files" // files, viewer, links, tags, rules, smart, space
	onPageChanged: if (page === "files") reload()
	property string view: "all"   // all, recent, untagged, bin, tag:<id>, group:<id>, like:<id>, folder:<path>
	property bool binToo: false    // a search also shows what is in the recycle bin (after the rest)
	property int inBin: 0          // how many more the search finds in the recycle bin
	onBinTooChanged: reload()
	readonly property bool pickedBinned: (file?.binned ?? 0) > 0
	property var filters: []       // tags picked in the search box: { id, name, color }
	property string sort: "prominence"
	property bool grid: false
	property bool showDetails: true
	// A narrow window (two side by side) has room for the list or the details pane, not both: the pane
	// stays away there until it's asked for
	readonly property bool cramped: width < 1000
	property bool detailsAnyway: false
	readonly property bool detailsOn: cramped ? detailsAnyway : showDetails
	property string found: "all"   // narrows a search: all, name, words, picture
	readonly property string query: search.text.trim()

	// What is known
	property int picked: -1        // the file picked (the one the details pane is about)
	// Files chosen together (Ctrl+click, Shift+click, dragging a box): fid -> true. One file chosen is just `picked`.
	property var chosen: ({})
	readonly property var chosenIds: Object.keys(chosen).map(Number)
	readonly property bool many: chosenIds.length > 1
	property int anchorId: -1      // where a Shift+click range starts
	property bool peeking: false   // Space: a quick look at the picked file over the list
	property var chips: []         // the parts of a search understood as filters ("Last week")
	property var typos: ({})       // words typed that were likely meant as others: { fnal: "final" }
	property string sortedBy: "prominence" // how the list is really sorted (a search can say "biggest")
	property string likeName: ""   // "More like this": the picture's name
	property var file: null        // all about it
	property var tagData: ({ tags: [], all: 0, untagged: 0, recent: 0, groups: [], bin: 0 })
	property int total: 0
	property var subfolders: []   // in a folder view: the folders inside it
	property var drive: null      // in a folder view on a drive: { mount, name }
	property alias vaults: vaults // FilesVault.qml
	property bool dots: false     // folder views show dot files and folders (kept by files.py)
	function setDots(on): void {
		backend.ask("engine-set", { key: "showDots", value: on }, m => {
			root.dots = on;
			if (!on && root.view.slice(7).includes("/.")) root.show("folder:" + Quickshell.env("HOME")); else root.reload();
		});
	}
	property int most: 1
	property var expanded: ({})
	property string message: ""
	property bool newTag: false // the tags page opens on a new tag
	ListModel { id: rows }
	readonly property alias rows: rows

	// Every tag, each top tag followed by the tags inside it
	readonly property var tagsInOrder: {
		const all = tagData.tags, out = [];
		const add = t => { out.push(t); for (const k of all) if (k.parent === t.id) add(k); };
		for (const t of all) if (!t.parent) add(t);
		return out;
	}
	readonly property var tagById: {
		const out = {};
		for (const t of tagData.tags) out[t.id] = t;
		return out;
	}

	function viewPath(path: string): void {
		if (!path) return;
		backend.ask("at", { path: path }, m => {
			if (!m.file) { root.say("Files Plus doesn't keep that file"); return; }
			root.view = "all"; root.filters = []; search.text = "";
			root.picked = -1;
			root.open(m.file);
		});
	}
	function revealPath(path: string): void {
		if (!path) return;
		backend.ask("at", { path: path }, m => {
			root.show("folder:" + path.slice(0, path.lastIndexOf("/")));
			if (m.file) Qt.callLater(() => root.select(m.file));
		});
	}
	FilesBackend {
		id: backend
		onReadyChanged: if (ready) {
			root.reload();
			const path = Quickshell.env("AWL_FILES_OPEN") ?? "", how = Quickshell.env("AWL_FILES_HOW") ?? "open";
			if (how === "folder" && path) root.show("folder:" + path);
			else if (how === "show") root.revealPath(path);
			else root.viewPath(path);
		}
		onChanged: root.reload()
	}
	readonly property alias backend: backend

	// ---------------------------------------------------------------- talking to the engine
	function listArgs(offset: int, limit: int): var {
		const tags = filters.map(f => f.id);
		let view = root.view;
		if (view.startsWith("tag:")) { tags.push(+view.slice(4)); view = "all"; }
		return { query: query, tags: tags, view: view, sort: sort, offset: offset, limit: limit, bin: binToo };
	}
	function reload(): void {
		if (!backend.ready) return;
		backend.ask("tags", {}, m => root.tagData = m);
		if (page === "viewer" && rows.count) { if (picked >= 0) fetchDetails(picked); return; } // the order stays put while looking through files
		// "latest": skipped by the engine when a newer one is asked before it's worked out
		backend.ask("list", Object.assign(listArgs(0, Math.max(200, rows.count)), { latest: "list" }), m => {
			if (m.stale) return;
			root.total = m.total ?? 0;
			root.most = m.most ?? 1;
			root.inBin = m.inBin ?? 0;
			root.chips = m.chips ?? [];
			root.typos = m.typos ?? {};
			root.subfolders = m.subfolders ?? [];
			root.drive = m.drive ?? null;
			root.dots = m.dots ?? root.dots;
			root.sortedBy = m.sorted ?? root.sort;
			root.fill(m.files ?? [], 0);
		});
		if (picked >= 0) fetchDetails(picked);
	}
	function more(): void {
		if (rows.count >= total || fetching) return;
		fetching = true;
		backend.ask("list", listArgs(rows.count, 200), m => { root.fill(m.files ?? [], rows.count); root.fetching = false; });
	}
	property bool fetching: false
	// The scroll bar (FileTable) jumping further than what's loaded: loads up to there, in big pieces,
	// then says so with reached(), so the list can go to that file.
	property int wantTo: -1
	signal reached(int index)
	function loadTo(index: int): void {
		wantTo = Math.min(index, total - 1);
		pump();
	}
	function pump(): void {
		if (wantTo < 0 || fetching) return;
		if (rows.count > wantTo) { const at = wantTo; wantTo = -1; reached(at); return; }
		fetching = true;
		backend.ask("list", listArgs(rows.count, Math.min(3000, wantTo - rows.count + 100)), m => {
			const got = m.files ?? [];
			root.fill(got, rows.count);
			root.fetching = false;
			if (!got.length) { const at = Math.min(root.wantTo, rows.count - 1); root.wantTo = -1; root.reached(at); }
			else root.pump();
		});
	}
	function shape(f: var): var {
		return { fid: f.id, name: f.name, ext: f.ext, kind: f.kind, size: f.size, mtime: f.mtime, score: f.score,
			last: f.last, thumb: f.thumb, path: f.path, tagsJson: JSON.stringify(f.tags), found: f.found ?? "", snippet: f.snippet ?? "",
			binned: f.binned ?? 0, origin: f.origin ?? "", day: day(f) };
	}
	// The heading a file goes under when the list is sorted by a date: Today, Yesterday, This week…
	function day(f: var): string {
		const by = sortedBy === "opened" ? "opened" : sortedBy === "modified" || sortedBy === "oldest" ? "changed" : "";
		if (!by || view === "bin") return "";
		const t = by === "opened" ? f.last : f.mtime;
		if (!t) return by === "opened" ? "Never opened" : "";
		const d = new Date(t * 1000), now = new Date();
		const start = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime() / 1000;
		const weekStart = start - ((now.getDay() + 6) % 7) * 86400;
		if (t >= start) return "Today";
		if (t >= start - 86400) return "Yesterday";
		if (t >= weekStart) return "This week";
		if (t >= weekStart - 7 * 86400) return "Last week";
		if (d.getFullYear() === now.getFullYear() && d.getMonth() === now.getMonth()) return "Earlier this month";
		if (d.getFullYear() === now.getFullYear()) return d.toLocaleDateString(Qt.locale(), "MMMM");
		return d.toLocaleDateString(Qt.locale(), "MMMM yyyy");
	}
	// Puts the rows in place, keeping the ones that stay the same so nothing jumps.
	function fill(list: var, from: int): void {
		for (let i = 0; i < list.length; i++) {
			const row = shape(list[i]);
			if (from + i < rows.count) {
				const old = rows.get(from + i);
				if (old.fid !== row.fid || old.tagsJson !== row.tagsJson || old.score !== row.score || old.thumb !== row.thumb
					|| old.name !== row.name || old.snippet !== row.snippet || old.last !== row.last || old.size !== row.size || old.binned !== row.binned || old.day !== row.day)
					rows.set(from + i, row);
			} else rows.append(row);
		}
		if (from === 0 && rows.count > list.length) rows.remove(list.length, rows.count - list.length);
		if (from === 0 && pasted.length) {
			const c = {}; let first = -1;
			for (let i = 0; i < rows.count; i++) { const r = rows.get(i); if (pasted.includes(r.path)) { c[r.fid] = true; if (first < 0) first = i; } }
			pasted = [];
			if (first >= 0) {
				select(rows.get(first).fid);
				chosen = c;
				Qt.callLater(() => table.show(first));
			}
		}
		if (picked < 0 && rows.count && page === "files") select(rows.get(0).fid);
	}
	function fetchDetails(fid: int): void {
		backend.ask("file", { file: fid, latest: "file" }, m => { if (m.stale) return; if (m.file && m.file.id === root.picked) root.file = m.file; else if (!m.file && fid === root.picked) { root.picked = -1; root.file = null; } });
	}
	function select(fid: int): void {
		if (!(chosenIds.length === 1 && chosen[fid])) { const c = {}; if (fid >= 0) c[fid] = true; chosen = c; }
		anchorId = fid;
		if (picked === fid) return;
		picked = fid;
		fetchDetails(fid);
	}
	function indexOf(fid: int): int { for (let i = 0; i < rows.count; i++) if (rows.get(i).fid === fid) return i; return -1; }
	// A click: alone picks one file; Ctrl adds or takes away one; Shift takes every file from the last one clicked.
	function choose(fid: int, mods: int): void {
		if (mods & Qt.ShiftModifier && anchorId >= 0) {
			const a = indexOf(anchorId), b = indexOf(fid);
			if (a >= 0 && b >= 0) {
				const c = (mods & Qt.ControlModifier) ? Object.assign({}, chosen) : {};
				for (let i = Math.min(a, b); i <= Math.max(a, b); i++) c[rows.get(i).fid] = true;
				chosen = c;
				if (picked !== fid) { picked = fid; fetchDetails(fid); }
				return;
			}
		}
		if (mods & Qt.ControlModifier) {
			const c = Object.assign({}, chosen);
			if (picked >= 0 && !Object.keys(c).length) c[picked] = true;
			if (c[fid]) delete c[fid]; else c[fid] = true;
			chosen = c;
			anchorId = fid;
			const left = Object.keys(c).map(Number);
			const next = c[fid] ? fid : left.length ? left[left.length - 1] : -1;
			if (next !== picked) { picked = next; if (next >= 0) fetchDetails(next); else file = null; }
			return;
		}
		select(fid);
	}
	function chooseAll(): void { const c = {}; for (let i = 0; i < rows.count; i++) c[rows.get(i).fid] = true; chosen = c; }
	function chooseNone(): void { if (picked >= 0) { const c = {}; c[picked] = true; chosen = c; } else chosen = {}; }
	// The files an action is for: every file chosen, or the one picked
	function targets(): var { return many ? chosenIds : picked >= 0 ? [picked] : []; }
	function pathsOf(fids: var): var {
		const out = [];
		for (let i = 0; i < rows.count; i++) { const r = rows.get(i); if (fids.includes(r.fid)) out.push(r.path); }
		return out;
	}
	// Takes a part the search understood ("last week") out of the search
	function unsay(at: int, to: int): void { search.text = (query.slice(0, at) + " " + query.slice(to)).replace(/\s+/g, " ").replace(/(\s*,)+/g, ",").replace(/^[\s,]+|[\s,]+$/g, ""); }
	function likeThis(fid: int, name: string): void { likeName = name; search.text = ""; filters = []; show("like:" + fid); }
	// Shows a file in the viewer; one Files Plus can't show opens in the app the computer has for it
	// (`here`: stepping through files in the viewer, which shows even those, without starting apps)
	property bool noApp: false
	function open(fid: int, here: bool): void {
		select(fid);
		backend.ask("open", { file: fid, here: !!here }, m => {
			if (m.error) { root.say(m.error); return; }
			if (m.outside) { root.say(`Files Plus can't show this kind of file, so it's opening in ${m.outside}`); return; }
			root.noApp = !!m.noApp;
			root.page = "viewer";
			fetchDetails(fid);
		});
	}
	function step(by: int): void { // the next or previous file in the list
		for (let i = 0; i < rows.count; i++) if (rows.get(i).fid === picked) {
			const j = Math.max(0, Math.min(rows.count - 1, i + by));
			if (page === "viewer") open(rows.get(j).fid, true);
			else if (extend) { const a = anchorId; choose(rows.get(j).fid, Qt.ShiftModifier); anchorId = a; }
			else select(rows.get(j).fid);
			table.show(j);
			return;
		}
	}
	property bool extend: false // Shift held while stepping with the arrows: the range grows
	function tagFile(fid: int, tag: int, on: bool): void { backend.ask("tag-file", { file: fid, tag: tag, on: on }, () => reload()); }
	function tagMany(fids: var, tag: int, on: bool): void {
		backend.ask("tag-file", { files: fids, tag: tag, on: on }, () => { root.say(`${on ? "Tagged" : "Untagged"} ${fids.length} ${fids.length === 1 ? "file" : "files"}`); reload(); });
	}
	function show(view: string): void {
		root.view = view;
		page = "files";
		picked = -1;
		chosen = {};
		peeking = false;
		file = null;
		reload();
	}
	function copyPath(path: string): void { Quickshell.clipboardText = path; say("Path copied"); }
	function uri(path: string): string { return "file://" + path.split("/").map(encodeURIComponent).join("/"); }
	function copyFile(path: string): void { copyFiles([path]); }
	function copyFiles(paths: var): void { clip(paths, false, "copied"); }
	function cutFiles(paths: var): void { clip(paths, true, "cut"); }
	function clip(paths: var, cut: bool, did: string): void {
		if (!paths.length) return;
		const what = paths.length === 1 ? `“${paths[0].split("/").pop()}”` : `${paths.length} files`;
		backend.ask("clip", { paths: paths, cut: cut }, m => root.say(m.error ? m.error
			: cut ? `${what} cut: open a folder and paste to move ${paths.length === 1 ? "it" : "them"} there`
			: `${what} ${did}: paste into a folder or another app`));
	}
	// The folder shown, or "" (All files, a tag... are in no one place, so nothing can be pasted there)
	readonly property string folderHere: page === "files" && view.startsWith("folder:") ? view.slice(7).replace(/\/$/, "") || "/" : ""
	property bool pasting: false
	property bool slow: false // it takes a while: a note says so until it's done
	onPastingChanged: { slow = false; if (pasting) slowPaste.restart(); else slowPaste.stop(); }
	Timer { id: slowPaste; interval: 400; onTriggered: root.slow = true }
	property var pasted: [] // paths just pasted: chosen once they're in the list
	function pasteHere(): void {
		if (folderHere) pasteInto(folderHere); else say("Open a folder first, then paste into it");
	}
	function pasteInto(folder: string): void {
		if (pasting) { say("Still pasting the last ones"); return; }
		pasting = true;
		backend.ask("paste", { folder: folder }, m => {
			root.pasting = false;
			const n = m.count ?? 0;
			if (n && folder === root.folderHere) { root.pasted = m.paths; root.reload(); }
			if (m.error) root.say((n ? `${n} pasted. ` : "") + m.error);
			else if (!n && m.skipped) root.say(m.skipped === 1 ? "It's already in this folder" : "They're already in this folder");
			else root.say((n === 1 ? `“${m.paths[0].split("/").pop()}”` : `${n} files`) + (m.cut ? " moved to " : " pasted into ") + m.folder);
		});
	}
	// Another window, on its own (a folder: showing it)
	function newWindow(folder: string): void { Quickshell.execDetached([Quickshell.shellPath("scripts/files-plus"), "open"].concat(folder ? [folder] : [])); }
	// Moving to another folder: the folder picker chooses where (starting in the folder shown, or the
	// file's own); the engine moves them and keeps their tags, links and prominence
	function moveTo(fids: var): void {
		if (!fids.length) return;
		const from = view.startsWith("folder:") ? view.slice(7) : (pathsOf(fids)[0] ?? "").replace(/\/[^/]*$/, "");
		pickFolder(fids.length === 1 ? "Move to which folder?" : `Move ${fids.length} files to which folder?`, "Move here", from, folder => {
			root.backend.ask("move", { files: fids, folder: folder }, m => {
				if (m.error && !m.count) { root.say(m.error); return; }
				root.say((m.count === 1 ? "Moved to " : `${m.count} files moved to `) + m.folder + (m.error ? ". " + m.error : ""));
				root.chosen = {};
				root.picked = -1; root.file = null;
				root.reload();
			});
		});
	}
	property var pickThen: null // what to do with the folder picked
	property string movePick: ""
	function pickFolder(title: string, accept: string, from: string, then: var): void {
		if (mover.running) return;
		pickThen = then;
		movePick = (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/awl-files-move-" + Date.now() + ".json";
		const req = { mode: "folder", title: title, accept: accept, app: "Files Plus", folder: from, out: movePick, filters: [], multiple: false };
		mover.environment = { AWL_PICK: JSON.stringify(req) };
		mover.running = true;
	}
	Process {
		id: mover
		command: ["qs", "-p", Quickshell.shellPath("FilePicker.qml")]
		onExited: moveAnswer.reload()
	}
	FileView {
		id: moveAnswer
		path: root.movePick
		printErrors: false
		onLoaded: {
			let a; try { a = JSON.parse(text()); } catch (e) { return; }
			const then = root.pickThen;
			root.pickThen = null;
			if (a.response !== 0 || !a.paths?.length || !then) return;
			Quickshell.execDetached(["rm", "-f", root.movePick]);
			then(decodeURIComponent(a.paths[0]).replace(/^file:\/\//, ""));
		}
	}
	// gio, not xdg-open: outside KDE, xdg-open judges a file by what is in it, so a note (.nt) looks like a zip
	function outside(path: string): void { Quickshell.execDetached(["gio", "open", path]); }
	function openInApp(fid: int): void {
		backend.ask("open-app", { file: fid }, m => { if (m.error) root.say(m.error); else root.say(`Opening in ${m.app}`); });
	}
	function openWith(app: string): void { backend.ask("open-with", { file: picked, app: app }, m => { if (m.error) root.say(m.error); }); }
	// Deleting moves a file to the recycle bin: it keeps its tags, links and prominence until it is deleted for good.
	function toBin(fid: int): void { binMany([fid]); }
	function binMany(fids: var): void {
		const next = neighbour(fids[fids.length - 1]);
		backend.ask("bin", { files: fids }, m => {
			root.say(fids.length === 1 ? "Moved to the recycle bin" : `${m.count} files moved to the recycle bin`);
			root.chosen = {};
			if (root.page === "viewer") root.page = "files";
			root.picked = -1; root.file = null;
			root.reload();
			if (next >= 0) root.select(next);
		});
	}
	// Hiding keeps a file out of every view but Hidden (it isn't locked: vaults are for that)
	function hideMany(fids, on): void {
		backend.ask("hide", { files: fids, on: on }, m => {
			root.say(on ? (m.count === 1 ? "Hidden: find it under Hidden" : `${m.count} files hidden: find them under Hidden`) : (m.count === 1 ? "Shown again" : `${m.count} files shown again`));
			root.chosen = {};
			root.picked = -1; root.file = null;
			root.reload();
		});
	}
	function recover(fids: var): void {
		backend.ask("recover", { files: fids }, m => { root.say(m.count === 1 ? "Recovered" : `${m.count} files recovered`); root.reload(); });
	}
	property var doomed: [] // waiting for "Delete forever" to be confirmed
	function forgetForGood(fids: var): void { doomed = fids; sure.show(fids === "all" ? sureAnchor : sureMiddle); }
	Item { id: sureMiddle; x: (root.width - 300) / 2; y: root.height / 2 - 110; width: 1; height: 1 }
	function neighbour(fid: int): int { // the file after (or before) this one in the list
		for (let i = 0; i < rows.count; i++) if (rows.get(i).fid === fid)
			return i + 1 < rows.count ? rows.get(i + 1).fid : i > 0 ? rows.get(i - 1).fid : -1;
		return -1;
	}
	function say(text: string): void { message = text; quiet.restart(); }
	Timer { id: quiet; interval: 2600; onTriggered: root.message = "" }
	Timer { id: searching; interval: 220; onTriggered: { root.picked = -1; root.reload(); } }
	onQueryChanged: { if (page === "viewer") page = "files"; if (!query && !filters.length) binToo = false; searching.restart(); }
	onFiltersChanged: { if (page === "viewer") page = "files"; picked = -1; reload(); }
	onSortChanged: reload()

	// The music or recording playing; it keeps going while other files are looked at.
	MediaPlayer { id: player; audioOutput: AudioOutput { id: speaker; volume: 0.8 } }
	readonly property alias player: player
	readonly property alias speaker: speaker
	property var playing: null // the file in the player

	Keys.onReleased: event => { if (event.key === Qt.Key_Shift) extend = false; }
	Keys.onPressed: event => {
		extend = !!(event.modifiers & Qt.ShiftModifier);
		if (event.key === Qt.Key_F && (event.modifiers & Qt.ControlModifier)) { search.focusIt(); event.accepted = true; }
		else if (event.key === Qt.Key_A && (event.modifiers & Qt.ControlModifier) && page === "files") { chooseAll(); event.accepted = true; }
		else if (event.key === Qt.Key_C && (event.modifiers & Qt.ControlModifier) && (event.modifiers & Qt.ShiftModifier)) {
			const paths = pathsOf(targets()); // the files chosen, or else the folder shown
			if (paths.length) copyPath(paths.join("\n")); else if (folderHere) copyPath(folderHere);
			event.accepted = true;
		}
		else if (event.key === Qt.Key_C && (event.modifiers & Qt.ControlModifier) && page === "files" && targets().length) { copyFiles(pathsOf(targets())); event.accepted = true; }
		else if (event.key === Qt.Key_X && (event.modifiers & Qt.ControlModifier) && page === "files" && targets().length && !pickedBinned) { cutFiles(pathsOf(targets())); event.accepted = true; }
		else if (event.key === Qt.Key_V && (event.modifiers & Qt.ControlModifier) && page === "files") { pasteHere(); event.accepted = true; }
		else if (event.key === Qt.Key_N && (event.modifiers & Qt.ControlModifier)) { newWindow(folderHere); event.accepted = true; }
		else if (event.key === Qt.Key_Space && page === "files" && (peeking || picked >= 0)) { peeking = !peeking; event.accepted = true; }
		else if (event.key === Qt.Key_Escape) {
			if (peeking) peeking = false;
			else if (many) chooseNone();
			else if (search.text || filters.length) { search.text = ""; filters = []; }
			else if (page !== "files") page = "files";
			else done();
			event.accepted = true;
		} else if (page === "viewer" && (event.key === Qt.Key_Right || event.key === Qt.Key_Left)) { step(event.key === Qt.Key_Right ? 1 : -1); event.accepted = true; }
		else if (page === "files" && (event.key === Qt.Key_Down || event.key === Qt.Key_Up)) { step(event.key === Qt.Key_Down ? (grid ? table.across : 1) : (grid ? -table.across : -1)); event.accepted = true; }
		else if (page === "files" && grid && (event.key === Qt.Key_Right || event.key === Qt.Key_Left)) { step(event.key === Qt.Key_Right ? 1 : -1); event.accepted = true; }
		else if (page === "files" && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && picked >= 0) { peeking = false; open(picked); event.accepted = true; }
		else if (page === "files" && peeking && (event.key === Qt.Key_Right || event.key === Qt.Key_Left)) { step(event.key === Qt.Key_Right ? 1 : -1); event.accepted = true; }
		else if (event.key === Qt.Key_Delete && picked >= 0 && (page === "files" || page === "viewer")) {
			if (pickedBinned) forgetForGood(targets()); else binMany(page === "viewer" ? [picked] : targets());
			event.accepted = true;
		}
	}

	component Flat: Rectangle { // a plain button in the command bar
		id: flat
		property string text
		property string icon
		property color tone: Theme.text
		property bool on: false
		signal clicked
		// a narrow window shows just the icons; the name shows on hover
		readonly property bool tight: bar.tight && icon !== ""
		readonly property real wide: (icon !== "" ? 16 + 7 : 0) + label.implicitWidth + 24
		implicitWidth: row.width + (tight ? 18 : 24)
		height: 34
		radius: 9
		opacity: enabled ? 1 : 0.4
		color: Qt.alpha(Theme.text, on ? 0.14 : hit.pressed ? 0.16 : hit.containsMouse ? 0.08 : 0)
		Row {
			id: row
			anchors.centerIn: parent
			spacing: 7
			Icon { visible: flat.icon !== ""; name: flat.icon; size: 16; color: flat.tone; anchors.verticalCenter: parent.verticalCenter }
			Text { id: label; visible: !flat.tight; text: flat.text; color: flat.tone; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter }
		}
		Rectangle { // its name, while it shows only its icon
			visible: flat.tight && hit.containsMouse
			z: 10
			anchors { top: parent.bottom; topMargin: 4; horizontalCenter: parent.horizontalCenter }
			width: name.implicitWidth + 16
			height: 24
			radius: 7
			color: Theme.deep
			border { width: 1; color: FilesLook.line }
			Text { id: name; anchors.centerIn: parent; text: flat.text; color: Theme.text; font.pixelSize: 12 }
		}
		MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: flat.clicked() }
	}

	// ---------------------------------------------------------------- top row
	Item {
		id: top
		width: parent.width
		height: 62
		// drag the name to move the window; double-click it for full screen
		Item {
			width: 236; height: parent.height
			DragHandler { target: null; onActiveChanged: if (active) root.move() }
			TapHandler { onDoubleTapped: root.toggleFull() }
		}
		Row {
			x: 22
			anchors.verticalCenter: parent.verticalCenter
			spacing: 10
			Icon { name: "folder"; size: 22; color: Theme.slider; anchors.verticalCenter: parent.verticalCenter }
			Text { text: "Files Plus"; color: Theme.text; font { pixelSize: 16; weight: Font.Bold } anchors.verticalCenter: parent.verticalCenter }
		}
		FilesSearch {
			id: search
			app: root
			x: 236 + 10
			width: parent.width - x - 120
			anchors.verticalCenter: parent.verticalCenter
		}
		Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: FilesLook.line }
	}

	// ---------------------------------------------------------------- command bar
	Item {
		id: bar
		anchors.top: top.bottom
		width: parent.width
		height: 50
		z: 2 // the names of icon-only buttons hang below it
		visible: root.page === "files" || root.page === "viewer"
		// Both groups of buttons with their names don't fit: icons only
		function needs(group: Item): real {
			let sum = 0;
			for (const c of group.children) if (c.visible) sum += (c.wide ?? c.width) + group.spacing;
			return sum;
		}
		readonly property bool tight: needs(leftGroup) + needs(rightGroup) + 48 > width
		Row {
			id: leftGroup
			x: 16
			anchors.verticalCenter: parent.verticalCenter
			spacing: 4
			visible: !root.pickedBinned
			// Double-clicking shows a file in Files Plus; Open opens it in its usual app (VLC for a video, ...)
			PillButton {
				height: 34
				text: "Open"
				icon: "play"
				strong: true
				enabled: root.picked >= 0 && !root.many
				onClicked: root.openInApp(root.picked)
			}
			Item { width: 4; height: 1 }
			Flat { id: withButton; text: "Open with"; icon: "open"; enabled: root.file !== null && !root.many; onClicked: withMenu.ask() }
			Flat { id: tagButton; text: "Tag"; icon: "tag"; enabled: root.file !== null; onClicked: root.many ? manyTags.show(tagButton) : details.addTag() }
			Flat { id: linkButton; text: root.many ? "Link together" : "Link"; icon: "link"; enabled: root.file !== null; onClicked: root.many ? linkMany.ask(linkButton) : root.page = "links" }
			Flat { text: "Copy"; icon: "copy"; enabled: root.file !== null; onClicked: root.copyFiles(root.pathsOf(root.targets())) }
			Flat { text: "Paste"; icon: "paste"; visible: root.folderHere !== ""; enabled: !root.pasting; onClicked: root.pasteInto(root.folderHere) }
			Flat { text: root.many ? `Move ${root.chosenIds.length} to…` : "Move to…"; icon: "move"; enabled: root.file !== null; onClicked: root.moveTo(root.targets()) }
			Flat { text: "Rename"; icon: "edit"; enabled: root.file !== null && !root.many; onClicked: details.rename() }
			// in an open vault: take the chosen files back out instead
			Flat {
				id: lockButton
				readonly property var inVault: vaults.vaultAt(root.view)
				text: inVault ? "Take out" : "Lock"
				icon: inVault ? "unlock" : "lock"
				enabled: root.file !== null
				onClicked: inVault ? vaults.takeOut(inVault, root.pathsOf(root.targets()), null) : vaults.lockFiles(root.pathsOf(root.targets()), lockButton)
			}
			Flat { text: root.view === "hidden" ? "Unhide" : "Hide"; icon: root.view === "hidden" ? "eye" : "eye-off"; enabled: root.file !== null; onClicked: root.hideMany(root.targets(), root.view !== "hidden") }
			Flat { text: root.many ? `Delete ${root.chosenIds.length}` : "Delete"; icon: "trash"; tone: Theme.danger; enabled: root.file !== null; onClicked: root.binMany(root.targets()) }
		}
		// A file in the recycle bin can only be recovered or deleted for good
		Row {
			x: 16
			anchors.verticalCenter: parent.verticalCenter
			spacing: 4
			visible: root.pickedBinned
			PillButton { height: 34; text: root.many ? `Recover ${root.chosenIds.length}` : "Recover"; icon: "undo"; strong: true; onClicked: root.recover(root.targets()) }
			Item { width: 4; height: 1 }
			Flat { text: "Delete forever"; icon: "trash"; tone: Theme.danger; onClicked: root.forgetForGood(root.targets()) }
		}
		Row {
			id: rightGroup
			anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
			spacing: 4
			visible: root.page === "files"
			Flat {
				visible: root.view === "bin" && root.total > 0
				text: "Recover all"
				icon: "undo"
				onClicked: { const all = []; for (let i = 0; i < rows.count; i++) all.push(rows.get(i).fid); root.recover(all); }
			}
			Flat {
				id: sureAnchor
				visible: root.view === "bin" && root.total > 0
				text: "Empty the recycle bin"
				icon: "trash"
				tone: Theme.danger
				onClicked: root.forgetForGood("all")
			}
			Flat {
				id: sortButton
				visible: root.view !== "bin"
				readonly property var names: ({ prominence: "Prominence", name: "Name", opened: "Last opened", modified: "Last changed", size: "Size", oldest: "Oldest" })
				text: "Sort: " + names[root.sort]
				icon: "updown"
				on: true
				onClicked: sortMenu.show(sortButton)
			}
			Flat { text: root.grid ? "View: Pictures" : "View: Details"; icon: root.grid ? "grid" : "list"; onClicked: root.grid = !root.grid }
			Flat { text: "Details pane"; icon: "info"; on: root.detailsOn; onClicked: if (root.cramped) root.detailsAnyway = !root.detailsAnyway; else root.showDetails = !root.showDetails }
			Flat { text: "New window"; icon: "window"; onClicked: root.newWindow(root.folderHere) }
		}
		Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: FilesLook.line }
	}

	// Vaults: encrypted folders, opened with a key drive, a fingerprint or a code
	FilesVault { id: vaults; app: root }

	// ---------------------------------------------------------------- left side
	FilesSide {
		id: side
		app: root
		anchors { top: bar.visible ? bar.bottom : top.bottom; bottom: parent.bottom }
		width: 236
	}
	Rectangle { anchors { top: side.top; bottom: parent.bottom; left: side.right } width: 1; color: FilesLook.line }

	// ---------------------------------------------------------------- the middle and right
	Item {
		id: middle
		anchors { left: side.right; leftMargin: 1; right: parent.right; top: bar.visible ? bar.bottom : top.bottom; bottom: parent.bottom }
		readonly property bool withDetails: root.detailsOn && (root.page === "files" || root.page === "viewer")

		Item {
			id: center
			anchors { left: parent.left; top: parent.top; bottom: parent.bottom; right: middle.withDetails ? details.left : parent.right }
			FileTable { id: table; app: root; anchors.fill: parent; visible: root.page === "files" }
			Loader {
				anchors.fill: parent
				active: root.page === "viewer"
				sourceComponent: FileViewer { app: root; file: root.file }
			}
			Loader { anchors.fill: parent; active: root.page === "links"; sourceComponent: FilesLinks { app: root } }
			Loader { anchors.fill: parent; active: root.page === "tags"; sourceComponent: FilesTags { app: root } }
			Loader { anchors.fill: parent; active: root.page === "rules"; sourceComponent: FilesRules { app: root } }
			Loader { anchors.fill: parent; active: root.page === "smart"; sourceComponent: FilesSmart { app: root } }
			Loader { anchors.fill: parent; active: root.page === "space"; sourceComponent: FilesSpace { app: root } }
			// Space: a quick look over the list. ← → (or ↑ ↓) the next file, Space or Esc closes, Enter opens it fully.
			Rectangle {
				id: peek
				anchors.fill: parent
				visible: opacity > 0
				opacity: root.peeking && root.page === "files" ? 1 : 0
				Behavior on opacity { NumberAnimation { duration: Theme.ms(140) } }
				color: Qt.alpha("#000000", 0.45)
				z: 20
				MouseArea { anchors.fill: parent; onClicked: root.peeking = false; onWheel: {} }
				Rectangle {
					anchors { fill: parent; margins: 26 }
					radius: 16
					color: Theme.light ? "#fbfaff" : "#1b1925"
					border { width: 1; color: FilesLook.line }
					clip: true
					MouseArea { anchors.fill: parent }
					Loader {
						anchors { fill: parent; margins: 4 }
						active: root.peeking
						sourceComponent: FileViewer { app: root; file: root.file }
					}
				}
			}
		}
		FileDetails {
			id: details
			app: root
			visible: middle.withDetails && !root.many
			anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
			width: 310
		}
		FilesChosen {
			app: root
			visible: middle.withDetails && root.many
			anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
			width: 310
			onTagging: manyTags.show(tagButton)
			onLinking: from => linkMany.ask(from)
		}
	}

	// Short notes at the bottom: "Path copied"
	Rectangle {
		anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: root.message || root.slow ? 22 : -50 }
		Behavior on anchors.bottomMargin { NumberAnimation { duration: Theme.ms(220); easing.type: Easing.OutCubic } }
		width: note.width + 36
		height: 40
		radius: 20
		color: Theme.text
		z: 40
		Text { id: note; anchors.centerIn: parent; text: root.message || (root.slow ? "Pasting…" : ""); color: Theme.inverse; font { pixelSize: 13; weight: Font.DemiBold } }
	}

	FilesPopup {
		id: sortMenu
		boxWidth: 200
		Column {
			x: 6
			y: 6
			width: 188
			Repeater {
				model: [["prominence", "Prominence"], ["opened", "Last opened"], ["modified", "Last changed"], ["name", "Name"], ["size", "Size"]]
				Rectangle {
					required property var modelData
					width: 188
					height: 36
					radius: 9
					color: Qt.alpha(Theme.text, pick.containsMouse ? 0.1 : 0)
					Text { x: 12; anchors.verticalCenter: parent.verticalCenter; text: modelData[1]; color: Theme.text; font { pixelSize: 13; weight: root.sort === modelData[0] ? Font.DemiBold : Font.Normal } }
					Icon { visible: root.sort === modelData[0]; anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter } name: "check"; size: 15 }
					MouseArea { id: pick; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { root.sort = modelData[0]; sortMenu.hide(); } }
				}
			}
		}
	}
	// A folder right-clicked (one inside the folder shown, or a part of where it is)
	FilesPopup {
		id: folderMenu
		boxWidth: 220
		property string folder: ""
		Column {
			x: 6
			y: 6
			width: 208
			Repeater {
				model: [["window", "Open in a new window"], ["copy", "Copy path"], ["folder", "Copy folder"], ["paste", "Paste into it"]]
				Rectangle {
					required property var modelData
					width: 208
					height: 36
					radius: 9
					color: Qt.alpha(Theme.text, act.containsMouse ? 0.1 : 0)
					Icon { x: 11; anchors.verticalCenter: parent.verticalCenter; name: modelData[0]; size: 15 }
					Text { x: 36; anchors.verticalCenter: parent.verticalCenter; text: modelData[1]; color: Theme.text; font.pixelSize: 13 }
					MouseArea {
						id: act
						anchors.fill: parent
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onClicked: {
							const f = folderMenu.folder, what = modelData[0];
							folderMenu.hide();
							if (what === "window") root.newWindow(f);
							else if (what === "copy") root.copyPath(f);
							else if (what === "folder") root.copyFiles([f]);
							else root.pasteInto(f);
						}
					}
				}
			}
		}
		onClosed: root.forceActiveFocus()
	}
	function folderAsk(folder: string, from: Item): void { folderMenu.folder = folder; folderMenu.show(from); }
	// "Open with": the apps that open this kind of file, the usual one first
	FilesPopup {
		id: withMenu
		boxWidth: 260
		property var apps: []
		property bool asking: false
		function ask(): void {
			apps = []; asking = true;
			show(withButton);
			root.backend.ask("apps", { file: root.picked }, m => { withMenu.apps = m.apps ?? []; withMenu.asking = false; });
		}
		Column {
			x: 6
			y: 6
			width: 248
			Text { visible: withMenu.asking; x: 12; height: 36; verticalAlignment: Text.AlignVCenter; text: "Looking…"; color: Theme.textDim; font.pixelSize: 13 }
			Text { visible: !withMenu.asking && withMenu.apps.length === 0; x: 12; width: 230; height: 44; wrapMode: Text.Wrap; verticalAlignment: Text.AlignVCenter; text: "No app says it opens this kind of file."; color: Theme.textDim; font.pixelSize: 13 }
			Repeater {
				model: withMenu.apps
				Rectangle {
					required property var modelData
					width: 248
					height: 40
					radius: 9
					color: Qt.alpha(Theme.text, appHit.containsMouse ? 0.1 : 0)
					Image {
						id: appIcon
						x: 10
						anchors.verticalCenter: parent.verticalCenter
						width: 22; height: 22
						sourceSize: Qt.size(44, 44)
						source: modelData.icon ? (modelData.icon.startsWith("/") ? "file://" + modelData.icon : Quickshell.iconPath(modelData.icon, true)) : ""
					}
					Text {
						x: 42
						width: 150
						anchors.verticalCenter: parent.verticalCenter
						text: modelData.name
						elide: Text.ElideRight
						color: Theme.text
						font.pixelSize: 13
					}
					Text { visible: modelData.usual; anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter } text: "usual"; color: Theme.textDim; font.pixelSize: 11 }
					MouseArea { id: appHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { root.openWith(modelData.file); withMenu.hide(); } }
				}
			}
		}
	}

	// "Link together": every file chosen becomes one group (in the side list), each linked to each
	function linkTogether(group: int, name: string): void {
		backend.ask("link-many", { files: chosenIds, group: group, name: name }, m => {
			if (m.error) { root.say(m.error); return; }
			root.say(`${chosenIds.length} files linked as “${m.name}”`);
			root.reload();
		});
		linkMany.hide();
	}
	FilesPopup {
		id: linkMany
		boxWidth: 300
		function ask(from: Item): void { linkName.text = ""; show(from); linkName.take(); }
		Column {
			x: 14
			y: 12
			width: 272
			spacing: 10
			Text { text: `Link ${root.chosenIds.length} files together`; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
			Text { width: parent.width; wrapMode: Text.Wrap; text: "They become a group in the side list, and each shows the others under Linked to."; color: Theme.textDim; font.pixelSize: 12 }
			Field { id: linkName; width: parent.width; height: 36; hint: "Name the group (like “Trip photos”)"; icon: "link"; onAccepted: root.linkTogether(0, text) }
			PillButton { height: 32; text: "Link them"; strong: true; onClicked: root.linkTogether(0, linkName.text) }
			Text { visible: root.tagData.groups.length > 0; text: "Or add them to a group"; color: Theme.textDim; font.pixelSize: 12 }
			Repeater {
				model: root.tagData.groups.slice(0, 6)
				Rectangle {
					required property var modelData
					width: parent.width
					height: 32
					radius: 9
					color: Qt.alpha(Theme.text, groupHit.containsMouse ? 0.1 : 0)
					Icon { x: 8; anchors.verticalCenter: parent.verticalCenter; name: "link"; size: 14; color: Theme.textDim }
					Text { x: 30; anchors.verticalCenter: parent.verticalCenter; text: modelData.name; color: Theme.text; font.pixelSize: 13 }
					Text { anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter } text: modelData.count; color: Theme.textDim; font.pixelSize: 11 }
					MouseArea { id: groupHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.linkTogether(modelData.id, "") }
				}
			}
			Item { width: 1; height: 2 }
		}
	}

	// Tags for every file chosen: a tick when they all have it, a dash when some do
	FilesPopup {
		id: manyTags
		boxWidth: 280
		onClosed: manyFind.text = ""
		property var have: ({}) // tag id -> how many of the chosen files have it
		onVisibleChanged: if (visible) {
			const n = {}, c = root.chosenIds;
			for (let i = 0; i < rows.count; i++) {
				const r = rows.get(i);
				if (c.includes(r.fid)) for (const t of JSON.parse(r.tagsJson)) n[t.id] = (n[t.id] ?? 0) + 1;
			}
			have = n;
		}
		Column {
			x: 6
			y: 6
			width: 268
			spacing: 4
			Text { x: 8; height: 26; verticalAlignment: Text.AlignVCenter; text: `Tags for ${root.chosenIds.length} files`; color: Theme.textDim; font.pixelSize: 12 }
			Field { id: manyFind; width: parent.width; height: 36; hint: "Find a tag"; icon: "search" }
			Flickable {
				width: parent.width
				height: Math.min(manyList.height, 300)
				contentHeight: manyList.height
				clip: true
				Column {
					id: manyList
					width: parent.width
					Repeater {
						model: root.tagsInOrder.filter(t => t.name.toLowerCase().includes(manyFind.text.trim().toLowerCase()))
						Rectangle {
							id: manyRow
							required property var modelData
							readonly property int n: manyTags.have[modelData.id] ?? 0
							readonly property bool all: n >= root.chosenIds.length
							width: manyList.width
							height: 34
							radius: 9
							color: Qt.alpha(Theme.text, manyHit.containsMouse ? 0.1 : 0)
							Rectangle { x: modelData.parent ? 26 : 12; anchors.verticalCenter: parent.verticalCenter; width: 10; height: 10; radius: 5; color: modelData.color }
							Text { x: modelData.parent ? 46 : 32; anchors.verticalCenter: parent.verticalCenter; text: modelData.name; color: Theme.text; font.pixelSize: 13 }
							Text { visible: manyRow.n > 0 && !manyRow.all; anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter } text: `${manyRow.n} of ${root.chosenIds.length}`; color: Theme.textDim; font.pixelSize: 11 }
							Icon { visible: manyRow.all; anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter } name: "check"; size: 15; color: Theme.slider }
							MouseArea {
								id: manyHit
								anchors.fill: parent
								hoverEnabled: true
								cursorShape: Qt.PointingHandCursor
								onClicked: {
									root.tagMany(root.chosenIds, modelData.id, !manyRow.all);
									const h = Object.assign({}, manyTags.have);
									h[modelData.id] = manyRow.all ? 0 : root.chosenIds.length;
									manyTags.have = h;
								}
							}
						}
					}
				}
			}
			Rectangle {
				visible: manyFind.text.trim() !== "" && !root.tagData.tags.some(t => t.name.toLowerCase() === manyFind.text.trim().toLowerCase())
				width: parent.width
				height: 36
				radius: 9
				color: Qt.alpha(Theme.slider, makeMany.containsMouse ? 0.3 : 0.18)
				Text { anchors.centerIn: parent; text: "Make the tag “" + manyFind.text.trim() + "”"; color: Theme.text; font.pixelSize: 13 }
				MouseArea {
					id: makeMany
					anchors.fill: parent
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onClicked: root.backend.ask("tag-save", { name: manyFind.text.trim() }, m => { if (m.tag) root.tagMany(root.chosenIds, m.tag, true); manyFind.text = ""; })
				}
			}
		}
	}

	// "Delete forever?" There is no way back from this one.
	FilesPopup {
		id: sure
		boxWidth: 300
		Column {
			x: 18
			y: 16
			width: 264
			spacing: 12
			bottomPadding: 16
			Text {
				width: parent.width
				wrapMode: Text.Wrap
				text: root.doomed === "all" ? `Delete all ${root.tagData.bin} files in the recycle bin forever?` : root.doomed.length === 1 ? "Delete this file forever?" : `Delete ${root.doomed.length} files forever?`
				color: Theme.text
				font { pixelSize: 14; weight: Font.DemiBold }
			}
			Text { width: parent.width; wrapMode: Text.Wrap; text: "They can't be recovered after this, and their tags and links go too."; color: Theme.textDim; font.pixelSize: 12 }
			Row {
				spacing: 8
				PillButton {
					height: 32
					text: "Delete forever"
					strong: true
					onClicked: {
						const all = root.doomed === "all";
						root.backend.ask("forget-for-good", all ? { all: true } : { files: root.doomed }, m => {
							root.say(m.count === 1 ? "Deleted forever" : `${m.count} files deleted forever`);
							root.picked = -1; root.file = null; root.reload();
						});
						sure.hide();
					}
				}
				PillButton { height: 32; text: "Keep"; onClicked: sure.hide() }
			}
		}
	}

	// For scripts: qs -p ~/.config/quickshell/awl/FilesApp.qml ipc call files go tags
	IpcHandler {
		target: "files"
		function go(page: string): void { root.page = page; }
		function find(words: string): void { search.text = words; }
		function pick(row: int): void { if (row < rows.count) root.select(rows.get(row).fid); }
		function open(row: int): void { if (row < rows.count) root.open(rows.get(row).fid); }
		function wall(on: bool): void { root.grid = on; }
		// files-plus open FILE: shows the file in the viewer
		function view(path: string): void { root.viewPath(path); }
		// files-plus show FILE ("show in folder"), and a folder opened in Files Plus
		function reveal(path: string): void { root.revealPath(path); }
		function folder(path: string): void { root.show("folder:" + path); }
	}
	readonly property alias popupLayer: layer
	Item { id: layer; anchors.fill: parent; z: 60 } // where the other parts open their boxes
}
