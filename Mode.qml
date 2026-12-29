pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// How awl is running: the mode (regular or gaming) and whether the computer is kept awake.
// Both last until they are turned off, across restarts (~/.local/state/awl/mode.json).
//
// What gaming mode does is picked in Config › Gaming (Settings.game*). As it comes: pushing the cursor
// against a screen edge opens nothing (games that let the cursor roam would otherwise pull out menus),
// nothing is blurred and the rim of the glass stops watching the screen (Live becomes Plain), moving
// wallpapers and the desktop's lyrics rest, the island shows notifications but no music, Lex is off
// (freeing his models' memory), and the computer stays awake. Turning it off brings all of it back as it
// was; your settings themselves are never changed. The rest of awl asks for the ones below, not `gaming`.
Singleton {
	id: root
	readonly property bool gaming: adapter.mode === "gaming"
	readonly property string mode: adapter.mode
	readonly property bool awake: adapter.awake
	readonly property bool edgesOff: gaming && Settings.gameEdges
	readonly property bool blurOff: gaming && Settings.gameBlur
	readonly property bool wallpaperOff: gaming && Settings.gameWallpaper
	readonly property bool lyricsOff: gaming && Settings.gameLyrics
	readonly property bool musicOff: gaming && Settings.gameMusic  // in the island
	readonly property string notes: gaming ? Settings.gameNotes : "all"
	readonly property bool lexOff: gaming && Settings.gameLex
	readonly property bool replayOff: gaming && Settings.gameReplay
	readonly property bool keepsAwake: gaming && Settings.gameAwake
	readonly property bool fullPower: gaming && Settings.gamePower // GamePower.qml
	property alias powerBefore: adapter.powerBefore // the power profile to go back to; "" = not changed
	onPowerBeforeChanged: save.restart()
	readonly property var modes: [
		{ id: "regular", name: "Regular", icon: "screen", about: "Everything as you set it" },
		{ id: "gaming", name: "Gaming", icon: "gamepad", about: "What you picked in Config › Gaming rests" }
	]
	function setMode(id: string): void { adapter.mode = id; save.restart(); }
	function toggleGaming(): void {
		setMode(gaming ? "regular" : "gaming");
		const off = [edgesOff ? "screen edges won't open anything" : "", lexOff && Settings.voiceOn ? "Lex is off" : ""].filter(w => w).join(", and ");
		Clipper.say(!gaming ? "Back to regular mode" : off ? "Gaming mode: " + off : "Gaming mode is on");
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
			property string powerBefore: ""
		}
	}

	// Keeping awake: no sleeping or dimming for being left alone. (Closing the lid still sleeps.)
	// The screen's own inhibitor is in Frame (IdleInhibitor); this one covers the system.
	Process {
		running: root.awake && Apps.shell // not a second time from Config's window
		command: ["systemd-inhibit", "--what=idle:sleep", "--who=awl", "--why=Keep awake is on", "--mode=block", "sleep", "infinity"]
	}
}
