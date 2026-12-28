import Quickshell
import Quickshell.Io
import QtQuick

// Talks with scripts/files.py: ask(cmd, args, answer) sends one request; `answer` gets what comes
// back. `changed` fires when files changed in the background.
Process {
	id: root
	signal changed
	property bool ready: false
	property int next: 1
	property var waiting: ({})
	command: ["python3", Quickshell.shellPath("scripts/files.py"), "app"]
	running: true
	stdinEnabled: true
	function ask(cmd: string, args: var, answer: var): void {
		const req = Object.assign({ cmd: cmd, id: next++ }, args ?? {});
		if (answer) waiting[req.id] = answer;
		write(JSON.stringify(req) + "\n");
	}
	stdout: SplitParser {
		onRead: line => {
			let m;
			try { m = JSON.parse(line); } catch (e) { return; }
			if (m.t === "ready") root.ready = true;
			else if (m.t === "changed") root.changed();
			else if (m.id !== undefined && root.waiting[m.id]) {
				const answer = root.waiting[m.id];
				delete root.waiting[m.id];
				answer(m);
			}
		}
	}
	onExited: { ready = false; restart.start(); }
	property Timer restart: Timer { interval: 1000; onTriggered: root.running = true }
}
