import QtQuick

// Picks what the border and panels are made of, each shown as a small sample.
SettingCard {
	id: root
	title: "Border"
	about: "What the border and every panel are made of."
	readonly property var choices: [
		{ id: "flat", name: "Flat color" },
		{ id: "frosted", name: "Frosted glass" },
		{ id: "liquid", name: "Liquid glass" }
	]
	Row {
		width: parent.width
		spacing: 12
		Repeater {
			model: root.choices
			Item {
				id: choice
				required property var modelData
				required property int index
				readonly property bool current: Settings.style === modelData.id
				width: (parent.width - 24) / 3
				height: 122

				RoundedImage {
					id: scene
					width: parent.width
					height: 94
					radius: 16
					source: Wallpapers.current?.thumb ? "file://" + Wallpapers.current.thumb : ""
					Glass {
						anchors.fill: parent
						style: choice.index
						sample: true
						rounding: 14
						tint: choice.index === 2 ? Qt.rgba(0.06, 0.06, 0.07, 0.1) : Qt.alpha(Theme.chosen, choice.index === 0 ? 1 : 0.5)
						boxes: [Qt.rect(width * 0.16, 18, width * 0.68, height - 36)]
					}
				}
				Rectangle {
					anchors.fill: scene
					radius: 16
					color: "transparent"
					border { width: choice.current ? 3 : 1; color: choice.current ? Theme.text : Qt.alpha(Theme.text, press.containsMouse ? 0.5 : 0.18) }
				}
				Text {
					anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom }
					text: choice.modelData.name
					color: choice.current ? Theme.text : Theme.textDim
					font { pixelSize: 13; weight: choice.current ? Font.DemiBold : Font.Normal }
				}
				MouseArea {
					id: press
					anchors.fill: parent
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onClicked: Settings.set("style", choice.modelData.id)
				}
			}
		}
	}
}
