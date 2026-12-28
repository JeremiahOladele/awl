import Quickshell
import QtQuick

// Date and time: the time zone (looked up by city or region), the clock set from the internet, and
// a 12- or 24-hour clock. Changing the zone or the internet clock asks for permission.
SettingsPage {
	id: page
	property var got: null
	property string problem: ""
	property bool picking: false
	SystemClock { id: clock; precision: SystemClock.Minutes }
	SysCall { id: info; onAnswered: m => page.got = m }
	SysCall {
		id: act
		onAnswered: m => {
			page.problem = m.ok ? "" : m.error;
			if (m.ok) page.picking = false;
			info.go(["time"], "");
		}
	}
	onShowingChanged: if (showing && !got) info.go(["time"], "")
	function nice(zone: string): string { return zone.replace(/_/g, " ").split("/").reverse().join(", "); }
	readonly property var matches: {
		const want = zoneField.text.trim().toLowerCase().replace(/ /g, "_");
		if (!got || !want) return [];
		return got.zones.filter(z => z.toLowerCase().includes(want)).slice(0, 8);
	}

	SettingCard {
		title: "Time"
		lit: page.flash === title
		about: Qt.formatDateTime(clock.date, "dddd, d MMMM yyyy")
		Text {
			text: Qt.formatDateTime(clock.date, Settings.clock24 ? "HH:mm" : "h:mm AP")
			color: Theme.text
			font { pixelSize: 30; weight: Font.DemiBold }
		}
	}
	SettingCard {
		title: "24-hour clock"
		lit: page.flash === title
		about: Settings.clock24 ? "The dock and the lock screen show 17:30." : "The dock and the lock screen show 5:30 PM."
		side: Toggle { on: Settings.clock24; onToggled: on => Settings.set("clock24", on) }
	}
	SettingCard {
		title: "Set the time automatically"
		lit: page.flash === title
		about: !page.got ? "Looking…" : page.got.auto ? (page.got.synced ? "Set from the internet, and right." : "Set from the internet, once it's connected.")
			: "Off: the clock keeps its own time."
		side: Toggle {
			enabled: page.got !== null && page.got.canAuto && !act.running
			on: page.got?.auto ?? false
			onToggled: on => act.go(["time-auto", on ? "on" : "off"], "")
		}
	}
	SettingCard {
		title: "Time zone"
		lit: page.flash === title
		about: page.got ? page.nice(page.got.zone) : "Looking…"
		side: PillButton {
			visible: !page.picking
			height: 34
			text: "Change"
			icon: "globe"
			onClicked: { page.picking = true; page.problem = ""; zoneField.text = ""; Qt.callLater(() => zoneField.take()); }
		}
		Column {
			width: parent.width
			spacing: 6
			Row {
				visible: page.picking
				spacing: 8
				Field { id: zoneField; width: 300; height: 38; icon: "search"; hint: "A city or region, like London"; onAccepted: if (page.matches.length) act.go(["time-zone", page.matches[0]], "") }
				PillButton { height: 38; text: "Cancel"; onClicked: page.picking = false }
			}
			Repeater {
				model: page.picking ? page.matches : []
				Rectangle {
					required property var modelData
					width: parent.width
					height: 38
					radius: 12
					color: Qt.alpha(Theme.text, pick.containsMouse ? 0.1 : 0.04)
					Text { x: 14; anchors.verticalCenter: parent.verticalCenter; text: page.nice(parent.modelData); color: Theme.text; font.pixelSize: 13 }
					Text { anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter } text: parent.modelData; color: Theme.textDim; font.pixelSize: 11 }
					MouseArea { id: pick; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: act.go(["time-zone", parent.modelData], "") }
				}
			}
			Text {
				visible: page.problem !== "" || act.running
				width: parent.width
				wrapMode: Text.Wrap
				text: act.running ? "Changing… you may be asked for permission." : page.problem
				color: page.problem ? Theme.warning : Theme.textDim
				font.pixelSize: 12
			}
		}
	}
}
