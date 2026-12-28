pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Workspaces: what is open, saved under a name and opened again later (scripts/workspaces.py),
// and autosave, which keeps a snapshot every 5 minutes while it is on so you can go back to one.
// The status menu saves them and switches autosave; the start menu finds them by name.
Singleton {
	id: root
	readonly property string script: Quickshell.shellPath("scripts/workspaces.py")
	property var saved: []       // { name, time, windows, apps, file }, newest first
	property var auto: []        // autosaves, newest first; `start` marks where autosave began
	property bool autosaveOn: false
	property real since: 0       // when autosave was turned on (seconds)
	property real last: 0        // the last autosave
	property string busy: ""     // "Saving…", "Opening Big project…"
	readonly property int every: 5 * 60 * 1000

	function refresh(): void { lister.running = true; }
	function save(name: string): void {
		name = name.trim();
		if (!name) return;
		run(["save", name], "Saving " + name + "…");
	}
	function open(name: string, file: string): void { run(["open", file || name], "Opening " + (name || "the autosave") + "…"); }
	function remove(name: string): void { run(["delete", name], ""); }
	function setAutosave(on: bool): void { autosaveOn = on; run(["autosave", on ? "on" : "off"], ""); }
	// the workspace whose name is closest to what was said or typed
	function find(text: string): var {
		const want = text.trim().toLowerCase();
		if (!want) return null;
		return saved.find(s => s.name.toLowerCase() === want) ?? saved.find(s => s.name.toLowerCase().startsWith(want))
			?? saved.find(s => s.name.toLowerCase().includes(want)) ?? null;
	}
	function match(text: string): var {
		const want = text.trim().toLowerCase();
		if (want.length < 2) return [];
		return saved.filter(s => s.name.toLowerCase().split(/\s+/).some(w => w.startsWith(want)) || s.name.toLowerCase().startsWith(want)
			|| (want.length >= 4 && "workspaces".startsWith(want)));
	}
	function when(seconds: real): string {
		if (!seconds) return "";
		const d = new Date(seconds * 1000), today = new Date();
		const time = Qt.formatTime(d, "hh:mm");
		return d.toDateString() === today.toDateString() ? time : Qt.formatDate(d, "d MMM") + ", " + time;
	}

	// One command at a time; the others wait their turn
	property var waiting: []
	function run(args: var, label: string): void {
		waiting = waiting.concat([{ args: args, label: label }]);
		next();
	}
	function next(): void {
		if (worker.running || !waiting.length) return;
		const job = waiting[0];
		waiting = waiting.slice(1);
		busy = job.label;
		worker.command = ["python3", script].concat(job.args);
		worker.running = true;
	}
	Process {
		id: worker
		stdout: SplitParser {
			onRead: line => {
				let m;
				try { m = JSON.parse(line); } catch (e) { return; }
				if (m.error) Clipper.say(m.error);
				else if (m.saved) Clipper.say("Saved the workspace " + m.saved.name);
				else if (m.done && m.missing?.length) Clipper.say("Couldn't open " + m.missing.join(", "));
				if (m.autosave) { root.autosaveOn = m.autosave.on; root.since = m.autosave.since ?? 0; root.last = m.autosave.last ?? 0; }
			}
		}
		onExited: { root.busy = ""; root.refresh(); root.next(); }
	}
	Process {
		id: lister
		command: ["python3", root.script, "list"]
		stdout: StdioCollector {
			onStreamFinished: {
				let m;
				try { m = JSON.parse(text); } catch (e) { return; }
				root.saved = m.saved ?? [];
				root.auto = m.auto ?? [];
				root.autosaveOn = m.autosave?.on ?? false;
				root.since = m.autosave?.since ?? 0;
				root.last = m.autosave?.last ?? 0;
			}
		}
	}
	Timer {
		interval: root.every
		running: root.autosaveOn
		repeat: true
		onTriggered: root.run(["autosave"], "")
	}
	Component.onCompleted: refresh()

	IpcHandler {
		target: "workspaces"
		function save(name: string): void { root.save(name); }
		function open(name: string): string {
			const w = root.find(name);
			if (!w) return "none";
			root.open(w.name, w.file);
			return w.name;
		}
		function back(): string { // the latest autosave
			const a = root.auto.find(s => !s.start) ?? root.auto[0];
			if (!a) return "none";
			root.open("", a.file);
			return root.when(a.time);
		}
		function autosave(on: bool): void { root.setAutosave(on); }
		function list(): string { return JSON.stringify(root.saved.map(s => s.name)); }
	}
}
