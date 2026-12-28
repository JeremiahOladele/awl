import Quickshell
import Quickshell.Services.UPower
import QtQuick

// Config › Lock: the lock screen (Lock.qml) and what doing nothing for a while does (Idle.qml).
Column {
	id: root
	width: parent.width
	spacing: 12

	// A desktop has no battery: the plugged-in times are the only ones (Idle.qml), so those are set here
	readonly property bool hasBattery: UPower.devices.values.some(d => d.isLaptopBattery)
	function minutes(v: real): string { return v <= 0 ? "Never" : v < 60 ? `${Math.round(v)} min` : `${Math.floor(v / 60)} h${v % 60 ? " " + Math.round(v % 60) + " min" : ""}`; }

	SettingCard {
		title: "Lock screen"
		about: "Super + L locks the screen, and so does Lock in the power menu. Your password unlocks it."
		side: PillButton {
			height: 34
			text: "Lock now"
			icon: "lock"
			onClicked: Quickshell.execDetached(["qs", "-p", Quickshell.shellPath("shell.qml"), "ipc", "call", "lock", "now"])
		}
	}

	SettingRow {
		setting: "lockAfter"
		title: "Lock after"
		about: "Doing nothing for this long locks the screen. All the way down never does."
		from: 0
		to: 30
		step: 1
		format: v => root.minutes(v)
	}
	SettingRow {
		setting: root.hasBattery ? "screenOff" : "screenOffPlugged"
		title: "Turn the screen off after"
		about: (root.hasBattery ? "On battery. Plugged in has its own time in Settings › Power. " : "") + "On the lock screen it turns off after a minute."
		from: 0
		to: 60
		step: 1
		format: v => root.minutes(v)
	}
	SettingRow {
		setting: root.hasBattery ? "sleepAfter" : "sleepPlugged"
		title: "Sleep after"
		about: !root.hasBattery ? "Doing nothing for this long, it sleeps. All the way down never does."
			: "On battery. " + (Settings.sleepPlugged > 0 ? "Plugged in, after " + root.minutes(Settings.sleepPlugged) : "Plugged in, it never sleeps by itself") + ": Settings › Power."
		from: 0
		to: root.hasBattery ? 120 : 180
		step: 5
		format: v => root.minutes(v)
	}

	SettingCard {
		title: "Dim first"
		about: "The screen dims a little, 20 seconds before it locks or turns off. Move the mouse to stop it."
		side: Toggle { on: Settings.dimFirst; onToggled: on => Settings.set("dimFirst", on) }
	}
	SettingCard {
		title: "Lock before sleeping"
		about: root.hasBattery ? "Also when the lid closes, so waking up shows the lock screen." : "So waking up shows the lock screen."
		side: Toggle { on: Settings.lockOnSleep; onToggled: on => Settings.set("lockOnSleep", on) }
	}
	SettingCard {
		title: "Fingerprint"
		about: Finger.known && !Finger.reader ? "This computer has no fingerprint reader, so it unlocks with your password."
			: Finger.known && !Finger.ready ? "Unlock by touching the fingerprint reader too, once you've added a finger. Your password always works."
			: "Unlock by touching the fingerprint reader too, with a finger you've added. Your password always works."
		side: Toggle { visible: !Finger.known || Finger.reader; on: Settings.lockFinger; onToggled: on => Settings.set("lockFinger", on) }
		InstallHint {
			visible: !Finger.known || Finger.reader
			action: "Add a finger"
			icon: "plus"
			command: "fprintd-enroll"
		}
	}
	SettingCard {
		title: "What's playing"
		about: "Shows the song or video playing on the lock screen, with its buttons."
		side: Toggle { on: Settings.lockMedia; onToggled: on => Settings.set("lockMedia", on) }
	}
}
