import QtQuick

Rectangle {
	id: root
	property string text
	property string icon: ""
	property bool strong: false // the main thing to do
	property color tone: Theme.text
	readonly property bool hovered: press.containsMouse
	signal clicked
	implicitWidth: content.width + 36
	implicitHeight: 40
	radius: height / 2
	opacity: enabled ? 1 : 0.45
	color: strong ? Qt.lighter(Theme.slider, press.pressed ? 0.9 : press.containsMouse ? 1.1 : 1)
		: Qt.alpha(tone, press.pressed ? 0.28 : press.containsMouse ? 0.22 : 0.14)
	readonly property color writing: strong ? Theme.ink : tone
	Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
	Row {
		id: content
		anchors.centerIn: parent
		spacing: 9
		Icon { visible: root.icon !== ""; name: root.icon; size: 18; color: root.writing; anchors.verticalCenter: parent.verticalCenter }
		Text { text: root.text; color: root.writing; font { pixelSize: 14; weight: Font.DemiBold } }
	}
	MouseArea {
		id: press
		anchors.fill: parent
		hoverEnabled: true
		cursorShape: Qt.PointingHandCursor
		onClicked: root.clicked()
	}
}
