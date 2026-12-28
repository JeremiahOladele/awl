import QtQuick
import QtQuick.Controls.Basic

// A tooltip in awl's look. It is drawn above everything in its window, so the edge of a panel
// never cuts it off. Show it with `visible: someMouseArea.containsMouse`.
ToolTip {
	id: tip
	delay: 300
	padding: 9
	leftPadding: 12
	rightPadding: 12
	margins: 8
	TextMetrics { id: wide; text: tip.text; font.pixelSize: 12 }
	contentWidth: Math.min(Math.ceil(wide.width) + 2, 290)
	contentItem: Text {
		text: tip.text
		width: tip.availableWidth
		wrapMode: Text.Wrap
		color: Theme.text
		font.pixelSize: 12
		lineHeight: 1.15
	}
	// Dark glass in awl's tint, like the panels (a tooltip is too small for real glass)
	background: Rectangle {
		radius: 10
		color: Qt.alpha(Theme.deep, 0.95)
		border { width: 1; color: Qt.alpha(Theme.text, 0.14) }
	}
	enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.ms(120) } }
	exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: Theme.ms(100) } }
}
