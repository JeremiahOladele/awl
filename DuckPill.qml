import QtQuick

// Above the dock's clock while a call, a game or a video has the other sounds lowered (Duck.qml). A click
// leaves them alone until it's over, whatever else starts to play, and another click lowers them again.
Rectangle {
	id: root
	readonly property var hint: !hit.containsMouse ? null : Duck.leaving
		? { title: "Other sounds left alone", detail: "Whatever plays, until it's over. Click to lower them again" }
		: { title: Duck.loudName && Duck.loudName !== "this" ? `Lowered for ${Duck.loudName}` : "Other sounds lowered", detail: "Click to leave them alone until it's over" }
	width: 40
	height: 40
	radius: width / 2
	visible: opacity > 0
	opacity: Duck.switchable ? 1 : 0
	color: Duck.leaving ? Qt.alpha(Theme.slider, hit.containsMouse ? 0.5 : 0.36) : Qt.alpha(Theme.text, hit.containsMouse ? 0.16 : 0.07)
	border { width: 1; color: Qt.alpha(Theme.text, 0.10) }
	Behavior on opacity { NumberAnimation { duration: Theme.ms(220) } }
	Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
	VolumeIcon { anchors.centerIn: parent; color: Theme.text; level: Duck.leaving ? 1 : 0.3 }
	MouseArea {
		id: hit
		anchors.fill: parent
		enabled: Duck.switchable
		hoverEnabled: true
		cursorShape: Qt.PointingHandCursor
		onClicked: Duck.toggleLetBe()
	}
}
