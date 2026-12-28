import QtQuick

// One line of information: what it is, and what it says.
Item {
	id: root
	property string label
	property string value
	width: parent.width
	height: Math.max(name.height, said.height) + 10
	visible: value !== ""
	Text { id: name; y: 5; width: 150; text: root.label; color: Theme.textDim; font.pixelSize: 13 }
	Text {
		id: said
		y: 5
		anchors { left: name.right; right: parent.right }
		text: root.value
		wrapMode: Text.Wrap
		color: Theme.text
		font.pixelSize: 13
		textFormat: Text.PlainText
	}
}
