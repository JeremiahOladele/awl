pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Whether this computer has a fingerprint reader, and a finger of yours added on it (fprintd). Plenty
// don't (desktops, older laptops): then what would ask for a finger asks for the password straight
// away (AccountsAsk.qml), Files Plus doesn't offer vaults that open with one (FilesVault.qml), and
// Settings says why (LockConfig.qml). Looked at again every few minutes and when asked (look()), so a
// reader plugged in or a finger just added counts.
//
// For tests: AWL_FINGER=none (no reader), reader (a reader, no finger) or ready, without asking fprintd.
Singleton {
	id: root
	property bool known: false  // looked at least once
	property bool reader: false // a fingerprint reader is there
	property bool ready: false  // and a finger of yours is added on it
	readonly property string test: Quickshell.env("AWL_FINGER") ?? ""

	function look(): void {
		if (test !== "") { reader = test !== "none"; ready = test === "ready"; known = true; return; }
		if (!list.running) list.running = true;
	}
	Component.onCompleted: look()
	Timer { interval: 300000; running: true; repeat: true; onTriggered: root.look() }

	Process {
		id: list
		command: ["sh", "-c", "command -v fprintd-list >/dev/null 2>&1 || exit 0; exec fprintd-list \"${USER:-$(id -un)}\" 2>&1"]
		stdout: StdioCollector {
			onStreamFinished: {
				const t = text.toLowerCase();
				// "Found 1 devices … Fingerprints for user … - #0: right-index-finger"; "No devices available";
				// "User … has no fingers enrolled for …"
				root.reader = /found [1-9]\d* devices?|using device/.test(t);
				root.ready = root.reader && /- #\d+:/.test(t);
				root.known = true;
			}
		}
	}
}
