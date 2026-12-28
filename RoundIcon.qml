import QtQuick

// A round button with an icon, as on the Media tab; `lit` for a switch that is on (shuffle, repeat).
Rectangle {
	id: round
	property string icon
	property real iconSize: 18
	property bool lit: false
	property bool usable: true
	readonly property bool hovered: roundArea.containsMouse
	signal clicked
	width: 44; height: 44; radius: height / 2
	opacity: usable ? 1 : 0.35
	color: lit ? Qt.alpha(Theme.slider, roundArea.pressed ? 0.75 : roundArea.containsMouse ? 0.6 : 0.45)
		: Qt.alpha(Theme.text, roundArea.pressed ? 0.2 : roundArea.containsMouse ? 0.14 : 0.08)
	Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
	Icon {
		anchors.centerIn: parent
		name: round.icon
		size: round.iconSize
		color: Theme.text
		fill: ["play", "prev", "next"].includes(round.icon) ? Theme.text : "transparent"
	}
	MouseArea {
		id: roundArea
		anchors.fill: parent
		enabled: round.usable
		hoverEnabled: true
		cursorShape: Qt.PointingHandCursor
		onClicked: round.clicked()
	}
}
