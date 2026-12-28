import Quickshell
import QtQuick

// Project: how a second screen is used — this one only, the same on both, one long desk across
// both, or the second only. (Settings › Display has the rest: sizes, places, turning.)
SettingsPage {
	id: page
	property var got: null
	property string problem: ""
	readonly property var screens: got?.screens ?? []
	readonly property var inside: screens.find(s => s.internal) ?? screens[0] ?? null
	readonly property var other: screens.find(s => s !== inside) ?? null
	readonly property string now: !other || !inside ? "" : other.disabled ? "only" : inside.disabled ? "second" : other.mirror || inside.mirror ? "same" : "extend"
	readonly property var ways: [
		{ id: "only", name: "This screen only", icon: "screen" },
		{ id: "same", name: "The same on both", icon: "copy" },
		{ id: "extend", name: "Across both", icon: "width" },
		{ id: "second", name: "Second screen only", icon: "project" }
	]
	function look(): void { info.go(["displays"], ""); }
	function use(way: string): void {
		problem = "";
		const a = { output: inside.name }, b = { output: other.name };
		if (way === "only") b.disabled = true;
		else if (way === "second") a.disabled = true;
		else if (way === "same") b.mirror = inside.name;
		act.go(["display-set", JSON.stringify([a, b])], "");
	}
	SysCall { id: info; onAnswered: m => page.got = m }
	SysCall { id: act; onAnswered: m => { if (!m.ok) page.problem = m.error; page.look(); } }
	onShowingChanged: if (showing) look()
	Timer { interval: 4000; repeat: true; running: page.showing && !act.running; onTriggered: page.look() }

	SettingCard {
		title: "Project"
		help: "Connect a second screen or a projector, then pick how to use it."
		about: !page.got ? "Looking…" : !page.other ? "No second screen" : page.other.label || page.other.name
		Column {
			visible: page.other !== null
			height: visible ? implicitHeight : 0
			width: parent.width
			spacing: 6
			Repeater {
				model: page.ways
				Rectangle {
					required property var modelData
					readonly property bool on: page.now === modelData.id
					width: parent.width
					height: 48
					radius: 14
					color: on ? Qt.alpha(Theme.slider, 0.3) : Qt.alpha(Theme.text, hit.containsMouse ? 0.08 : 0.04)
					border { width: on ? 1.5 : 0; color: Qt.alpha(Theme.slider, 0.8) }
					Icon { x: 14; anchors.verticalCenter: parent.verticalCenter; name: modelData.icon; size: 20 }
					Text { x: 48; anchors.verticalCenter: parent.verticalCenter; text: modelData.name; color: Theme.text; font.pixelSize: 14 }
					MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: page.use(modelData.id) }
				}
			}
			Text { visible: page.problem !== ""; width: parent.width; wrapMode: Text.Wrap; text: page.problem; color: Theme.warning; font.pixelSize: 12 }
		}
	}
	SettingCard {
		title: "Cast to a TV"
		visible: page.got !== null
		about: page.got?.cast ? "" : "Not installed"
		help: page.got?.cast ? "Opens Network Displays to pick a TV or screen on your network." : "Casting needs GNOME Network Displays. It comes from the AUR, so it's built on this computer from its makers' source; awl's terminal shows you what it's going to do first."
		side: PillButton {
			visible: page.got?.cast ?? false
			text: "Open"
			icon: "cast"
			onClicked: Quickshell.execDetached(["sh", "-c", "command -v gnome-network-displays >/dev/null && exec gnome-network-displays || exec flatpak run org.gnome.NetworkDisplays"])
		}
		InstallHint {
			visible: page.got !== null && !(page.got?.cast ?? false)
			command: "paru -S --needed gnome-network-displays"
			onCheckAgain: page.look()
		}
	}
}
