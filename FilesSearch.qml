import QtQuick

// The search box of Files Plus. Tags picked sit in it as pills and narrow the list down; typing
// a tag's name offers it. The words typed find files by name, by words inside them and by words in
// pictures.
Rectangle {
	id: root
	required property var app
	property alias text: input.text
	function focusIt(): void { input.forceActiveFocus(); input.selectAll(); }
	height: 40
	radius: 20
	color: FilesLook.surface
	border { width: 1; color: Qt.alpha(input.activeFocus ? Theme.slider : Theme.text, input.activeFocus ? 0.9 : 0.12) }

	// With commas, each part narrows the list down further; the last one is being typed
	readonly property string lastPart: input.text.slice(input.text.lastIndexOf(",") + 1)
	readonly property var offered: { // tags that fit what is typed
		const want = lastPart.trim().toLowerCase().replace(/^#/, "");
		const taken = app.filters.map(f => f.id);
		const all = app.tagsInOrder.filter(t => !taken.includes(t.id));
		if (picking.visible && !want) return all.slice(0, 40);
		if (!want) return [];
		return all.filter(t => t.name.toLowerCase().includes(want)).slice(0, 8);
	}
	function take(tag: var): void {
		app.filters = app.filters.concat([{ id: tag.id, name: tag.name, color: tag.color }]);
		input.text = input.text.slice(0, input.text.length - lastPart.length).replace(/[,\s]+$/, "");
		picking.hide();
	}

	Icon { id: glass; x: 14; anchors.verticalCenter: parent.verticalCenter; name: "search"; size: 17; color: Theme.textDim }
	Row {
		id: chips
		anchors { left: glass.right; leftMargin: 8; verticalCenter: parent.verticalCenter }
		spacing: 5
		Repeater {
			model: root.app.filters
			TagChip {
				required property var modelData
				name: modelData.name
				tone: modelData.color
				size: 26
				removable: true
				anchors.verticalCenter: parent.verticalCenter
				onRemoved: root.app.filters = root.app.filters.filter(f => f.id !== modelData.id)
			}
		}
	}
	TextInput {
		id: input
		anchors { left: chips.right; leftMargin: root.app.filters.length ? 8 : 2; right: tagButton.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
		color: Theme.text
		font.pixelSize: 14
		clip: true
		selectByMouse: true
		selectionColor: Qt.alpha(Theme.slider, 0.6)
		Text {
			visible: !input.text
			text: root.app.filters.length ? "Search inside these tags" : "Search names and words, or: images, png, today. cats -i finds only pictures"
			color: Theme.textDim
			font: input.font
			elide: Text.ElideRight
			width: parent.width
		}
		Keys.onPressed: event => {
			if (event.key === Qt.Key_Backspace && !input.text && root.app.filters.length) {
				root.app.filters = root.app.filters.slice(0, -1);
				event.accepted = true;
			} else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && (event.modifiers & Qt.ShiftModifier)) {
				root.app.binToo = !root.app.binToo; // Shift+Enter: the recycle bin too
				event.accepted = true;
			} else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && root.lastPart.trim().startsWith("#") && root.offered.length) {
				root.take(root.offered[0]);
				event.accepted = true;
			} else if (event.key === Qt.Key_Down && root.offered.length && !picking.visible) {
				picking.show(root);
				event.accepted = true;
			} else if (event.key === Qt.Key_Escape) {
				input.text ? input.text = "" : root.app.forceActiveFocus();
				event.accepted = true;
			}
		}
		onTextChanged: if (root.offered.length && activeFocus && root.lastPart.trim()) offerTimer.restart()
	}
	Timer { id: offerTimer; interval: 120; onTriggered: if (root.offered.length) { picking.show(root); input.forceActiveFocus(); } }
	Rectangle {
		id: tagButton
		anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
		width: tagRow.width + 22
		height: 28
		radius: 14
		color: Qt.alpha(Theme.text, tagHit.containsMouse ? 0.16 : 0.09)
		Row {
			id: tagRow
			anchors.centerIn: parent
			spacing: 6
			Icon { name: "filter"; size: 13; anchors.verticalCenter: parent.verticalCenter }
			Text { text: "Filter by tag"; color: Theme.text; font.pixelSize: 12; anchors.verticalCenter: parent.verticalCenter }
		}
		MouseArea { id: tagHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: picking.visible ? picking.hide() : picking.show(tagButton) }
	}

	// Tags to pick
	FilesPopup {
		id: picking
		parent: root.app.popupLayer
		boxWidth: 300
		Flickable {
			x: 6
			y: 6
			width: 288
			height: Math.min(list.height, 340)
			contentHeight: list.height
			clip: true
			Column {
				id: list
				width: parent.width
				Text {
					visible: root.offered.length === 0
					width: parent.width
					padding: 12
					text: "No tag by that name"
					color: Theme.textDim
					font.pixelSize: 13
				}
				Repeater {
					model: root.offered
					Rectangle {
						required property var modelData
						width: list.width
						height: 34
						radius: 9
						color: Qt.alpha(Theme.text, pick.containsMouse ? 0.1 : 0)
						Rectangle { x: modelData.parent ? 26 : 12; anchors.verticalCenter: parent.verticalCenter; width: 10; height: 10; radius: 5; color: modelData.color }
						Text {
							x: modelData.parent ? 46 : 32
							anchors.verticalCenter: parent.verticalCenter
							text: modelData.name
							color: Theme.text
							font.pixelSize: 13
						}
						Text {
							anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
							text: modelData.count
							color: Theme.textDim
							font.pixelSize: 12
						}
						MouseArea { id: pick; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.take(modelData) }
					}
				}
			}
		}
	}
}
