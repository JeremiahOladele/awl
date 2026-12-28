pragma Singleton

import Quickshell
import Quickshell.Io
import QtQuick

// Drives you plug in (scripts/drives.py): opened (mounted) as they come, unless Settings › Storage
// says not to, with a notice that has Open (in Files Plus) and Eject. Eject makes one safe to pull out.
// Drives already plugged in when awl starts get no notice.
Singleton {
	id: root
	property var list: []          // what drives.py lists
	property bool started: false
	property var seen: ({})        // devices already told about, so each gets one notice
	property string problem: ""
	readonly property string script: Quickshell.shellPath("scripts/drives.py")

	function start(): void { started = true; }
	Process {
		running: root.started
		command: ["python3", root.script, "watch"]
		stdout: SplitParser {
			onRead: line => {
				let m;
				try { m = JSON.parse(line); } catch (e) { return; }
				if (!m.drives) return;
				const first = !root.anyYet; // the drives there when awl started
				root.anyYet = true;
				const seen = Object.assign({}, root.seen);
				for (const d of m.drives) {
					if (seen[d.device]) continue;
					seen[d.device] = true;
					if (first) continue; // there before awl started
					if (Lock.locked && Settings.lockKey) { // perhaps a key drive, come to unlock
						root.keyAt = Date.now();
						if (d.mount) root.checkKey();
						else queue({ what: "mount", drive: d, open: false, quiet: true });
						continue;
					}
					if (d.mount) root.tell(d, d.mount);
					else if (Settings.driveAuto) root.mount(d);
					else root.tell(d, "");
				}
				for (const dev of Object.keys(seen)) if (!m.drives.some(d => d.device === dev)) delete seen[dev]; // pulled out
				root.seen = seen;
				root.list = m.drives;
			}
		}
	}
	property bool anyYet: false

	// ---- one job at a time: mounting or ejecting
	property var jobs: []
	function queue(job: var): void { jobs = jobs.concat([job]); if (!job_.running) next(); }
	function next(): void {
		if (!jobs.length) return;
		const j = jobs[0];
		jobs = jobs.slice(1);
		job_.job = j;
		job_.command = ["python3", root.script, j.what, j.what === "eject" ? j.drive.disk : j.drive.device];
		job_.running = true;
	}
	Process {
		id: job_
		property var job: null
		stdout: SplitParser {
			onRead: line => {
				let m;
				try { m = JSON.parse(line); } catch (e) { return; }
				const j = job_.job;
				if (!m.ok) { root.problem = m.error; if (!j.quiet) root.say(j.drive.name, m.error, false, j.drive); return; }
				root.problem = "";
				if (j.quiet) { root.checkKey(); return; }
				if (j.what === "mount") {
					root.tell(j.drive, m.mount);
					if (j.open) root.open(Object.assign({}, j.drive, { mount: m.mount }));
				} else if (j.what === "eject") root.say(j.drive.name + " can be removed", "It's safe to pull it out now.", false, null);
			}
		}
		onExited: root.next()
	}

	// ---- a key drive (Drive Manager) plugged in while the screen is locked unlocks it, if that's allowed.
	// Only one plugged in after locking counts: one left in all along would make the lock no lock at all.
	property real keyAt: 0
	function checkKey(): void { if (!keyCheck.running) keyCheck.running = true; }
	Process {
		id: keyCheck
		command: ["python3", Quickshell.shellPath("scripts/drivetool.py"), "key-check"]
		stdout: StdioCollector {
			onStreamFinished: {
				let m;
				try { m = JSON.parse(text); } catch (e) { return; }
				if ((m.present ?? []).length && Lock.locked && Settings.lockKey && Date.now() - root.keyAt < 30000) {
					root.keyAt = 0;
					Lock.open();
				}
			}
		}
	}

	function mount(drive: var): void { queue({ what: "mount", drive: drive, open: Settings.driveOpen }); }
	function eject(drive: var): void { queue({ what: "eject", drive: drive }); }
	function ejectAll(): int {
		const disks = {};
		for (const d of list) if (!disks[d.disk]) disks[d.disk] = d;
		for (const d of Object.values(disks)) eject(d);
		return Object.keys(disks).length;
	}
	function open(drive: var): void {
		if (!drive.mount) { queue({ what: "mount", drive: drive, open: true }); return; }
		Quickshell.execDetached([Quickshell.shellPath("scripts/files-plus"), "open", drive.mount]);
	}

	// ---- notices, with buttons: the newest drive's replaces the one before
	function tell(drive: var, mount: string): void {
		if (Settings.driveOpen && mount) return; // opened in Files Plus already
		say(drive.name + (mount ? " is ready" : " was plugged in"), (drive.size ? Format.size(drive.size) + ". " : "") + (drive.installer ? "An install drive: its files can be looked at, not changed. " : "") + (mount ? "Open shows its files in Files Plus." : "Open it to see its files."), true, Object.assign({}, drive, { mount: mount }));
	}
	// each notice its own: one waiting for its button isn't cut short by the next
	function say(title: string, body: string, buttons: bool, drive: var): void {
		noticeMaker.createObject(root, { drive: drive, command: ["notify-send", "-a", "Drives", "-i", drive?.kind === "card" ? "media-flash" : "drive-removable-media"]
			.concat(buttons ? ["-A", "open=Open", "-A", "eject=Eject", "--wait"] : []).concat([title, body]) });
	}
	Component {
		id: noticeMaker
		Process {
			id: one
			property var drive: null
			running: true
			stdout: SplitParser {
				onRead: line => {
					const d = one.drive;
					if (!d) return;
					if (line.trim() === "open") root.open(root.list.find(x => x.device === d.device) ?? d);
					else if (line.trim() === "eject") root.eject(d);
				}
			}
			onExited: one.destroy()
		}
	}

	// qs -p ~/.config/quickshell/awl/shell.qml ipc call drives eject   (every drive plugged in)
	IpcHandler {
		target: "drives"
		function list(): string { return JSON.stringify(root.list); }
		function eject(): int { return root.ejectAll(); }
	}
}
