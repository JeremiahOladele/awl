import QtQuick

// The box one option sits in: name and explanation, then whatever is placed inside.
Rectangle {
	id: root
	property string title
	property string about
	property string help // behind a "?" beside the title
	default property alias content: inner.data
	property bool lit: false // pointed out, as search found it
	property alias side: corner.data // something at the top right, beside the title
	width: parent.width
	height: words.height + inner.height + 14 + 36
	radius: 20
	color: Qt.alpha(Theme.text, lit ? 0.13 : 0.065)
	border { width: lit ? 2 : 0; color: Qt.alpha(Theme.slider, 0.9) }
	Behavior on color { ColorAnimation { duration: Theme.ms(300) } }
	Column {
		id: words
		x: 22
		y: 18
		width: parent.width - 44 - corner.width
		spacing: 2
		Row {
			spacing: 8
			Text { text: root.title; color: Theme.text; font { pixelSize: 16; weight: Font.DemiBold } }
			HelpDot { visible: root.help !== ""; anchors.verticalCenter: parent.verticalCenter; text: root.help }
		}
		Text { visible: text !== ""; width: parent.width; wrapMode: Text.Wrap; text: root.about; color: Theme.textDim; font.pixelSize: 13 }
	}
	Row {
		id: corner
		anchors { right: parent.right; rightMargin: 18; top: parent.top; topMargin: 16 }
		spacing: 8
	}
	Item {
		id: inner
		anchors { left: words.left; right: parent.right; rightMargin: 22; top: words.bottom; topMargin: 14 }
		height: childrenRect.height
	}
}
