import Quickshell
import Quickshell.Bluetooth
import QtQuick

// Bluetooth: on or off, what's connected, what's paired, and what's nearby to pair.
SettingsPage {
	id: page
	readonly property var adapter: Bluetooth.defaultAdapter
	readonly property var devices: adapter ? Array.from(adapter.devices.values).filter(d => d.name || d.deviceName) : []
	readonly property var known: devices.filter(d => d.paired || d.connected).sort((a, b) => b.connected - a.connected)
	readonly property var nearby: devices.filter(d => !d.paired && !d.connected)
	property string problem: ""
	// Looks for devices while the page is open
	onShowingChanged: if (adapter?.enabled) adapter.discovering = showing
	Component.onDestruction: if (adapter?.discovering) adapter.discovering = false

	function stateOf(d: var): string {
		if (d.pairing) return "Pairing…";
		if (d.state === BluetoothDeviceState.Connecting) return "Connecting…";
		if (d.state === BluetoothDeviceState.Disconnecting) return "Disconnecting…";
		if (d.connected) return "Connected" + (d.batteryAvailable ? ` · ${Math.round(d.battery * 100)}% battery` : "");
		return d.paired ? "Paired" : "";
	}
	function pairUp(d: var): void {
		problem = "";
		d.trusted = true;
		d.pair();
	}
	// Once paired, connect to it
	Instantiator {
		model: page.nearby
		delegate: Connections {
			required property var modelData
			target: modelData
			function onPairedChanged() { if (modelData.paired) modelData.connect(); }
		}
	}

	SettingCard {
		title: "Bluetooth"
		about: !page.adapter ? "This computer has no Bluetooth." : page.adapter.enabled ? (page.adapter.discovering ? "On · looking for devices" : "On") : "Off"
		side: Toggle {
			visible: page.adapter !== null
			on: page.adapter?.enabled ?? false
			onToggled: on => { page.adapter.enabled = on; if (on && page.showing) Qt.callLater(() => page.adapter.discovering = true); }
		}
	}

	component Device: Rectangle {
		id: row
		required property var modelData
		property bool open: false
		width: parent.width
		height: open ? 98 : 52
		radius: 16
		clip: true
		color: Qt.alpha(Theme.text, open ? 0.08 : tap.containsMouse ? 0.06 : 0)
		Behavior on height { NumberAnimation { duration: Theme.ms(180); easing.type: Easing.OutCubic } }
		Icon { x: 14; y: 15; name: "bluetooth"; size: 22; color: row.modelData.connected ? Theme.slider : Theme.text }
		Column {
			anchors { left: parent.left; leftMargin: 50; right: parent.right; rightMargin: 14 }
			y: row.modelData.connected || row.modelData.paired || row.modelData.pairing ? 8 : 16
			Text { width: parent.width; elide: Text.ElideRight; text: row.modelData.name || row.modelData.deviceName; color: Theme.text; font.pixelSize: 14 }
			Text { visible: text !== ""; text: page.stateOf(row.modelData); color: Theme.textDim; font.pixelSize: 11 }
		}
		MouseArea { id: tap; width: parent.width; height: 52; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: row.open = !row.open }
		Row {
			x: 50
			y: 54
			spacing: 8
			PillButton {
				visible: row.modelData.paired
				height: 34
				text: row.modelData.connected ? "Disconnect" : "Connect"
				strong: !row.modelData.connected
				onClicked: row.modelData.connected ? row.modelData.disconnect() : row.modelData.connect()
			}
			PillButton {
				visible: !row.modelData.paired
				height: 34
				text: row.modelData.pairing ? "Pairing…" : "Pair"
				strong: true
				enabled: !row.modelData.pairing
				onClicked: page.pairUp(row.modelData)
			}
			PillButton { visible: row.modelData.paired; height: 34; text: "Forget"; icon: "trash"; tone: Theme.danger; onClicked: row.modelData.forget() }
		}
	}

	SettingCard {
		title: "Your devices"
		visible: (page.adapter?.enabled ?? false) && page.known.length > 0
		Column {
			width: parent.width
			spacing: 4
			Repeater { model: page.known; Device {} }
		}
	}
	SettingCard {
		title: "Nearby"
		visible: page.adapter?.enabled ?? false
		about: page.nearby.length ? "" : "Looking…"
		help: "Put the device in pairing mode (most have a button for it), then pick it here."
		Column {
			width: parent.width
			spacing: 4
			Repeater { model: page.nearby; Device {} }
		}
	}
}
