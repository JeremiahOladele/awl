pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// The Vault (the top-right panel's first tab): passwords, PINs and recovery codes behind one vault
// password. scripts/keeper.py holds it, started the first time the panel opens: locked, it's only
// GnuPG-encrypted files; unlocked, it's in that program's memory only. Secrets come here only when
// you ask to see one (`revealed`), and are dropped again when it locks or the panel closes.
Singleton {
	id: root
	property bool started: false
	property bool ready: false
	property bool exists: false
	property bool unlocked: false
	property bool mustChange: false   // opened with the recovery code: a new password first
	property bool hasGpg: true
	property var items: []
	property var revealed: ({})       // id -> secret, while shown
	property string recovery: ""      // a new recovery code, shown once
	property string suggested: ""     // a new password made up for the form (PocketVault.qml takes it)
	property string error: ""
	property string note: ""
	property bool busy: false         // a password being checked (it takes about a second, on purpose)

	function start(): void { started = true; }
	function send(m: var): void {
		start();
		if (helper.running) helper.write(JSON.stringify(m) + "\n");
		else waiting.push(m);
	}
	property var waiting: []

	function create(password: string): void { error = ""; busy = true; send({ do: "create", password: password }); }
	function unlock(password: string): void { error = ""; busy = true; send({ do: "unlock", password: password }); }
	function unlockRecovery(code: string): void { error = ""; busy = true; send({ do: "unlock", recovery: code }); }
	function lock(): void { revealed = {}; if (unlocked) send({ do: "lock" }); }
	function addItem(item: var): void { error = ""; send({ do: "add", item: item }); }
	function editItem(id: string, item: var): void { error = ""; send({ do: "edit", id: id, item: item }); }
	function removeItem(id: string): void { send({ do: "remove", id: id }); }
	function reveal(id: string): void { send({ do: "reveal", id: id }); }
	function hide(id: string): void { const r = Object.assign({}, revealed); delete r[id]; revealed = r; }
	function copy(id: string, field: string, line: int): void { send({ do: "copy", id: id, field: field, line: line }); }
	function changePassword(old: string, fresh: string): void { error = ""; busy = true; send({ do: "password", old: old, new: fresh }); }
	function suggest(): void { send({ do: "suggest" }); }
	function hideAll(): void { revealed = {}; }
	function copyRecovery(): void { send({ do: "recovery-copy" }); }
	function recoveryNoted(): void { recovery = ""; send({ do: "recovery-noted" }); }

	Process {
		id: helper
		running: root.started
		command: ["python3", Quickshell.shellPath("scripts/keeper.py"), "serve"]
		stdinEnabled: true
		stdout: SplitParser { onRead: line => root.got(line) }
		onRunningChanged: {
			if (running) {
				const w = root.waiting;
				root.waiting = [];
				for (const m of w) helper.write(JSON.stringify(m) + "\n");
			} else {
				root.ready = false;
				root.unlocked = false;
				root.items = [];
				root.revealed = {};
				root.busy = false;
				if (root.started) again.start();
			}
		}
	}
	Timer { id: again; interval: 2000; onTriggered: helper.running = root.started }
	Timer { id: quiet; interval: 4000; onTriggered: root.note = "" }

	function got(line: string): void {
		let m;
		try { m = JSON.parse(line); } catch (e) { return; }
		if (m.ready) ready = true;
		if (m.state) {
			exists = m.state.exists;
			unlocked = m.state.unlocked;
			mustChange = m.state.mustChange;
			hasGpg = m.state.gpg;
			busy = false;
			if (!unlocked) { items = []; revealed = {}; suggested = ""; }
		}
		if (m.items) items = m.items;
		if (m.revealed) { const r = Object.assign({}, revealed); r[m.revealed.id] = m.revealed.secret; revealed = r; }
		if (m.suggested) suggested = m.suggested;
		if (m.recovery) recovery = m.recovery;
		if (m.error !== undefined) { error = m.error; busy = false; }
		if (m.note) { note = m.note; quiet.restart(); }
	}
}
