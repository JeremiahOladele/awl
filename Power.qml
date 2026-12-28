import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import QtQuick

// What Settings › Power says to do (Idle.qml does the times for doing nothing):
// - the lid: closing it sleeps (logind does that itself), locks, turns the screen off, or nothing.
//   For anything but sleeping, awl asks logind to leave the lid to it (systemd-inhibit) and does it.
// - the power button: shuts down, sleeps, opens the power menu, or nothing. awl always takes the
//   button from logind and does it itself: KDE's power service (PowerDevil) keeps running in awl and
//   takes the button too, then does nothing with it outside KDE, so "leave it to logind" did nothing.
// - power saver below some battery, put back when plugged in or charged past it.
// - sleeping when the battery is nearly empty.
// Keep awake (Mode.awake) still lets the lid sleep: closing it is asked for.
Scope {
	id: root
	required property var idle      // Idle.qml, for the screen
	required property string here   // the screen in front, for the power menu

	readonly property bool battery: UPower.onBattery
	readonly property real percent: UPower.displayDevice.ready ? UPower.displayDevice.percentage * 100 : 100
	readonly property string lid: battery ? Settings.lidBattery : Settings.lidPlugged

	// ---- leaving the lid and the power button to awl
	readonly property string held: [
		Settings.lidBattery !== "sleep" || Settings.lidPlugged !== "sleep" ? "handle-lid-switch" : "",
		"handle-power-key"
	].filter(w => w).join(":")
	property bool fresh: true
	onHeldChanged: { fresh = false; Qt.callLater(() => root.fresh = true); } // started again with the new list
	Process {
		running: root.held !== "" && root.fresh && !Quickshell.env("AWL_POWER")
		command: ["systemd-inhibit", "--what=" + root.held, "--who=awl", "--why=Settings › Power says what the lid and the power button do", "--mode=block", "sleep", "infinity"]
	}

	// ---- the lid, from logind
	property bool lidClosed: false
	Process {
		running: Settings.lidBattery !== "sleep" || Settings.lidPlugged !== "sleep"
		command: ["gdbus", "monitor", "--system", "--dest", "org.freedesktop.login1", "--object-path", "/org/freedesktop/login1"]
		stdout: SplitParser {
			onRead: line => {
				const m = line.match(/'LidClosed': <(true|false)>/);
				if (m) root.lidClosed = m[1] === "true";
			}
		}
	}
	onLidClosedChanged: {
		if (lidClosed) {
			if (lid === "sleep") Lock.sleep();
			else if (lid === "lock") Lock.lock();
			else if (lid === "screen") { idle.lidShut = true; idle.screens(false); }
		} else if (idle.lidShut) {
			idle.lidShut = false;
			idle.screens(true);
		}
	}

	// ---- the power button (hyprland.lua binds it to awl:power-button)
	function button(): void {
		const what = Settings.powerButton;
		if (what === "sleep") Lock.sleep();
		else if (what === "menu") Ui.powerScreen = root.here;
		else if (what === "off") Quickshell.execDetached(["systemctl", "poweroff"]);
		// "nothing": nothing
	}

	// ---- power saver below some battery, and back once it's plugged in or charged past it
	property bool saving: false // awl turned power saver on (so it turns it off again)
	readonly property bool low: battery && Settings.batterySaver > 0 && percent <= Settings.batterySaver
	onLowChanged: {
		if (low && PowerProfiles.profile !== PowerProfile.PowerSaver) {
			saving = true;
			PowerProfiles.profile = PowerProfile.PowerSaver;
		} else if (!low && saving) {
			saving = false;
			if (PowerProfiles.profile === PowerProfile.PowerSaver) PowerProfiles.profile = PowerProfile.Balanced;
		}
	}

	// ---- nearly empty: sleep, so nothing is lost when it runs out
	readonly property bool empty: battery && Settings.lowSleep > 0 && percent <= Settings.lowSleep
	onEmptyChanged: if (empty) Lock.sleep()
}
