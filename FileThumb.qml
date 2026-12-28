import QtQuick

// A file's small picture: the one the engine made, or its kind's color with its ending on it.
Rectangle {
	id: root
	property string thumb
	property string kind: "other"
	property string ext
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
}
