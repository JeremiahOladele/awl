import QtQuick

// A file's small picture: the one the engine made, or its kind's color with its ending on it. A script
// that can be run has a small play mark in its corner; one that is only read by others doesn't.
Rectangle {
	id: root
	property string thumb
	property string kind: "other"
	property string ext
	property bool runs: false // a script to run
	property bool fit: false // the whole picture, not filled to the edges
	readonly property var look: FilesLook.kind(kind)
	radius: Math.min(10, width / 5)
	color: picture.status === Image.Ready ? (fit ? "transparent" : "#00000000") : look.color
	clip: true
	Image {
		id: picture
		anchors.fill: parent
		visible: root.thumb !== ""
		source: root.thumb ? "file://" + root.thumb : ""
		sourceSize.width: 480
		fillMode: root.fit ? Image.PreserveAspectFit : Image.PreserveAspectCrop
		asynchronous: true
		cache: false
	}
	Text {
		visible: picture.status !== Image.Ready
		anchors.centerIn: parent
		width: parent.width - 4
		horizontalAlignment: Text.AlignHCenter
		elide: Text.ElideRight
		text: root.ext ? root.ext.toUpperCase().slice(0, 4) : ""
		color: "#1c1a28"
		font { pixelSize: Math.max(8, Math.min(22, root.width / 3.4)); weight: Font.Bold }
	}
	Rectangle {
		visible: root.runs
		anchors { right: parent.right; bottom: parent.bottom; margins: Math.max(1, width / 10) }
		width: Math.max(13, Math.min(26, Math.min(root.width, root.height) / 3.6)); height: width; radius: width / 2
		color: "#1c1a28"
		Icon { anchors.centerIn: parent; anchors.horizontalCenterOffset: parent.width / 30; name: "play"; size: parent.width * 0.58; color: root.look.color }
	}
}
