pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// How awl is running: the mode (regular or gaming) and whether the computer is kept awake.
// Both last until they are turned off, across restarts (~/.local/state/awl/mode.json).
//
// Gaming mode: pushing the cursor against a screen edge opens nothing (games that let the cursor
// roam would otherwise pull out menus), the rim of the glass stops watching the screen (Live becomes
// Plain), nothing is blurred behind it, and moving wallpapers and the desktop's lyrics rest. Lex is off too (Voice.qml), freeing his models' memory. Turning it off brings all of it back as it was; your settings
// themselves are never changed.
Singleton {
	id: root
	readonly property bool gaming: adapter.mode === "gaming"
	readonly property string mode: adapter.mode
	readonly property bool awake: adapter.awake
	readonly property var modes: [
		{ id: "regular", name: "Regular", icon: "screen", about: "Everything as you set it" },
		{ id: "gaming", name: "Gaming", icon: "gamepad", about: "Screen edges open nothing · lighter glass" }
	]
	function setMode(id: string): void { adapter.mode = id; save.restart(); }
	function toggleGaming(): void {
		setMode(gaming ? "regular" : "gaming");
		Clipper.say(gaming ? "Gaming mode: screen edges won't open anything" + (Settings.voiceOn ? ", and Lex is off" : "") : "Back to regular mode");
	}
	function setAwake(on: bool): void { adapter.awake = on; save.restart(); }

	Timer { id: save; interval: 50; onTriggered: file.writeAdapter() }
	FileView {
		id: file
		path: Settings.folder + "/mode.json"
		blockLoading: true
		printErrors: false
		watchChanges: true
		onFileChanged: if (!save.running) reload()
		onSaved: if (!save.running) reload()
		JsonAdapter {
			id: adapter
			property string mode: "regular"
			property bool awake: false
		}
	}

	// Keeping awake: no sleeping or dimming for being left alone. (Closing the lid still sleeps.)
	// The screen's own inhibitor is in Frame (IdleInhibitor); this one covers the system.
	Process {
		running: root.awake
		command: ["systemd-inhibit", "--what=idle:sleep", "--who=awl", "--why=Keep awake is on", "--mode=block", "sleep", "infinity"]
	}
}
