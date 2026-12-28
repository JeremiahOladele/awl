import QtQuick

// A tab's site icon, or its first letter on a small tile while there is none.
Item {
	id: root
	property var tab
	property color tile: Fl.raised
	property real size: 16
	width: size
	height: size
	readonly property bool special: !tab || tab.kind !== "web"
	Rectangle {
		anchors.fill: parent
		radius: root.size / 4
		visible: img.status !== Image.Ready || root.special
		color: root.tile
		Ico {
			visible: root.special
			anchors.centerIn: parent
			size: root.size * 0.75
			readonly property string kind: root.tab ? root.tab.kind : ""
			readonly property bool page: kind === "downloads" || kind === "passwords" || kind === "settings"
			d: kind === "downloads" ? Fl.icons.download : kind === "passwords" ? Fl.icons.key : kind === "settings" ? Fl.icons.gear : Fl.icons.flame
			color: page ? Fl.text : Fl.accent
			filled: !page
		}
		Text {
			visible: !root.special
			anchors.centerIn: parent
			text: root.tab ? (Fl.host(root.tab.url) || root.tab.title || "?").charAt(0).toUpperCase() : ""
			color: Fl.text
			font.pixelSize: root.size * 0.6
			font.weight: Font.Bold
		}
	}
	Image {
		id: img
		anchors.fill: parent
		visible: !root.special
		source: root.tab && !root.special ? root.tab.icon : ""
		sourceSize: Qt.size(root.size * 2, root.size * 2)
		asynchronous: true
	}
}
