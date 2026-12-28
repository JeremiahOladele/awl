import QtQuick

// A small chip in the status menu: a saved workspace (which can be forgotten), or a time autosave
// can go back to. Its own file, not an inline component: Quickshell 0.3.2's live reload refuses an
// inline component added to a file it has already loaded ("X is not a type").
Rectangle {
	id: chip
	property string text
	property string tip
	property bool forgettable: false
	signal clicked
	signal forget
	property bool sure: false
	height: 30
	width: Math.min(chipText.implicitWidth + 24 + (forgettable ? 20 : 0), 200)
	radius: 15
	color: sure ? Qt.alpha(Theme.danger, 0.25) : chipHit.containsMouse ? Qt.alpha(Theme.slider, 0.35) : Qt.alpha(Theme.text, 0.08)
	Text {
		id: chipText
		x: 12
		anchors.verticalCenter: parent.verticalCenter
		width: chip.width - 24 - (chip.forgettable ? 20 : 0)
		elide: Text.ElideRight
		text: chip.sure ? "Forget it?" : chip.text
		color: Theme.text
		font.pixelSize: 12
	}
	MouseArea { id: chipHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { if (chip.sure) chip.sure = false; else chip.clicked(); } }
	Tip { visible: chipHit.containsMouse && !goneHit.containsMouse && chip.tip !== ""; text: chip.tip }
	// your saved workspaces can be forgotten: a second click within 4 seconds
	Icon {
		visible: chip.forgettable
		anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
		name: chip.sure ? "check" : "close"; size: 12
		color: chip.sure || goneHit.containsMouse ? Theme.danger : Theme.textDim
		MouseArea {
			id: goneHit
			anchors { fill: parent; margins: -7 }
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			onClicked: { if (chip.sure) chip.forget(); else { chip.sure = true; unsure.restart(); } }
		}
		Timer { id: unsure; interval: 4000; onTriggered: chip.sure = false }
	}
}
