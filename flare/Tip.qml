import QtQuick
import QtQuick.Controls.Basic

// A small dark label that shows over whatever is hovered.
ToolTip {
	id: root
	delay: 450
	padding: 0
	contentItem: Text {
		text: root.text
		color: Fl.text
		font.pixelSize: 12
		font.weight: Font.DemiBold
		leftPadding: 8; rightPadding: 8; topPadding: 4; bottomPadding: 4
	}
	background: Rectangle { color: Fl.raised; radius: 7; border.width: 1; border.color: Fl.line }
}
