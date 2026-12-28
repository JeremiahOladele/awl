import QtQuick

// The live icon of one thing the dock's small pill can show (SystemState.choices), by its id.
Item {
	id: root
	property string what
	property color color: Theme.text
	readonly property var info: SystemState.about(what)
	implicitWidth: 20
	implicitHeight: 20

	NetworkIcon {
		visible: root.what === "network"
		anchors.centerIn: parent
		kind: SystemState.network.kind
		level: SystemState.network.level
	}
	BluetoothIcon {
		visible: root.what === "bluetooth"
		anchors.centerIn: parent
		kind: SystemState.bluetooth.kind
	}
	BatteryIcon {
		visible: root.what === "battery"
		anchors.centerIn: parent
		kind: SystemState.battery?.kind ?? "battery"
		level: SystemState.battery?.level ?? 1
	}
	VolumeIcon {
		visible: root.what === "volume"
		anchors.centerIn: parent
		color: root.color
		level: !SystemState.audio || SystemState.audio.muted ? 0 : Math.min(1, SystemState.audio.volume)
	}
	SunIcon {
		visible: root.what === "brightness"
		anchors.centerIn: parent
		color: root.color
		level: Math.max(0, SystemState.light)
	}
	Icon {
		readonly property string named: ({ airplane: "plane", hotspot: "hotspot", mobile: "antenna", project: "project", awake: "coffee", gaming: "gamepad", notifications: "bell" })[root.what] ?? ""
		visible: named !== ""
		anchors.centerIn: parent
		name: named
		size: 18
		color: root.color
		solid: true
	}
	ClipperMark {
		visible: root.what === "clipper"
		anchors.centerIn: parent
		size: 20
		color: Clipper.recording ? (Clipper.overLimit ? Theme.warning : "#e5484d") : root.color
	}
	// How many notifications wait
	Rectangle {
		visible: root.what === "notifications" && (root.info?.count ?? 0) > 0
		x: parent.width - width / 2 - 1
		y: -4
		width: Math.max(14, count.width + 6)
		height: 14
		radius: 7
		color: Theme.slider
		Text { id: count; anchors.centerIn: parent; text: root.info?.count > 99 ? "99+" : root.info?.count ?? ""; color: Theme.ink; font { pixelSize: 9; weight: Font.Bold } }
	}
}
