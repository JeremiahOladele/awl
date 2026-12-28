pragma Singleton

import Quickshell
import Quickshell.Io
import QtQuick

// Vaults (scripts/vault.py, opened in Files Plus) lock by themselves: all of them when the screen
// locks, and a key-drive vault as soon as its key drive is pulled out. A vault with a file in it still
// open stays open when the screen locks (so nothing unsaved is lost), and says so.
Singleton {
	id: root
	property bool started: false
	function start(): void { started = true; }

	function run(args): void {
		if (job.running) { again = args; return; }
		job.command = ["python3", Quickshell.shellPath("scripts/vault.py")].concat(args);
		job.running = true;
	}
	property var again: null
	Process {
		id: job
		stdout: StdioCollector {
			onStreamFinished: {
				try {
					const m = JSON.parse(text);
					if (m.busy?.length)
						Quickshell.execDetached(["notify-send", "-a", "Vaults", "-i", "changes-prevent", `${m.busy.join(", ")} stayed open`, "A file in it is still open. Close it, then lock the vault in Files Plus."]);
				} catch (e) {}
				if (root.again) { const a = root.again; root.again = null; root.run(a); }
			}
		}
	}

	Connections {
		target: Lock
		enabled: root.started
		function onLockedChanged() { if (Lock.locked) root.run(["lock-all"]); }
	}
	Connections {
		target: Drives
		enabled: root.started
		function onListChanged() { root.run(["lock-gone"]); }
	}

	IpcHandler {
		target: "vaults"
		function lockAll(): string { root.run(["lock-all"]); return "locking"; }
	}
}
