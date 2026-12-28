import QtQuick

// Something the smart engine noticed, with a yes and a no: "41 pictures look alike. Make a tag?"
Rectangle {
	id: root
	required property var app
	required property var item // { id, title, body, examples: [{ name, folder }] }
	property string yes: "Yes"
	signal answered
	width: parent.width
	height: words.height + (shown.visible ? shown.height + 10 : 0) + buttons.height + 40
	radius: 14
	color: Qt.alpha(FilesLook.smart, 0.07)
	border { width: 1; color: Qt.alpha(FilesLook.smart, 0.7) }
	function answer(yes: bool): void {
		app.backend.ask("suggestion", { suggestion: item.id, yes: yes }, () => { root.app.reload(); root.answered(); });
	}
	Row {
		id: words
		x: 14; y: 14
		width: parent.width - 28
		spacing: 10
		Icon { name: "spark"; size: 18; color: FilesLook.smart }
		Text {
			width: parent.width - 28
			wrapMode: Text.Wrap
			textFormat: Text.StyledText
			text: "<b>" + root.item.title + "</b> " + root.item.body
			color: Theme.text
			font.pixelSize: 13
		}
	}
	// A few of the files it's about, so it can be judged by what it would cover
	Column {
		id: shown
		readonly property var list: root.item.examples ?? []
		visible: list.length > 0
		x: 42
		anchors { top: words.bottom; topMargin: 10 }
		width: parent.width - 56
		spacing: 3
		Text { text: "For example:"; color: Theme.textDim; font.pixelSize: 11 }
		Repeater {
			model: shown.list
			Row {
				required property var modelData
				width: shown.width
				spacing: 8
				Text {
					id: exName
					width: Math.min(implicitWidth, parent.width * 0.55)
					elide: Text.ElideMiddle
					text: modelData.name
					color: Theme.text
					font.pixelSize: 12
				}
				Text {
					width: parent.width - exName.width - 8
					elide: Text.ElideLeft
					text: (modelData.tag ? modelData.tag + " · " : "") + modelData.folder // a tag group's examples say which of its tags
					color: Theme.textDim
					font.pixelSize: 11
					anchors.baseline: exName.baseline
				}
			}
		}
	}
	Row {
		id: buttons
		x: 14
		anchors { top: shown.visible ? shown.bottom : words.bottom; topMargin: 12 }
		spacing: 8
		Rectangle {
			width: yesText.width + 26; height: 32; radius: 16
			color: FilesLook.smart
			Text { id: yesText; anchors.centerIn: parent; text: root.yes; color: "#1c1a28"; font { pixelSize: 12; weight: Font.DemiBold } }
			MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.answer(true) }
		}
		Rectangle {
			width: noText.width + 26; height: 32; radius: 16
			color: Qt.alpha(Theme.text, noHit.containsMouse ? 0.1 : 0)
			Text { id: noText; anchors.centerIn: parent; text: "Not now"; color: Theme.textDim; font.pixelSize: 12 }
			MouseArea { id: noHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.answer(false) }
		}
	}
}
