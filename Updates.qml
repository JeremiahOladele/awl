pragma Singleton

import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick

// A newer awl, looked for by itself once each time you log in (Settings › About this PC › awl updates
// turns that off). Nothing is downloaded or installed: when there is one, a notice says so, and its
// button opens the card that shows what's new and has the Update button. With no internet it waits and
// tries again a few times, then lets it be, without a word (scripts/update.py startup).
Singleton {
	id: root
	function start(): void { look.ready = true; }
	Process {
		id: look
		property bool ready: false
		command: ["python3", Quickshell.shellPath("scripts/update.py"), "startup"]
		running: ready && Settings.updateCheck
		stdout: StdioCollector {
			onStreamFinished: {
				let news;
				try { news = JSON.parse(text); } catch (e) { return; }
				if ((news.behind ?? 0) > 0) root.tell(news.behind);
			}
		}
	}
	function tell(count: int): void {
		notice.command = ["notify-send", "-a", "awl", "-i", "system-software-update", "-A", "see=See the update", "--wait",
			"There's an update for awl", (count === 1 ? "1 thing is new." : count + " things are new.") + " See what changed and update in Settings."];
		notice.running = true;
	}
	Process {
		id: notice
		stdout: SplitParser { onRead: line => { if (line.trim() === "see") root.show(); } }
	}
	// Settings › About this PC, its awl updates card; Settings already open is turned to it
	function show(): void {
		const file = Quickshell.shellPath("SettingsApp.qml");
		const open = ToplevelManager.toplevels.values.find(w => w.appId === "awl-settings");
		if (open) {
			Quickshell.execDetached(["qs", "-p", file, "ipc", "call", "settings", "go", "about", "awl updates"]);
			Windows.focus(open, true);
		} else Quickshell.execDetached({ command: ["qs", "-p", file], environment: { AWL_PAGE: "about", AWL_FLASH: "awl updates" } });
	}
}
