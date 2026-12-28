import QtQuick

// What the dock's small pill (under the clock) shows, top to bottom: anything from the System tab
// and the status menu, up to SystemState.most of them. Kept in Settings.pill.
SettingsPage {
	id: page
	readonly property var chosen: Array.from(Settings.pill).filter(id => SystemState.choice(id) !== null)
	readonly property var rest: SystemState.choices.filter(c => !chosen.includes(c.id))
	readonly property bool full: chosen.length >= SystemState.most

	function save(list: var): void { Settings.set("pill", list); }
	function move(id: string, by: int): void {
		const list = chosen.slice(), at = list.indexOf(id), to = at + by;
		if (at < 0 || to < 0 || to >= list.length) return;
		list.splice(at, 1);
		list.splice(to, 0, id);
		save(list);
	}

	// One row: the live icon, the name, what a click on it in the dock does, and buttons
	component Row_: Rectangle {
		id: row
		required property var choice
		property bool inPill: false
		default property alias buttons: right.data
		readonly property var info: SystemState.about(choice.id)
		width: parent.width
		height: 52
		radius: 16
		color: Qt.alpha(Theme.text, inPill ? 0.07 : 0.04)
		Rectangle {
			id: round
			x: 10
			anchors.verticalCenter: parent.verticalCenter
			width: 34; height: 34; radius: 17
			color: Qt.alpha(Theme.text, 0.09)
			PillIcon { anchors.centerIn: parent; what: row.choice.id }
		}
		Column {
			anchors { left: round.right; leftMargin: 12; right: right.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
			spacing: 2
			Text { width: parent.width; elide: Text.ElideRight; text: row.choice.name; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
			Text {
				width: parent.width
				elide: Text.ElideRight
				text: row.info === null ? "Not on this computer" : row.choice.does
				color: Theme.textDim
				font.pixelSize: 11
			}
		}
		Row {
			id: right
			anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
			spacing: 2
		}
	}
	component Small: Rectangle {
		id: small
		property string icon
		property string tip
		signal clicked
		width: 32; height: 32; radius: 16
		opacity: enabled ? 1 : 0.3
		color: Qt.alpha(Theme.text, smallHit.containsMouse ? 0.14 : 0)
		Behavior on color { ColorAnimation { duration: Theme.ms(100) } }
		Icon { anchors.centerIn: parent; name: small.icon; size: 15 }
		MouseArea { id: smallHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: small.clicked() }
		Tip { visible: smallHit.containsMouse && small.tip !== ""; text: small.tip }
	}

	SettingCard {
		title: "In the dock"
		about: page.chosen.length === 0 ? "Nothing: the pill is hidden." : `Top to bottom, under the clock. Up to ${SystemState.most}.`
		help: "Hover one in the dock to see how it is. A click uses it: switches it, or opens it here. Scroll on volume or brightness to change them. A right click on the pill brings you to this page."
		Column {
			width: parent.width
			spacing: 6
			Repeater {
				model: page.chosen
				Row_ {
					required property string modelData
					required property int index
					choice: SystemState.choice(modelData)
					inPill: true
					Small { icon: "up"; tip: "Higher"; enabled: index > 0; onClicked: page.move(modelData, -1) }
					Small { icon: "down"; tip: "Lower"; enabled: index < page.chosen.length - 1; onClicked: page.move(modelData, 1) }
					Small { icon: "close"; tip: "Take out"; onClicked: page.save(page.chosen.filter(id => id !== modelData)) }
				}
			}
		}
	}

	SettingCard {
		title: "More to show"
		about: page.full ? "The pill is full: take one out to swap it for another." : "Add one to the bottom of the pill."
		visible: page.rest.length > 0
		Column {
			width: parent.width
			spacing: 6
			Repeater {
				model: page.rest
				Row_ {
					required property var modelData
					choice: modelData
					Small { icon: "plus"; tip: "Add to the dock"; enabled: !page.full && SystemState.about(modelData.id) !== null; onClicked: page.save(page.chosen.concat([modelData.id])) }
				}
			}
		}
	}

	SettingCard {
		title: "As it was"
		about: "Network, Bluetooth and battery."
		visible: JSON.stringify(page.chosen) !== JSON.stringify(Settings.defaults.pill)
		side: PillButton { height: 32; text: "Reset"; icon: "undo"; onClicked: page.save(Settings.defaults.pill) }
	}
}
