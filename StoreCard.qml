import Quickshell.Widgets
import QtQuick

// One app in the installer's grid or list.
Rectangle {
	id: root
	required property var modelData
	property bool row: false
	property var job: null
	readonly property bool working: job !== null && !job.ended && job.id === modelData.id
	signal clicked
	radius: 18
	color: Qt.alpha(Theme.text, press.containsMouse ? 0.13 : 0.06)
	Behavior on color { ColorAnimation { duration: Theme.ms(120) } }

	IconImage {
		id: picture
		anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
		implicitSize: root.row ? 40 : 56
		source: root.modelData.icon ? "file://" + root.modelData.icon : ""
		asynchronous: true
		visible: root.modelData.icon !== ""
	}
	Icon { anchors.centerIn: picture; visible: !picture.visible; name: "download2"; size: 32; opacity: 0.6 }
	Column {
		anchors { left: picture.right; leftMargin: 14; right: mark.visible ? mark.left : parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
		spacing: 2
		Text {
			width: parent.width
			text: root.modelData.name
			textFormat: Text.PlainText
			elide: Text.ElideRight
			color: Theme.text
			font { pixelSize: 15; weight: Font.DemiBold }
		}
		Text {
			width: parent.width
			text: root.modelData.summary
			textFormat: Text.PlainText
			wrapMode: Text.Wrap
			maximumLineCount: root.row ? 1 : 2
			elide: Text.ElideRight
			color: Theme.textDim
			font.pixelSize: 12
		}
	}
	Item { // installed, or an update waiting
		id: mark
		visible: root.modelData.installed
		anchors { right: parent.right; rightMargin: 14; top: root.row ? undefined : parent.top; topMargin: 12; verticalCenter: root.row ? parent.verticalCenter : undefined }
		width: 18
		height: 18
		Icon { anchors.centerIn: parent; name: root.modelData.update ? "restart" : "check"; size: 16; color: root.modelData.update ? Theme.warning : Theme.good }
	}
	Bar {
		anchors { left: picture.right; leftMargin: 14; right: parent.right; rightMargin: 14; bottom: parent.bottom; bottomMargin: 8 }
		height: 4
		visible: root.working
		value: root.job?.part ?? 0
	}
	MouseArea {
		id: press
		anchors.fill: parent
		hoverEnabled: true
		cursorShape: Qt.PointingHandCursor
		onClicked: root.clicked()
	}
}
