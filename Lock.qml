pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pam
import QtQuick

// Locking the screen: whether it is locked, checking the password or a finger, and the link to logind
// (scripts/session.py) that locks the screen before the computer sleeps. LockScreen.qml shows it,
// Idle.qml locks it after a while of doing nothing.
//
// The password is checked by PAM as pam/awl-password says (the same as logging in), a finger as
// pam/awl-finger says. Neither is ever kept: what was typed is handed to PAM once and forgotten.
Singleton {
	id: root

	property bool locked: false
	property bool secure: false // the compositor has it locked, and the lock screen shows on every screen
	property bool leaving: false // unlocked: the lock screen is fading away
	property bool asking: false // the password card shows; at rest only the time does
	readonly property bool checking: pam.active
	property string error: "" // why the last try didn't unlock
	property string note: "" // what the system said about it, like how long to wait after too many tries
	property int tries: 0
	property bool caps: false // Caps Lock is on
	signal failed // a wrong password: the field shakes
	signal woke // the computer woke from sleep

	// Who is unlocking
	readonly property string user: Quickshell.env("USER") ?? ""
	readonly property string home: Quickshell.env("HOME") ?? ""
	property string name: user
	property string face: "" // your picture, if there is one: ~/.face, or the one the system keeps ("?v=" the time it changed)

	// What logind says apps are keeping from happening ("idle:sleep", ...)
	property string blocked: ""

	// The wallpaper, as a still picture, behind the lock screen
	readonly property string picture: {
		const w = Wallpapers.current;
		if (!w) return "";
		return Wallpapers.moving(w) ? (w.picture || w.still || "") : (w.still || w.path || "");
	}

	function lock(): void {
		if (locked) return;
		faceLook.running = true; // a picture picked since (the Dashboard's account card)
		error = "";
		note = "";
		tries = 0;
		asking = false;
		fingerGone = false;
		Ui.closeMenu();
		Ui.sideScreen = "";
		locked = true;
		Quickshell.execDetached(["touch", mark]);
	}
	// A mark kept while the screen is locked. If the shell crashes then, scripts/keep-shell.sh starts it
	// again and it locks again at once; Hyprland keeps the screen covered meanwhile
	// (misc:allow_session_lock_restore in hyprland.lua), so a crash never leaves the desktop open.
	readonly property string mark: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/awl-locked-" + (Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") || "none")
	FileView {
		path: root.mark
		printErrors: false
		onLoaded: root.lock() // it was locked when the shell went down
	}
	// The password was right, or the finger
	function open(): void {
		if (!locked || leaving) return;
		fingerAgain.stop();
		finger.abort();
		leaving = true;
		leave.restart();
	}
	Timer {
		id: leave
		interval: Theme.ms(420)
		onTriggered: { root.locked = false; root.leaving = false; }
	}
	onLockedChanged: {
		if (locked) return;
		Quickshell.execDetached(["rm", "-f", mark]);
		secure = false;
		asking = false;
		error = "";
		note = "";
		typed = "";
		pam.abort();
		finger.abort();
		tell("hint 0");
	}
	onSecureChanged: {
		if (!secure) return;
		tell("hint 1");
		if (sleepWaiting) tell("ready");
		sleepWaiting = false;
		if (sleeping) suspend();
		startFinger();
	}

	// A key or a click on the lock screen: the card comes up, and goes back to rest after a while
	function poke(): void {
		if (!locked || leaving) return;
		if (!asking) checkCaps();
		asking = true;
		rest.restart();
	}
	Timer {
		id: rest
		interval: 20000
		onTriggered: if (!pam.active) { root.asking = false; root.error = ""; root.note = ""; }
	}

	// The password
	property string typed: ""
	function tryPassword(password: string): void {
		if (!locked || leaving || pam.active || password === "") return;
		typed = password;
		error = "";
		note = "";
		rest.restart();
		attempt++;
		if (!pam.start()) { typed = ""; finish("The password couldn't be checked"); }
	}
	// One answer per try: PAM can report an error and then complete too
	property int attempt: 0
	property int answered: 0
	function finish(why: string): void {
		if (answered === attempt) return;
		answered = attempt;
		if (why === "") { open(); return; }
		tries++;
		error = why;
		failed();
	}
	PamContext {
		id: pam
		// The system's own login rules, in /etc/pam.d, as the login screen checks it. Not through a file in
		// awl's pam folder: PAM then looks for everything login hands on to (system-local-login, system-auth)
		// in that folder too, finds none, and can't check the password at all.
		config: "login"
		onPamMessage: {
			if (responseRequired) { respond(root.typed); root.typed = ""; return; }
			if (message.trim()) root.note = (root.note ? root.note + " " : "") + message.trim();
		}
		onCompleted: result => {
			root.typed = "";
			root.finish(result === PamResult.Success ? ""
				: result === PamResult.MaxTries ? "Too many tries"
				: result === PamResult.Error ? "The password couldn't be checked"
				: "That's not the password");
		}
		onError: { root.typed = ""; Qt.callLater(() => root.finish("The password couldn't be checked")); }
	}

	// A finger, at the same time: only once the reader has asked for one does the lock screen say so
	property bool fingerReady: false // the reader is waiting for a finger
	property bool fingerMissed: false // the last one wasn't recognized
	property bool fingerGone: false // no reader, or no finger added: not tried again until next time
	property bool fingerAsked: false
	function startFinger(): void {
		if (!locked || leaving || !Settings.lockFinger || fingerGone || finger.active) return;
		fingerAsked = false;
		finger.start();
	}
	PamContext {
		id: finger
		configDirectory: Quickshell.shellPath("pam")
		config: "awl-finger"
		onPamMessage: {
			if (responseRequired) { respond(""); return; } // it wants a password: not this one's job
			root.fingerAsked = true;
			root.fingerReady = true;
			if (messageIsError) { root.fingerMissed = true; missed.restart(); }
		}
		onCompleted: result => {
			root.fingerReady = false;
			if (result === PamResult.Success) { root.open(); return; }
			if (!root.fingerAsked) { root.fingerGone = true; return; }
			fingerAgain.restart();
		}
		// The reader gives up after 30 seconds with no finger ("Verification timed out") and that comes as an
		// error: listen again, so a finger still works when you're back. Only a reader that never asked for a
		// finger (none there, or no finger added) is given up on.
		onError: {
			root.fingerReady = false;
			if (root.fingerAsked) fingerAgain.restart();
			else root.fingerGone = true;
		}
	}
	Timer { id: fingerAgain; interval: 1200; onTriggered: root.startFinger() }
	Timer { id: missed; interval: 2500; onTriggered: root.fingerMissed = false }
	Connections {
		target: Settings
		function onLockFingerChanged() { if (!Settings.lockFinger) { fingerAgain.stop(); finger.abort(); root.fingerReady = false; } else root.startFinger(); }
	}

	function checkCaps(): void { capsCheck.running = true; }
	Process {
		id: capsCheck
		command: ["hyprctl", "devices", "-j"]
		stdout: StdioCollector {
			onStreamFinished: {
				try {
					const keyboards = JSON.parse(text).keyboards ?? [];
					const main = keyboards.find(k => k.main) ?? keyboards[0];
					root.caps = !!main?.capsLock;
				} catch (e) {}
			}
		}
	}
	Process {
		id: faceLook
		running: root.user !== ""
		command: ["sh", "-c", 'for f in "$HOME/.face" "$HOME/.face.icon" "/var/lib/AccountsService/icons/$USER"; do [ -f "$f" ] && [ -r "$f" ] && { echo "$f?v=$(stat -c %Y "$f")"; break; }; done']
		stdout: StdioCollector { onStreamFinished: root.face = text.trim() }
	}
	// The name to greet, from the account ("Full Name,,," in /etc/passwd)
	Process {
		running: root.user !== ""
		command: ["getent", "passwd", root.user]
		stdout: StdioCollector {
			onStreamFinished: { const full = (text.split(":")[4] ?? "").split(",")[0].trim(); if (full) root.name = full; }
		}
	}

	// Sleep: locked first (if set so), then the computer sleeps
	property bool sleeping: false // asked to sleep, waiting for the lock screen
	property bool sleepWaiting: false // logind is waiting for the lock screen before it sleeps
	function sleep(): void {
		if (!Settings.lockOnSleep) { Quickshell.execDetached(["systemctl", "suspend"]); return; }
		lock();
		sleeping = true;
		if (secure) suspend(); else sleepLate.restart();
	}
	function suspend(): void {
		sleeping = false;
		sleepLate.stop();
		Quickshell.execDetached(["systemctl", "suspend"]);
	}
	Timer { id: sleepLate; interval: 2000; onTriggered: if (root.sleeping) root.suspend() } // never kept awake by the lock screen
	function power(what: string): void {
		if (what === "sleep") sleep();
		else if (what === "restart") Quickshell.execDetached(["systemctl", "reboot"]);
		else if (what === "off") Quickshell.execDetached(["systemctl", "poweroff"]);
	}

	// logind (scripts/session.py): "loginctl lock-session", sleeping and waking, and what apps block
	function tell(line: string): void { if (session.running) session.write(line + "\n"); }
	function heard(line: string): void {
		const words = line.split(" ");
		if (words[0] === "block") blocked = words.slice(1).join(" ");
		else if (words[0] === "lock") lock();
		else if (words[0] === "sleep") {
			if (!Settings.lockOnSleep) { tell("ready"); return; }
			lock();
			if (secure) tell("ready"); else sleepWaiting = true;
		} else if (words[0] === "wake") {
			sleepWaiting = false;
			woke();
			if (locked) { fingerGone = false; startFinger(); }
		}
	}
	Process {
		id: session
		command: ["python3", Quickshell.shellPath("scripts/session.py")].concat(Settings.lockOnSleep ? ["--hold"] : [])
		running: true
		stdinEnabled: true
		stdout: SplitParser { onRead: line => root.heard(line) }
		onRunningChanged: if (!running) again.restart()
	}
	Timer { id: again; interval: 3000; onTriggered: session.running = true }
	Connections {
		target: Settings
		function onLockOnSleepChanged() { session.running = false; } // started again with it, or without --hold
	}
}
