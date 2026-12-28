import QtQuick

// A plain button in Notes: an icon, and a word or two if there's room. `tip` shows on hover.
Rectangle {
	id: b
	property string icon
	property string text
	property string tip
	property color tone: Theme.text
	property bool on: false
	property bool tipLeft: false // the tip grows to the left, for buttons at the right edge
	property real textSize: 13
	property bool textBold: false
	property bool textItalic: false
	property bool textUnderline: false
	property bool textStrike: false
	property string textFamily: ""
	signal clicked
	implicitWidth: row.width + (text !== "" ? 22 : 16)
	width: implicitWidth
	height: 34
	radius: 10
	opacity: enabled ? 1 : 0.45
	color: Qt.alpha(b.on ? AppLook.accent : Theme.text, b.on ? 0.28 : hit.pressed ? 0.16 : hit.containsMouse ? 0.08 : 0)
	Behavior on color { ColorAnimation { duration: Theme.ms(110) } }
	Row {
		id: row
		anchors.centerIn: parent
		spacing: 7
		Icon { visible: b.icon !== ""; name: b.icon; size: 16; color: b.tone; anchors.verticalCenter: parent.verticalCenter }
		Text {
			visible: b.text !== ""
			text: b.text
			color: b.tone
			font { pixelSize: b.textSize; bold: b.textBold; italic: b.textItalic; underline: b.textUnderline; strikeout: b.textStrike; family: b.textFamily || Qt.application.font.family }
			anchors.verticalCenter: parent.verticalCenter
		}
	}
	MouseArea {
		id: hit
		anchors.fill: parent
		hoverEnabled: true
		cursorShape: Qt.PointingHandCursor
		onClicked: b.clicked()
	}
	Rectangle {
		visible: b.tip !== "" && hit.containsMouse && !hit.pressed
		z: 100
		x: b.tipLeft ? b.width - width : (b.width - width) / 2
		y: -height - 6
		width: tipText.implicitWidth + 18
		height: 28
		radius: 8
		color: Theme.light ? "#2a2638" : "#e6e3f0"
		Text { id: tipText; anchors.centerIn: parent; text: b.tip; color: Theme.light ? "#f4f2fa" : "#1c1a28"; font.pixelSize: 12 }
	}
}
