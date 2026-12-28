import Quickshell
import Quickshell.Io
import QtQuick

// Runs one command of scripts/system.py (see there); each JSON line it prints comes to `answered`.
// `secret` goes to its input and nowhere else, for passwords.
Process {
	id: root
	signal answered(var message)
	property string secret: ""
	function go(args: var, secret: string): bool {
		if (running) return false;
		root.secret = secret ?? "";
		command = ["python3", Quickshell.shellPath("scripts/system.py")].concat(args);
		stdinEnabled = true;
		running = true;
		return true;
	}
	onStarted: {
		write(secret + "\n");
		secret = "";
		stdinEnabled = false; // the end of its input
	}
	stdout: SplitParser {
		onRead: line => {
			try { root.answered(JSON.parse(line)); } catch (e) {}
		}
	}
}
