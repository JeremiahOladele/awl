import Quickshell
import Quickshell.Io
import QtQuick
import org.kde.syntaxhighlighting

// Notes, awl's notepad (a built-in app: AppWindow). Tabs of files and notes: words, code coloured
// by its language, voice memos, pictures, and speech typed as words. Nothing is lost when it
// closes: every tab, saved or not, comes back next time (~/.local/state/awl/notes).
//   Ctrl+N new · Ctrl+O open · Ctrl+S save · Ctrl+Shift+S save as · Ctrl+W close the tab
//   Ctrl+Tab next tab · Ctrl+F find · Ctrl+H replace · Ctrl+= / Ctrl+- size · Ctrl+0 back to normal
//   Ctrl+Shift+M voice memo · Ctrl+Shift+D dictate (speech to words)
AppWindow {
	id: root
	barHeight: 54
	title: "Notes"

	readonly property string home: Quickshell.env("HOME")
	readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || home + "/.local/state") + "/awl/notes"
	readonly property string runDir: Quickshell.env("XDG_RUNTIME_DIR") || "/tmp"
	readonly property string helper: Quickshell.shellPath("scripts/notes.py")
	property var byUid: ({})
	property var editorOf: ({})
	property int current: -1
	property var doc: null
	readonly property var editor: doc ? editorOf[doc.uid] ?? null : null
	property real zoom: 1
	property bool ready: false

	ListModel { id: tabs } // { uid }
	Component { id: docMaker; NoteDoc {} }
	Component { id: editorMaker; NoteEditor {} }

	// ------------------------------------------------------------ tabs
	function newUid(): string { return Date.now().toString(36) + Math.random().toString(36).slice(2, 7); }
	function makeDoc(uid: string): var {
		const d = docMaker.createObject(root, { uid: uid, folder: stateDir + "/work/" + uid });
		d.changed.connect(keepSoon);
		d.said.connect(say);
		d.needsSpeech.connect(() => speechCard.show());
		d.saveDone.connect(p => saved(d, p));
		byUid[uid] = d;
		editorOf[uid] = editorMaker.createObject(body, { doc: d, app: root, width: Qt.binding(() => body.width), height: Qt.binding(() => body.height), zoom: Qt.binding(() => root.zoom) });
		return d;
	}
	function show(i: int): void {
		current = Math.max(-1, Math.min(i, tabs.count - 1));
		doc = current >= 0 ? byUid[tabs.get(current).uid] : null;
		Qt.callLater(() => { if (root.editor && root.doc?.ready) root.editor.focusCaret(); });
		keepSoon();
	}
	function newNote(): void {
		const d = makeDoc(newUid());
		d.load();
		tabs.append({ uid: d.uid });
		show(tabs.count - 1);
	}
	function blank(d: var): bool { return !!d && d.path === "" && d.extras === 0 && d.plainText() === ""; }
	function openPath(p: string): void {
		if (!p) return;
		for (let i = 0; i < tabs.count; i++) if (byUid[tabs.get(i).uid].path === p) { show(i); return; }
		const d = makeDoc(newUid());
		d.path = p;
		d.load();
		// an empty new tab in front gives its place to the file
		if (blank(doc) && !doc.dirty) { const old = current; tabs.insert(old + 1, { uid: d.uid }); drop(old, false); show(old); }
		else { tabs.insert(current + 1, { uid: d.uid }); show(current + 1); }
	}
	function closeTab(i: int): void {
		const d = byUid[tabs.get(i).uid];
		if (d.dirty && !blank(d)) { show(i); asking = d; return; }
		drop(i, true);
	}
	function drop(i: int, refill: bool): void {
		const d = byUid[tabs.get(i).uid];
		if (recordDoc === d) stopRecording();
		tabs.remove(i);
		delete byUid[d.uid];
		const e = editorOf[d.uid];
		delete editorOf[d.uid];
		if (doc === d) doc = null;
		e.destroy();
		d.destroy(1000);
		Quickshell.execDetached(["rm", "-rf", "--", d.folder]); // its own work folder, made by Notes
		if (refill) { if (tabs.count === 0) newNote(); else show(Math.min(i, tabs.count - 1)); }
	}
	function step(by: int): void { if (tabs.count) show((current + by + tabs.count) % tabs.count); }
	function zoomBy(n: int): void { zoom = n === 0 ? 1 : Math.max(0.6, Math.min(2.4, Math.round((zoom + n * 0.1) * 10) / 10)); }

	// ------------------------------------------------------------ messages
	property string message: ""
	function say(text: string): void { message = text; quiet.restart(); }
	Timer { id: quiet; interval: 5000; onTriggered: root.message = "" }

	// ------------------------------------------------------------ the file picker (FilePicker.qml)
	property string pickFile: ""
	property var pickDone: null
	function pick(req: var, done: var): void {
		pickFile = runDir + "/awl-notes-pick-" + Date.now() + ".json";
		req.out = pickFile;
		req.app = "Notes";
		picker.environment = { AWL_PICK: JSON.stringify(req) };
		pickDone = done;
		picker.running = true;
	}
	function local(p: string): string { return decodeURIComponent(p.replace(/^file:\/\//, "")); }
	function folderOf(d: var): string {
		return d && d.path !== "" ? d.path.slice(0, d.path.lastIndexOf("/")) : home + "/Documents";
	}
	Process {
		id: picker
		command: ["qs", "-p", Quickshell.shellPath("FilePicker.qml")]
		onExited: answer.reload()
	}
	FileView {
		id: answer
		path: root.pickFile
		printErrors: false
		onLoaded: {
			let a;
			try { a = JSON.parse(text()); } catch (e) { return; }
			Quickshell.execDetached(["rm", "-f", "--", path]);
			const done = root.pickDone;
			root.pickDone = null;
			if (a.response === 0 && a.paths?.length && done) done(a);
		}
	}
	function openFiles(): void {
		pick({ mode: "open", title: "Open files in Notes", multiple: true, filters: [], folder: folderOf(doc) },
			a => a.paths.forEach(p => openPath(local(p))));
	}

	// ------------------------------------------------------------ saving
	readonly property var kinds: [
		{ name: "Note: keeps voice memos and pictures (.nt)", exts: ["nt"] },
		{ name: "Plain text (.txt)", exts: ["txt"] },
		{ name: "Markdown (.md)", exts: ["md"] },
		{ name: "Web page (.html)", exts: ["html"] },
		{ name: "Any kind: the name I type", exts: [] }
	]
	property var closing: null // a tab to close once it's saved
	function save(d: var): void {
		d = d || doc;
		if (!d || d.busy) return;
		if (d.path === "" || d.extras > 0 && !d.isNote) saveAs(d); // words alone can't hold memos: ask where
		else d.saveTo(d.path);
	}
	function saveAs(d: var): void {
		d = d || doc;
		if (!d) return;
		const notey = d.extras > 0 || d.isNote;
		const first = d.plainText().split("\n").find(l => l.trim() !== "") ?? "";
		const stem = d.path !== "" ? d.name.replace(/\.[^.]*$/, "") : first.trim().replace(/[\/\\:*?"<>|#]+/g, "").slice(0, 40).trim() || "Note";
		const filter = notey ? 0 : d.path !== "" && d.ext !== "" && d.ext !== "txt" ? 4 : 1;
		const name = filter === 4 ? d.name : stem + "." + kinds[filter].exts[0];
		pick({ mode: "save", title: d.path === "" ? "Save the note" : "Save a copy as", name: name, filters: kinds, filter: filter, folder: folderOf(d) }, a => {
			let to = local(a.paths[0]);
			const ext = kinds[a.filter ?? filter]?.exts?.[0];
			if (ext && !/\.[^\/.]+$/.test(to.slice(to.lastIndexOf("/") + 1))) to += "." + ext;
			d.saveTo(to);
		});
	}
	function saved(d: var, p: string): void {
		keepSoon();
		if (closing === d) { closing = null; const i = indexOf(d); if (i >= 0) drop(i, true); }
	}
	function indexOf(d: var): int {
		for (let i = 0; i < tabs.count; i++) if (tabs.get(i).uid === d.uid) return i;
		return -1;
	}

	// ------------------------------------------------------------ pictures and sound
	property var adding: [] // { src, d, block, pos }
	function addFiles(paths: var, d: var, at: var): void {
		adding = adding.concat(paths.map(p => ({ src: p, d: d, block: at.block, pos: at.pos })));
		nextAdd();
	}
	function nextAdd(): void {
		if (adder.running || !adding.length) return;
		adder.job = adding[0];
		adding = adding.slice(1);
		adder.command = ["python3", helper, "add", adder.job.src, adder.job.d.folder];
		adder.running = true;
	}
	Process {
		id: adder
		property var job
		stdout: StdioCollector {
			onStreamFinished: {
				let m = {};
				try { m = JSON.parse(text.trim().split("\n").pop()); } catch (e) { m = { error: "That file couldn't be added." }; }
				const d = adder.job.d;
				if (m.error || !root.byUid[d.uid]) root.say(m.error || "");
				else {
					const i = d.insertAt(adder.job.block, adder.job.pos, m);
					root.adding = root.adding.map(j => j.d === d ? Object.assign(j, { block: i + 1, pos: 0 }) : j);
					root.editorOf[d.uid]?.focusBlock(i + 1, 0);
				}
				Qt.callLater(root.nextAdd);
			}
		}
	}
	function addPictures(): void {
		if (!doc || doc.code) return;
		const d = doc, at = editor.caret();
		pick({ mode: "open", title: "Put pictures in the note", multiple: true, folder: home + "/Pictures",
			filters: [{ name: "Pictures", exts: ["png", "jpg", "jpeg", "webp", "gif", "bmp", "svg", "avif"] }] },
			a => addFiles(a.paths.map(local), d, at));
	}
	readonly property var pictureExts: ["png", "jpg", "jpeg", "webp", "gif", "bmp", "svg", "avif"]
	readonly property var soundExts: ["ogg", "opus", "mp3", "m4a", "wav", "flac", "aac", "oga"]
	function dropped(paths: var, d: var, at: var): void {
		const ext = p => p.includes(".") ? p.slice(p.lastIndexOf(".") + 1).toLowerCase() : "";
		const into = paths.filter(p => !d.code && (pictureExts.includes(ext(p)) || soundExts.includes(ext(p))));
		if (into.length) addFiles(into, d, at);
		paths.filter(p => !into.includes(p)).forEach(openPath);
	}

	// ------------------------------------------------------------ voice memos
	property var recordDoc: null
	property string recordFile: ""
	property var levels: []
	property real recordSeconds: 0
	readonly property bool recording: recorder.running
	function record(): void {
		if (recording) { stopRecording(); return; }
		if (!doc || doc.code || !doc.ready) return;
		if (dictating) stopDictating();
		const at = editor.caret();
		recordFile = "voice/memo-" + Qt.formatDateTime(new Date(), "yyyyMMdd-hhmmss") + ".ogg";
		recordDoc = doc;
		levels = [];
		recordSeconds = 0;
		recordEnding = false;
		doc.insertAt(at.block, at.pos, { type: "recording", file: recordFile });
		recorder.command = ["python3", helper, "record", doc.folder + "/" + recordFile];
		recorder.running = true;
	}
	function stopRecording(): void { if (recorder.running && !recordEnding) { recordEnding = true; recorder.write("stop\n"); } }
	// Esc while recording: the memo is thrown away
	function cancelRecording(): void {
		if (!recorder.running) return;
		recorder.write("cancel\n");
		const d = recordDoc;
		if (d && byUid[d.uid]) { const i = d.indexOfFile(recordFile); if (i >= 0) { d.removeBlock(i); editorOf[d.uid]?.focusBlock(i - 1, "end"); } }
		recordDoc = null;
		say("The voice memo was thrown away.");
	}
	property bool recordEnding: false
	Process {
		id: recorder
		stdinEnabled: true
		stdout: SplitParser {
			onRead: line => {
				let m;
				try { m = JSON.parse(line); } catch (e) { return; }
				const d = root.recordDoc;
				if (m.level !== undefined) {
					const l = root.levels.concat([m.level]);
					root.levels = l.length > 240 ? l.slice(-240) : l;
					root.recordSeconds = m.seconds;
					return;
				}
				if (!d || !root.byUid[d.uid]) return;
				const i = d.indexOfFile(root.recordFile);
				if (m.partial !== undefined && i >= 0) d.blocks.setProperty(i, "transcript", m.partial);
				else if (m.done && i >= 0) {
					d.blocks.setProperty(i, "file", m.done.slice(d.folder.length + 1));
					d.blocks.setProperty(i, "seconds", m.seconds);
					d.blocks.setProperty(i, "peaks", JSON.stringify(m.peaks ?? []));
					d.blocks.setProperty(i, "transcript", m.transcript ?? "");
					d.blocks.setProperty(i, "type", "voice");
					d.touch();
					if (m.transcript === undefined && root.speechReady) d.transcribe(i);
					root.editorOf[d.uid]?.focusBlock(i + 1, 0);
				} else if (m.error) {
					if (i >= 0) d.removeBlock(i);
					root.say(m.error);
				}
			}
		}
		onExited: {
			const d = root.recordDoc;
			if (d && root.byUid[d.uid]) { const i = d.indexOfFile(root.recordFile); if (i >= 0 && d.blocks.get(i).type === "recording") d.removeBlock(i); }
			root.recordDoc = null;
			root.recordEnding = false;
		}
	}

	// ------------------------------------------------------------ speech to words
	property var speech: ({ engine: false, model: "", models: [] })
	readonly property bool speechReady: speech.engine && speech.model !== ""
	function checkSpeech(): void { speechCheck.running = true; }
	Process {
		id: speechCheck
		command: ["python3", root.helper, "speech"]
		stdout: StdioCollector { onStreamFinished: { try { root.speech = JSON.parse(text); } catch (e) {} } }
	}
	property var dictDoc: null
	property real dictLevel: 0
	property bool dictEnding: false // Enter was pressed: the last words are being made out
	readonly property bool dictating: dictator.running
	readonly property var dictEditor: dictDoc ? editorOf[dictDoc.uid] ?? null : null
	function dictate(): void {
		if (dictating) { stopDictating(); return; }
		if (!doc || !doc.ready) return;
		if (!speechReady) { speechCard.show(); return; }
		if (recording) stopRecording();
		dictDoc = doc;
		dictEnding = false;
		editor.hearStart();
		dictator.running = true;
	}
	function stopDictating(): void { if (dictator.running && !dictEnding) { dictEnding = true; dictator.write("stop\n"); } }
	// Esc while dictating: everything said since it started is taken out again
	function cancelDictating(): void {
		if (!dictator.running) return;
		dictator.write("cancel\n");
		dictEditor?.heard("", true);
		dictDoc = null;
	}
	// Enter, Backspace and Esc while the microphone is on: finish, take back the last word, or cancel.
	// Other keys do nothing then, so what's being said isn't typed over.
	function speechKey(d: var, event: var): bool {
		const talking = dictating && dictDoc === d, memo = recording && recordDoc === d;
		if (!talking && !memo) return false;
		if (event.modifiers & Qt.ControlModifier) return false; // shortcuts still work
		const k = event.key, ending = talking ? dictEnding : recordEnding;
		if (k === Qt.Key_Return || k === Qt.Key_Enter) talking ? stopDictating() : stopRecording();
		else if (k === Qt.Key_Backspace && !ending) (talking ? dictator : recorder).write("drop\n");
		else if (k === Qt.Key_Escape && !ending) talking ? cancelDictating() : cancelRecording();
		event.accepted = true;
		return true;
	}
	Process {
		id: dictator
		command: ["python3", root.helper, "dictate"]
		stdinEnabled: true
		stdout: SplitParser {
			onRead: line => {
				let m;
				try { m = JSON.parse(line); } catch (e) { return; }
				if (m.level !== undefined) { root.dictLevel = m.level; return; }
				const ed = root.dictDoc && root.byUid[root.dictDoc.uid] ? root.dictEditor : null;
				if (m.partial !== undefined) ed?.heard(m.partial, false);
				else if (m.text !== undefined) {
					ed?.heard(m.text, true);
					if (!m.text) root.say("No words were made out.");
				} else if (m.cancelled) ed?.heard("", true);
				else if (m.error) {
					ed?.heard("", true);
					if (m.error === "setup") speechCard.show(); else root.say(m.error);
				}
			}
		}
		onExited: {
			if (root.dictEditor?.hearEdit) root.dictEditor.heard(root.dictEditor.hearing.trim(), true); // keep what was shown
			root.dictDoc = null;
			root.dictLevel = 0;
			root.dictEnding = false;
		}
	}

	// ------------------------------------------------------------ the session
	FileView {
		id: session
		path: root.stateDir + "/session.json"
		blockLoading: true
		blockWrites: true
		printErrors: false
	}
	Timer { id: keepTimer; interval: 700; onTriggered: root.keepNow() }
	function keepSoon(): void { if (ready) keepTimer.restart(); }
	function keepNow(): void {
		if (!ready) return;
		keepTimer.stop();
		const list = [];
		let at = 0;
		for (let i = 0; i < tabs.count; i++) {
			const d = byUid[tabs.get(i).uid];
			if (blank(d) && tabs.count > 1) continue;
			if (i === current) at = list.length;
			list.push(d.keep());
		}
		session.setText(JSON.stringify({ current: at, zoom: zoom, tabs: list }));
	}
	Component.onCompleted: {
		Quickshell.execDetached(["mkdir", "-p", stateDir + "/work"]);
		let s = {};
		try { s = JSON.parse(session.text() || "{}"); } catch (e) {}
		zoom = s.zoom ?? 1;
		for (const k of s.tabs ?? []) {
			if (!k.uid || byUid[k.uid]) continue;
			const d = makeDoc(k.uid);
			d.restore(k);
			tabs.append({ uid: d.uid });
		}
		tidy.command = ["python3", helper, "tidy", stateDir].concat(Object.keys(byUid));
		tidy.running = true;
		show(Math.min(s.current ?? 0, tabs.count - 1));
		for (const p of (Quickshell.env("AWL_NOTES_OPEN") || "").split("\n")) if (p) openPath(p);
		if (tabs.count === 0) newNote();
		ready = true;
		keepSoon();
		checkSpeech();
	}
	Process { id: tidy } // removes work folders no tab uses

	IpcHandler {
		target: "notes"
		// notes.py launch FILES: opens them here, one per line
		function open(paths: string): void { for (const p of paths.split("\n")) if (p) root.openPath(p); if (!paths) root.newNote(); }
		function newNote(): void { root.newNote(); }
		function save(): void { root.save(null); }
		function record(): void { root.record(); }
		function dictate(): void { root.dictate(); }
		// a picture or a sound file, put into the open note where the cursor is
		function insert(path: string): void { if (root.doc && root.editor) root.dropped([path], root.doc, root.editor.caret()); }
		// what is open, for checking: tabs with their name, language and blocks
		function state(): string {
			const out = [];
			for (let i = 0; i < tabs.count; i++) {
				const d = root.byUid[tabs.get(i).uid];
				out.push({ name: d.name, path: d.path, language: d.language, dirty: d.dirty, ready: d.ready, changedOnDisk: d.changedOnDisk,
					blocks: d.blockList().map(b => b.type === "text" ? b.text.slice(0, 80) : b.type + ":" + (b.transcript ?? b.file)) });
			}
			return JSON.stringify({ current: root.current, zoom: root.zoom, message: root.message, recording: root.recording, dictating: root.dictating, hearing: root.dictEditor?.hearing ?? "", tabs: out });
		}
	}

	// ------------------------------------------------------------ keys
	Shortcut { sequence: "Ctrl+N"; onActivated: root.newNote() }
	Shortcut { sequence: "Ctrl+T"; onActivated: root.newNote() }
	Shortcut { sequence: "Ctrl+O"; onActivated: root.openFiles() }
	Shortcut { sequence: "Ctrl+S"; onActivated: root.save(null) }
	Shortcut { sequence: "Ctrl+Shift+S"; onActivated: root.saveAs(null) }
	Shortcut { sequence: "Ctrl+W"; onActivated: if (root.current >= 0) root.closeTab(root.current) }
	Shortcut { sequences: ["Ctrl+Tab", "Ctrl+PgDown"]; onActivated: root.step(1) }
	Shortcut { sequences: ["Ctrl+Shift+Tab", "Ctrl+Shift+Backtab", "Ctrl+PgUp"]; onActivated: root.step(-1) }
	Shortcut { sequence: "Ctrl+F"; onActivated: finder.open(false) }
	Shortcut { sequence: "Ctrl+H"; onActivated: finder.open(true) }
	Shortcut { sequences: ["Ctrl+=", "Ctrl++"]; onActivated: root.zoomBy(1) }
	Shortcut { sequence: "Ctrl+-"; onActivated: root.zoomBy(-1) }
	Shortcut { sequence: "Ctrl+0"; onActivated: root.zoomBy(0) }
	Shortcut { sequence: "Ctrl+Shift+M"; onActivated: root.record() }
	Shortcut { sequence: "Ctrl+Shift+D"; onActivated: root.dictate() }
	Shortcut { sequence: "Ctrl+Shift+P"; onActivated: root.addPictures() }

	// ------------------------------------------------------------ the tab strip
	bar: Row {
		height: root.barHeight
		spacing: 6
		ListView {
			id: tabList
			anchors.verticalCenter: parent.verticalCenter
			width: Math.min(contentWidth, root.width - root.buttonsWidth - 80)
			height: 38
			orientation: ListView.Horizontal
			spacing: 4
			clip: true
			interactive: contentWidth > width
			boundsBehavior: Flickable.StopAtBounds
			model: tabs
			currentIndex: root.current
			onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)
			delegate: Rectangle {
				id: tab
				required property string uid
				required property int index
				readonly property var d: root.byUid[uid]
				readonly property bool here: index === root.current
				width: Math.min(240, Math.max(120, label.implicitWidth + 76))
				height: 38
				radius: 11
				color: here ? AppLook.raised : tabHit.containsMouse ? AppLook.surface : "transparent"
				Icon {
					id: kind
					x: 12
					anchors.verticalCenter: parent.verticalCenter
					name: tab.d?.isNote || (tab.d?.extras ?? 0) > 0 ? "mic" : tab.d?.code ? "code" : "file"
					size: 15
					color: tab.here ? AppLook.accent : Theme.textDim
				}
				Text {
					id: label
					anchors { left: kind.right; leftMargin: 8; right: shut.left; rightMargin: 4; verticalCenter: parent.verticalCenter }
					text: tab.d?.name ?? ""
					elide: Text.ElideMiddle
					color: tab.here ? Theme.text : Theme.textDim
					font { pixelSize: 13; weight: tab.here ? Font.DemiBold : Font.Normal }
				}
				MouseArea {
					id: tabHit
					anchors.fill: parent
					hoverEnabled: true
					acceptedButtons: Qt.LeftButton | Qt.MiddleButton
					onClicked: mouse => { if (mouse.button === Qt.MiddleButton) root.closeTab(tab.index); else root.show(tab.index); }
				}
				// a dot while it has changes not saved; a cross to close it on hover
				Rectangle {
					id: shut
					anchors { right: parent.right; rightMargin: 7; verticalCenter: parent.verticalCenter }
					width: 24
					height: 24
					radius: 8
					color: shutHit.containsMouse ? Qt.alpha(Theme.text, 0.14) : "transparent"
					Rectangle {
						visible: (tab.d?.dirty ?? false) && !shutHit.containsMouse && !tabHit.containsMouse
						anchors.centerIn: parent
						width: 8
						height: 8
						radius: 4
						color: AppLook.accent
					}
					Icon {
						visible: shutHit.containsMouse || tabHit.containsMouse || !(tab.d?.dirty ?? false) && tab.here
						anchors.centerIn: parent
						name: "close"
						size: 12
						color: Theme.textDim
					}
					MouseArea { id: shutHit; anchors.fill: parent; hoverEnabled: true; onClicked: root.closeTab(tab.index) }
				}
			}
		}
		NoteButton { anchors.verticalCenter: parent.verticalCenter; icon: "plus"; tip: "New note (Ctrl+N)"; onClicked: root.newNote() }
		NoteButton { anchors.verticalCenter: parent.verticalCenter; icon: "open"; tip: "Open files (Ctrl+O)"; onClicked: root.openFiles() }
	}

	// ------------------------------------------------------------ the page
	Rectangle { width: parent.width; height: 1; color: AppLook.line }
	Item {
		id: body
		anchors { left: parent.left; right: parent.right; top: notice.bottom; bottom: foot.top }
		clip: true
	}

	// the file changed on disk, or went away
	Rectangle {
		id: notice
		readonly property bool shown: !!root.doc && (root.doc.changedOnDisk || root.doc.gone)
		anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 1 }
		height: shown ? 48 : 0
		visible: shown
		color: Qt.alpha(Theme.warning, 0.12)
		Row {
			anchors { left: parent.left; leftMargin: 20; verticalCenter: parent.verticalCenter }
			spacing: 10
			Icon { name: "info"; size: 16; color: Theme.warning; anchors.verticalCenter: parent.verticalCenter }
			Text {
				anchors.verticalCenter: parent.verticalCenter
				text: root.doc?.gone ? `“${root.doc.name}” isn't on disk any more. Saving puts it back.` : `“${root.doc?.name ?? ""}” was changed by something else, and you have changes here too.`
				color: Theme.text
				font.pixelSize: 13
			}
		}
		Row {
			visible: !root.doc?.gone
			anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
			spacing: 6
			NoteButton { text: "Load theirs"; icon: "download"; onClicked: root.doc.takeDisk() }
			NoteButton { text: "Keep mine"; icon: "check"; onClicked: root.doc.keepMine() }
		}
	}

	// opening, or can't be shown
	Column {
		visible: !!root.doc && (!root.doc.ready || root.doc.problem !== "")
		anchors.centerIn: body
		spacing: 14
		Icon { anchors.horizontalCenter: parent.horizontalCenter; name: root.doc?.problem ? "info" : "file"; size: 34; color: Theme.textDim }
		Text {
			anchors.horizontalCenter: parent.horizontalCenter
			text: root.doc?.problem || "Opening…"
			color: Theme.textDim
			font.pixelSize: 15
		}
		NoteButton {
			visible: (root.doc?.problem ?? "") !== ""
			anchors.horizontalCenter: parent.horizontalCenter
			text: "Close this tab"
			onClicked: root.drop(root.current, true)
		}
	}

	// ------------------------------------------------------------ find and replace
	Rectangle {
		id: finder
		property bool replacing: false
		property var count: ({ n: 0, at: 0 })
		function open(rep: bool): void {
			replacing = rep;
			visible = true;
			const picked = root.editor?.activeEdit?.selectedText ?? "";
			if (picked && !picked.includes("\n")) findText.text = picked;
			findText.forceActiveFocus();
			findText.selectAll();
		}
		function close(): void { visible = false; root.editor?.focusCaret(); }
		function go(back: bool): void { if (root.editor) count = root.editor.find(findText.text, back); }
		visible: false
		z: 5
		anchors { right: parent.right; rightMargin: 22; top: notice.bottom; topMargin: 12 }
		width: 440
		height: column.height + 20
		radius: 16
		color: AppLook.base
		border { width: 1; color: AppLook.edge }
		Column {
			id: column
			x: 10
			y: 10
			width: parent.width - 20
			spacing: 8
			Row {
				spacing: 6
				Rectangle {
					width: column.width - 6 * 3 - 34 * 3
					height: 36
					radius: 10
					color: AppLook.surface
					TextInput {
						id: findText
						anchors { fill: parent; leftMargin: 12; rightMargin: 70 }
						verticalAlignment: TextInput.AlignVCenter
						color: Theme.text
						selectionColor: Qt.alpha(AppLook.accent, 0.5)
						font.pixelSize: 14
						clip: true
						onTextChanged: finder.go(false)
						Keys.onReturnPressed: event => finder.go(event.modifiers & Qt.ShiftModifier)
						Keys.onEnterPressed: event => finder.go(event.modifiers & Qt.ShiftModifier)
						Keys.onEscapePressed: finder.close()
						Text { visible: findText.text === ""; text: "Find"; color: Theme.textDim; font: findText.font; anchors.verticalCenter: parent.verticalCenter }
					}
					Text {
						anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
						visible: findText.text !== ""
						text: finder.count.n ? `${finder.count.at} of ${finder.count.n}` : "None"
						color: Theme.textDim
						font.pixelSize: 12
					}
				}
				NoteButton { icon: "up"; tip: "The one before (Shift+Enter)"; onClicked: finder.go(true) }
				NoteButton { icon: "down"; tip: "The next one (Enter)"; onClicked: finder.go(false) }
				NoteButton { icon: "close"; onClicked: finder.close() }
			}
			Row {
				visible: finder.replacing
				spacing: 6
				Rectangle {
					width: column.width - 6 * 2 - replaceOne.width - replaceAll.width
					height: 36
					radius: 10
					color: AppLook.surface
					TextInput {
						id: replaceText
						anchors { fill: parent; leftMargin: 12; rightMargin: 12 }
						verticalAlignment: TextInput.AlignVCenter
						color: Theme.text
						selectionColor: Qt.alpha(AppLook.accent, 0.5)
						font.pixelSize: 14
						clip: true
						Keys.onReturnPressed: finder.count = root.editor.replaceOne(findText.text, text)
						Keys.onEscapePressed: finder.close()
						Text { visible: replaceText.text === ""; text: "Put in its place"; color: Theme.textDim; font: replaceText.font; anchors.verticalCenter: parent.verticalCenter }
					}
				}
				NoteButton { id: replaceOne; text: "Replace"; onClicked: finder.count = root.editor.replaceOne(findText.text, replaceText.text) }
				NoteButton {
					id: replaceAll
					text: "All"
					onClicked: {
						const n = root.editor.replaceAll(findText.text, replaceText.text);
						root.say(n === 1 ? "Replaced 1" : `Replaced ${n}`);
						finder.go(false);
					}
				}
			}
		}
	}

	// ------------------------------------------------------------ the foot: memo, dictate, picture, where the cursor is
	Item {
		id: foot
		anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
		height: 52
		Rectangle { width: parent.width; height: 1; color: AppLook.line }
		Row {
			id: tools
			anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
			spacing: 4
			NoteButton {
				visible: !root.doc?.code
				icon: root.recording ? "stop" : "record"
				text: root.recording ? "Stop" : "Voice memo"
				tip: root.recording ? "" : "Record a voice memo into the note (Ctrl+Shift+M)"
				tone: root.recording ? Theme.danger : Theme.text
				on: root.recording
				onClicked: root.record()
			}
			NoteButton {
				icon: "mic"
				text: root.dictating ? "Done" : "Dictate"
				tip: root.dictating ? "" : "Talk, and it's typed for you (Ctrl+Shift+D)"
				on: root.dictating
				onClicked: root.dictate()
			}
			NoteButton {
				visible: !root.doc?.code
				icon: "picture"
				text: "Picture"
				tip: "Put pictures in the note (Ctrl+Shift+P)"
				onClicked: root.addPictures()
			}
		}
		// listening: how loud, and what's been made out so far
		Row {
			visible: root.dictating
			anchors { left: tools.right; leftMargin: 14; right: info.left; rightMargin: 14; verticalCenter: parent.verticalCenter }
			spacing: 10
			Row {
				anchors.verticalCenter: parent.verticalCenter
				spacing: 3
				Repeater {
					model: 5
					Rectangle {
						required property int index
						width: 4
						height: 6 + root.dictLevel * 22 * [0.5, 0.8, 1, 0.8, 0.5][index]
						radius: 2
						anchors.verticalCenter: parent.verticalCenter
						color: AppLook.accent
						Behavior on height { NumberAnimation { duration: 90 } }
					}
				}
			}
			Text {
				width: parent.width - 40
				anchors.verticalCenter: parent.verticalCenter
				text: root.dictEnding ? "Writing out the last words…" : "Listening · Enter puts the words in · Backspace takes back a word · Esc cancels"
				elide: Text.ElideRight
				color: Theme.textDim
				font.pixelSize: 13
			}
		}
		Text {
			visible: !root.dictating && root.message !== ""
			anchors { left: tools.right; leftMargin: 14; right: info.left; rightMargin: 14; verticalCenter: parent.verticalCenter }
			text: root.message
			elide: Text.ElideRight
			color: Theme.textDim
			font.pixelSize: 13
		}
		Row {
			id: info
			anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
			spacing: 4
			Text {
				anchors.verticalCenter: parent.verticalCenter
				rightPadding: 8
				text: !root.editor ? "" : root.doc.code ? `Line ${root.editor.line}, column ${root.editor.col}` : root.words === 1 ? "1 word" : `${root.words} words`
				color: Theme.textDim
				font { pixelSize: 12; features: { "tnum": 1 } }
			}
			NoteButton {
				visible: root.zoom !== 1
				text: Math.round(root.zoom * 100) + "%"
				tip: "Back to normal size (Ctrl+0)"
				tipLeft: true
				onClicked: root.zoomBy(0)
			}
			NoteButton {
				icon: "code"
				text: !root.doc ? "" : root.doc.language === "" ? "Plain words" : root.doc.language.replace(/\/.*$/, "")
				tip: "How it's coloured"
				tipLeft: true
				onClicked: languages.visible = !languages.visible
			}
		}
	}
	property int words: 0
	Timer {
		interval: 400
		running: true
		repeat: true
		onTriggered: if (root.doc && !root.doc.code && root.doc.ready) { const t = root.doc.plainText(); root.words = t.trim() === "" ? 0 : t.trim().split(/\s+/).length; }
	}

	// ------------------------------------------------------------ the language list
	Rectangle {
		id: languages
		visible: false
		z: 6
		anchors { right: parent.right; rightMargin: 14; bottom: foot.top; bottomMargin: 6 }
		width: 300
		height: 420
		radius: 16
		color: AppLook.base
		border { width: 1; color: AppLook.edge }
		onVisibleChanged: if (visible) { langFind.text = ""; langFind.forceActiveFocus(); }
		readonly property var common: ["", "Markdown", "Python", "JavaScript", "TypeScript", "TypeScript React (TSX)", "JavaScript React (JSX)", "HTML", "CSS", "JSON",
			"C", "C++", "C#", "Java", "Kotlin", "Go", "Rust", "Swift", "PHP/PHP", "Ruby", "Lua", "Bash", "Fish", "SQL", "YAML", "TOML", "XML", "QML", "INI Files", "Diff", "Makefile", "Dockerfile"]
		readonly property var shown: {
			const q = langFind.text.trim().toLowerCase();
			if (!q) return common;
			// the same name first, then names that start with it, then the common ones, then the rest
			const rank = n => { const l = (n || "plain words").toLowerCase(); return l === q ? 0 : l.startsWith(q) ? 1 : common.includes(n) ? 2 : 3; };
			return [""].concat(Repository.definitions.map(d => d.name).filter(n => n !== "awl Note"))
				.filter(n => (n || "plain words").toLowerCase().includes(q))
				.sort((a, b) => rank(a) - rank(b) || a.localeCompare(b)).slice(0, 80);
		}
		Rectangle {
			id: langBox
			x: 10
			y: 10
			width: parent.width - 20
			height: 36
			radius: 10
			color: AppLook.surface
			TextInput {
				id: langFind
				anchors { fill: parent; leftMargin: 12; rightMargin: 12 }
				verticalAlignment: TextInput.AlignVCenter
				color: Theme.text
				font.pixelSize: 14
				clip: true
				Keys.onEscapePressed: languages.visible = false
				Keys.onReturnPressed: if (languages.shown.length) languages.choose(languages.shown[0])
				Text { visible: langFind.text === ""; text: "Find a language"; color: Theme.textDim; font: langFind.font; anchors.verticalCenter: parent.verticalCenter }
			}
		}
		function choose(name: string): void {
			if (root.doc) { root.doc.language = name; root.doc.languagePicked = true; root.keepSoon(); }
			visible = false;
			root.editor?.focusCaret();
		}
		ListView {
			anchors { left: parent.left; right: parent.right; top: langBox.bottom; bottom: parent.bottom; margins: 10 }
			clip: true
			model: languages.shown
			boundsBehavior: Flickable.StopAtBounds
			delegate: Rectangle {
				required property string modelData
				width: ListView.view.width
				height: 34
				radius: 9
				color: langHit.containsMouse ? AppLook.surface : "transparent"
				Text {
					x: 12
					anchors.verticalCenter: parent.verticalCenter
					text: modelData === "" ? "Plain words" : modelData.replace(/\/.*$/, "")
					color: Theme.text
					font.pixelSize: 13
				}
				Icon {
					visible: (root.doc?.language ?? "") === modelData
					anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
					name: "check"
					size: 14
					color: AppLook.accent
				}
				MouseArea { id: langHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: languages.choose(modelData) }
			}
		}
	}

	// ------------------------------------------------------------ asking before closing a tab with changes
	Rectangle {
		id: askCard
		visible: root.asking !== null
		onVisibleChanged: if (visible) forceActiveFocus()
		Keys.onEscapePressed: root.asking = null
		Keys.onReturnPressed: { const d = root.asking; root.asking = null; root.closing = d; root.save(d); }
		z: 9
		anchors.fill: parent
		radius: 22
		color: Qt.alpha("#000000", 0.35)
		MouseArea { anchors.fill: parent }
		Rectangle {
			anchors.centerIn: parent
			width: 440
			height: askColumn.height + 44
			radius: 22
			color: AppLook.base
			border { width: 1; color: AppLook.edge }
			Column {
				id: askColumn
				x: 22
				y: 22
				width: parent.width - 44
				spacing: 10
				Text { width: parent.width; text: `Save the changes to “${root.asking?.name ?? ""}”?`; wrapMode: Text.Wrap; color: Theme.text; font { pixelSize: 17; weight: Font.DemiBold } }
				Text { width: parent.width; text: "If you don't, what you changed since it was last saved is gone."; wrapMode: Text.Wrap; color: Theme.textDim; font.pixelSize: 13 }
				Item { width: 1; height: 6 }
				Row {
					anchors.right: parent.right
					spacing: 6
					NoteButton { text: "Cancel"; onClicked: { root.asking = null; root.editor?.focusCaret(); } }
					NoteButton { text: "Don't save"; tone: Theme.danger; onClicked: { const d = root.asking; root.asking = null; root.drop(root.indexOf(d), true); } }
					NoteButton { text: "Save"; on: true; onClicked: { const d = root.asking; root.asking = null; root.closing = d; root.save(d); } }
				}
			}
		}
	}
	property var asking: null

	// ------------------------------------------------------------ setting up speech to words
	Rectangle {
		id: speechCard
		function show(): void { root.checkSpeech(); visible = true; forceActiveFocus(); }
		Keys.onEscapePressed: { visible = false; root.editor?.focusCaret(); }
		visible: false
		z: 9
		anchors.fill: parent
		radius: 22
		color: Qt.alpha("#000000", 0.35)
		MouseArea { anchors.fill: parent; onClicked: speechCard.visible = false }
		Rectangle {
			anchors.centerIn: parent
			width: 540
			height: speechColumn.height + 48
			radius: 22
			color: AppLook.base
			border { width: 1; color: AppLook.edge }
			MouseArea { anchors.fill: parent }
			Column {
				id: speechColumn
				x: 24
				y: 24
				width: parent.width - 48
				spacing: 12
				Text { text: "Speech to words"; color: Theme.text; font { pixelSize: 19; weight: Font.Bold } }
				Text {
					width: parent.width
					wrapMode: Text.Wrap
					text: "Notes turns what you say into words on this computer, with whisper.cpp and one of OpenAI's Whisper speech models. Nothing you say leaves it."
					color: Theme.textDim
					font.pixelSize: 13
				}
				Rectangle {
					width: parent.width
					height: Math.max(64, engineText.height + 24)
					radius: 14
					color: AppLook.surface
					Icon { x: 16; anchors.verticalCenter: parent.verticalCenter; name: root.speech.engine ? "check" : "info"; size: 18; color: root.speech.engine ? Theme.good : Theme.warning }
					Column {
						id: engineText
						x: 46
						width: parent.width - 46 - (again.visible ? again.width + 24 : 16)
						anchors.verticalCenter: parent.verticalCenter
						spacing: 3
						Text { text: "whisper.cpp"; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
						Text {
							width: parent.width
							wrapMode: Text.Wrap
							text: root.speech.engine ? "Installed" : "Not installed"
							color: Theme.textDim
							font.pixelSize: 12
						}
					}
					NoteButton {
						id: again
						visible: !root.speech.engine
						anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
						text: "Check again"
						onClicked: root.checkSpeech()
					}
				}
				InstallHint {
					visible: !root.speech.engine
					width: speechColumn.width
					command: "sudo pacman -S --needed whisper-cpp"
					onCheckAgain: root.checkSpeech()
				}
				Text { text: "SPEECH MODEL"; color: Theme.textDim; font { pixelSize: 11; weight: Font.DemiBold; letterSpacing: 0.8 } }
				Repeater {
					model: root.speech.models ?? []
					Rectangle {
						required property var modelData
						readonly property bool chosen: root.speech.model === modelData.id
						width: speechColumn.width
						height: 56
						radius: 14
						color: chosen ? AppLook.raised : AppLook.surface
						border { width: chosen ? 1 : 0; color: AppLook.accent }
						Column {
							x: 16
							anchors.verticalCenter: parent.verticalCenter
							spacing: 3
							Text { text: modelData.name; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
							Text { text: `${modelData.mb} MB · from huggingface.co/ggerganov/whisper.cpp`; color: Theme.textDim; font.pixelSize: 12 }
						}
						NoteButton {
							anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
							visible: !(getter.running && getter.which === modelData.id)
							text: modelData.have ? (chosen ? "In use" : "Use") : "Download"
							icon: modelData.have ? (chosen ? "check" : "") : "download"
							enabled: !chosen && !getter.running
							onClicked: {
								if (modelData.have) { chooser.command = ["python3", root.helper, "choose-model", modelData.id]; chooser.running = true; }
								else { getter.which = modelData.id; getter.progress = 0; getter.command = ["python3", root.helper, "get-model", modelData.id]; getter.running = true; }
							}
						}
						Text {
							visible: getter.running && getter.which === modelData.id
							anchors { right: parent.right; rightMargin: 18; verticalCenter: parent.verticalCenter }
							text: Math.round(getter.progress * 100) + "%"
							color: AppLook.accent
							font.pixelSize: 13
						}
					}
				}
				Row {
					anchors.right: parent.right
					NoteButton { text: "Done"; on: true; onClicked: speechCard.visible = false }
				}
			}
		}
	}
	Process {
		id: getter
		property string which
		property real progress: 0
		stdout: SplitParser {
			onRead: line => {
				let m;
				try { m = JSON.parse(line); } catch (e) { return; }
				if (m.progress !== undefined) getter.progress = m.progress;
				if (m.error) root.say(m.error);
			}
		}
		onExited: root.checkSpeech()
	}
	Process {
		id: chooser
		stdout: StdioCollector { onStreamFinished: { try { root.speech = JSON.parse(text); } catch (e) {} } }
	}

	onDone: keepNow()
}
