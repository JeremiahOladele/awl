import Quickshell
import QtQuick

// The status menu's voice list: Audio Labs' voices (LabVoices.qml), your own first, popped out over
// the menu instead of making it longer. Choosing one sets the clean mic's knobs live.
Rectangle {
	id: pop
	property real most: 300 // the tallest it may be, so it stays inside the menu
	signal chose
	signal leave // Audio Labs was opened: the menu goes away

	readonly property real rowH: 36
	height: Math.min(most, list.height + labs.height + 14)
	radius: 16
	color: Theme.base // solid, so the menu doesn't show through it
	border { width: 1; color: Qt.alpha(Theme.text, 0.14) }

	// opened: scrolled so the voice in use shows
	onVisibleChanged: if (visible) Qt.callLater(() => {
		const at = LabVoices.all.findIndex(v => v.name === LabVoices.current);
		scroll.contentY = Math.max(0, Math.min(list.height - scroll.height, at * (rowH + 2) - rowH * 2));
	})
	MouseArea { anchors.fill: parent } // clicks between rows stay here

	Flickable {
		id: scroll
		x: 6; y: 6
		width: parent.width - 12
		height: parent.height - labs.height - 14
		contentHeight: list.height
		clip: true
		boundsBehavior: Flickable.StopAtBounds
		Column {
			id: list
			width: parent.width
			spacing: 2
			Repeater {
				model: LabVoices.all
				Rectangle {
					id: row
					required property var modelData
					readonly property bool chosen: LabVoices.current === modelData.name
					readonly property bool usable: LabVoices.swh || !modelData.set.pitch
					width: list.width
					height: pop.rowH
					radius: 11
					opacity: usable ? 1 : 0.45
					color: chosen ? Qt.alpha(Theme.slider, 0.28) : rowHit.containsMouse ? Qt.alpha(Theme.text, 0.09) : "transparent"
					Text {
						id: rowName
						x: 12
						anchors.verticalCenter: parent.verticalCenter
						text: row.modelData.name
						color: Theme.text
						font { pixelSize: 13; weight: row.chosen ? Font.DemiBold : Font.Normal }
					}
					Text {
						anchors { left: rowName.right; leftMargin: 10; right: rowCheck.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
						elide: Text.ElideRight
						text: row.usable ? row.modelData.about : "Needs swh-plugins"
						color: Theme.textDim
						font.pixelSize: 12
					}
					Icon {
						id: rowCheck
						anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
						name: "check"; size: 15
						visible: row.chosen
					}
					MouseArea {
						id: rowHit
						anchors.fill: parent
						hoverEnabled: true
						enabled: row.usable
						cursorShape: Qt.PointingHandCursor
						onClicked: { LabVoices.choose(row.modelData.name); pop.chose(); }
					}
				}
			}
		}
	}
	FilesScrollBar { flick: scroll; visible: list.height > scroll.height; anchors { right: parent.right; top: scroll.top; bottom: scroll.bottom; rightMargin: 2 } }
	Rectangle {
		id: labs
		x: 6
		anchors { bottom: parent.bottom; bottomMargin: 6 }
		width: parent.width - 12
		height: pop.rowH
		radius: 11
		color: labsHit.containsMouse ? Qt.alpha(Theme.text, 0.09) : Qt.alpha(Theme.text, 0.04)
		Icon { id: labsIcon; x: 12; anchors.verticalCenter: parent.verticalCenter; name: "edit"; size: 15; color: Theme.textDim }
		Text { anchors { left: labsIcon.right; leftMargin: 8; verticalCenter: parent.verticalCenter } text: "Tune your own in Audio Labs"; color: Theme.textDim; font.pixelSize: 13 }
		MouseArea {
			id: labsHit
			anchors.fill: parent
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			onClicked: { pop.leave(); Quickshell.execDetached(["python3", Quickshell.shellPath("scripts/audio-labs.py")]); }
		}
	}
}
