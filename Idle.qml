import Quickshell
import Quickshell.Wayland
import Quickshell.Services.UPower
import QtQuick

// Doing nothing for a while (Config › Lock): the screen dims a little, then it locks, the screen
// turns off and the computer sleeps. Any key or movement brings the screen back. Keep awake, gaming
// mode and apps that keep the screen on (a video playing, a game) hold all of it off. On the lock
// screen the screen turns off after a minute.
Scope {
	id: root

	readonly property bool kept: Mode.awake || Mode.keepsAwake || Lock.blocked.split(":").includes("idle")
	// In seconds, 0 = never
	readonly property int lockAt: Math.round(Settings.lockAfter * 60)
	// on battery and plugged in each have their own (Settings › Power)
	readonly property bool battery: UPower.onBattery
	readonly property int offAt: Math.round((battery ? Settings.screenOff : Settings.screenOffPlugged) * 60)
	readonly property int sleepAt: Math.round((battery ? Settings.sleepAfter : Settings.sleepPlugged) * 60)
	// Dimming comes a little before whichever is first, locking or the screen turning off
	readonly property int dimAt: {
		const next = [lockAt, offAt].filter(t => t > 0);
		if (!Settings.dimFirst || next.length === 0) return 0;
		const first = Math.min(...next);
		return first > 30 ? first - 20 : 0;
	}
	readonly property bool dimmed: dim.isIdle && !Lock.locked

	// An IdleMonitor keeps the time it was turned on with, so each is turned off and on again when
	// a time changes (the settings load just after the shell starts, too)
	// (after the change has settled, not while a binding is still reading it)
	property bool fresh: true
	function retime(): void { fresh = false; Qt.callLater(refresh); }
	function refresh(): void { fresh = true; }
	onLockAtChanged: Qt.callLater(retime)
	onOffAtChanged: Qt.callLater(retime)
	onSleepAtChanged: Qt.callLater(retime)
	onDimAtChanged: Qt.callLater(retime)

	property bool screensOn: true
	property bool lidShut: false // Power.qml: the lid closed with "turn the screen off": it stays off
	function screens(on: bool): void {
		if (on === screensOn) return;
		screensOn = on;
		Quickshell.execDetached(["hyprctl", "dispatch", `hl.dsp.dpms({ action = "${on ? "on" : "off"}" })`]);
	}
	Connections {
		target: Lock
		function onWoke() { root.screensOn = false; root.screens(true); }
	}

	IdleMonitor {
		id: dim
		enabled: root.fresh && !root.kept && root.dimAt > 0 && !Lock.locked
		timeout: root.dimAt
	}
	IdleMonitor {
		enabled: root.fresh && !root.kept && root.lockAt > 0 && !Lock.locked
		timeout: root.lockAt
		onIsIdleChanged: if (isIdle) Lock.lock()
	}
	IdleMonitor {
		enabled: root.fresh && !root.kept && root.offAt > 0
		timeout: root.offAt
		onIsIdleChanged: if (!root.lidShut) root.screens(!isIdle)
	}
	IdleMonitor { // on the lock screen, apps keeping the screen on don't count
		enabled: Lock.secure && !Mode.awake
		respectInhibitors: false
		timeout: 60
		onIsIdleChanged: root.screens(!isIdle)
	}
	IdleMonitor {
		enabled: root.fresh && !root.kept && root.sleepAt > 0
		timeout: root.sleepAt
		onIsIdleChanged: if (isIdle) Lock.sleep()
	}

	// The dimming: a dark layer over everything that lets every click through
	Variants {
		model: Quickshell.screens
		PanelWindow {
			required property var modelData
			screen: modelData
			visible: shade.opacity > 0
			color: "transparent"
			anchors { top: true; bottom: true; left: true; right: true }
			exclusionMode: ExclusionMode.Ignore
			WlrLayershell.layer: WlrLayer.Overlay
			WlrLayershell.namespace: "awl-dim"
			mask: Region {}
			Rectangle {
				id: shade
				anchors.fill: parent
				color: "#000000"
				opacity: root.dimmed ? 0.55 : 0
				// slowly into the dark, quickly back out (by where it is going: set before it starts)
				Behavior on opacity {
					id: fade
					NumberAnimation { duration: fade.targetValue > 0 ? 3000 : 250; easing.type: Easing.InOutQuad }
				}
			}
		}
	}
}
