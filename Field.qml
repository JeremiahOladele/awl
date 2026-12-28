import QtQuick

// A rounded text box. `hidden` is for passwords, with an eye to show what was typed.
Rectangle {
	id: root
	property alias text: input.text
	property string hint
	property bool hidden: false
	property bool shown: false
	property string icon: ""
	signal accepted
	function take(): void { input.forceActiveFocus(); }
	implicitWidth: 280
	implicitHeight: 42
	radius: 21
	color: Qt.alpha(Theme.text, 0.09)
	border { width: 1; color: Qt.alpha(Theme.text, input.activeFocus ? 0.3 : 0.14) }
	Icon {
		id: mark
		visible: root.icon !== ""
		anchors { left: parent.left; leftMargin: 15; verticalCenter: parent.verticalCenter }
		name: root.icon
		size: 17
		color: Theme.textDim
	}
	TextInput {
		id: input
		anchors { left: root.icon ? mark.right : parent.left; leftMargin: root.icon ? 11 : 18; right: eye.visible ? eye.left : parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
		color: Theme.text
		selectionColor: Qt.alpha(Theme.slider, 0.6)
		font.pixelSize: 14
		clip: true
		selectByMouse: true
		echoMode: root.hidden && !root.shown ? TextInput.Password : TextInput.Normal
		onAccepted: root.accepted()
		Text { visible: input.text === ""; text: root.hint; color: Theme.textDim; font: input.font }
	}
	Icon {
		id: eye
		visible: root.hidden
		anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
		name: "eye"
		size: 17
		color: root.shown ? Theme.text : Theme.textDim
		MouseArea { anchors { fill: parent; margins: -6 } cursorShape: Qt.PointingHandCursor; onClicked: root.shown = !root.shown }
	}
}
