import QtQuick

// The tags page of Files Plus: every top tag as a card with the tags inside it, and a panel to make
// or change one: its name, color, the tag it sits in, and the file endings that belong to it.
Item {
	id: root
	required property var app
	property var editing: null // the tag being changed; { id: 0 } is a new one
	readonly property var tops: app.tagData.tags.filter(t => !t.parent)
	function kidsOf(id: int): var { return app.tagData.tags.filter(t => t.parent === id); }
	function edit(tag: var): void {
		editing = tag;
		nameField.text = tag.name ?? "";
		exts.text = (tag.exts ?? "").split(" ").filter(e => e).map(e => "." + e).join(" ");
		color = tag.color ?? FilesLook.colors[(tops.length + 6) % FilesLook.colors.length];
		parentId = tag.parent ?? 0;
		problem = "";
		nameField.take();
	}
	property color color: FilesLook.colors[0]
	property int parentId: 0
	property string problem: ""
	Component.onCompleted: if (app.newTag) { app.newTag = false; edit({ id: 0 }); } else if (tops.length) edit(tops[0])

	Item {
		id: head
		width: cards.width
		height: 62
		Text { x: 24; anchors.verticalCenter: parent.verticalCenter; text: "Tags"; color: Theme.text; font { pixelSize: 20; weight: Font.Bold } }
		Text { x: 92; anchors.verticalCenter: parent.verticalCenter; text: "A file can have any number of tags. Tags can sit inside other tags."; color: Theme.textDim; font.pixelSize: 13 }
		PillButton { anchors { right: parent.right; rightMargin: 18; verticalCenter: parent.verticalCenter } height: 36; text: "New tag"; icon: "plus"; strong: true; onClicked: root.edit({ id: 0 }) }
	}

	Flickable {
		id: cards
		anchors { top: head.bottom; left: parent.left; right: panel.left; bottom: parent.bottom }
		contentHeight: grid.height + 30
		clip: true
		boundsBehavior: Flickable.StopAtBounds
		Flow {
			id: grid
			x: 20
			width: parent.width - 40
			spacing: 14
			Repeater {
				model: root.tops
				Rectangle {
					id: card
					required property var modelData
					readonly property var kids: root.kidsOf(modelData.id)
					width: (grid.width - 14 * 2) / 3
					height: inner.height + 30
					radius: 16
					color: FilesLook.surface
					border { width: root.editing?.id === modelData.id ? 2 : 0; color: modelData.color }
					MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.edit(card.modelData) }
					Column {
						id: inner
						x: 16; y: 15
						width: parent.width - 32
						spacing: 11
						Row {
							spacing: 10
							Rectangle { width: 14; height: 14; radius: 7; color: card.modelData.smart ? "transparent" : card.modelData.color; border { width: card.modelData.smart ? 2 : 0; color: card.modelData.color } anchors.verticalCenter: parent.verticalCenter }
							Text { text: card.modelData.name; color: Theme.text; font { pixelSize: 15; weight: Font.Bold } anchors.verticalCenter: parent.verticalCenter }
						}
						Text { text: card.modelData.count + (card.modelData.count === 1 ? " file" : " files")
							+ (card.modelData.away ? " · " + card.modelData.away + " more on " + (card.modelData.awayOn?.length ? card.modelData.awayOn.join(" and ") : "a drive") + ", not plugged in" : "")
							+ (card.modelData.smart ? " · made by the smart engine" : ""); color: Theme.textDim; font.pixelSize: 12 }
						Flow {
							visible: card.kids.length > 0
							width: parent.width
							spacing: 6
							Repeater {
								model: card.kids
								TagChip { required property var modelData; name: modelData.name; tone: modelData.color; size: 22; onClicked: root.edit(modelData) }
							}
						}
					}
				}
			}
		}
	}

	// Making or changing one
	Rectangle {
		id: panel
		anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
		width: 340
		color: "transparent"
		Rectangle { width: 1; height: parent.height; color: FilesLook.line }
		Column {
			visible: root.editing !== null
			x: 22; y: 22
			width: parent.width - 44
			spacing: 16
			Text { text: root.editing?.id ? "Change “" + root.editing.name + "”" : "New tag"; color: Theme.text; font { pixelSize: 17; weight: Font.Bold } }
			Text {
				readonly property string by: root.editing?.source ?? ""
				visible: by !== ""
				text: by === "folder" ? "Made when its folder appeared" : by === "smart" ? "Suggested by the smart engine" : by.startsWith("app:") ? "Made by " + by.slice(4) : "Made by an app"
				color: Theme.textDim
				font.pixelSize: 12
			}
			component Label: Text { color: Theme.textDim; font.pixelSize: 12 }
			Column {
				width: parent.width; spacing: 7
				Label { text: "Name" }
				Field { id: nameField; width: parent.width; height: 40; hint: "Holidays, Receipts, Uni…" }
			}
			Column {
				width: parent.width; spacing: 8
				Label { text: "Color" }
				Flow {
					width: parent.width
					spacing: 8
					Repeater {
						model: FilesLook.colors
						Rectangle {
							required property var modelData
							width: 28; height: 28; radius: 14
							color: modelData
							border { width: Qt.colorEqual(root.color, modelData) ? 3 : 0; color: Theme.text }
							MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.color = parent.modelData }
						}
					}
				}
			}
			Column {
				width: parent.width; spacing: 7
				Label { text: "Sits inside" }
				Flow {
					width: parent.width
					spacing: 6
					TagChip { name: "Nothing: a top tag"; tone: Theme.textDim; size: 26; border.width: root.parentId === 0 ? 2 : 0; border.color: Theme.text; onClicked: root.parentId = 0 }
					Repeater {
						model: root.tops.filter(t => t.id !== root.editing?.id)
						TagChip { required property var modelData; name: modelData.name; tone: modelData.color; size: 26; border.width: root.parentId === modelData.id ? 2 : 0; border.color: Theme.text; onClicked: root.parentId = modelData.id }
					}
				}
			}
			Column {
				width: parent.width; spacing: 7
				Label { text: "File endings that belong to it (used by the rule of the tag it sits in)" ; width: parent.width; wrapMode: Text.Wrap }
				Field { id: exts; width: parent.width; height: 40; hint: ".png .jpg" }
			}
			Column {
				visible: (root.editing?.rules ?? []).length > 0
				width: parent.width; spacing: 6
				Label { text: "Added by" }
				Repeater {
					model: root.editing?.rules ?? []
					Text {
						required property var modelData
						width: parent.width
						wrapMode: Text.Wrap
						text: "<b>" + modelData.name + "</b><br>" + modelData.when
						textFormat: Text.StyledText
						color: Theme.text
						font.pixelSize: 12
					}
				}
				Text { text: "See tagging rules"; color: Theme.slider; font.pixelSize: 12; MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.app.page = "rules" } }
			}
			Text { visible: root.problem !== ""; text: root.problem; color: Theme.danger; font.pixelSize: 12; width: parent.width; wrapMode: Text.Wrap }
			Row {
				spacing: 8
				PillButton {
					text: "Save"
					strong: true
					enabled: nameField.text.trim() !== ""
					onClicked: root.app.backend.ask("tag-save", {
						tag: root.editing.id || null, name: nameField.text, color: root.color.toString(), parent: root.parentId || null,
						exts: exts.text.split(/[\s,]+/).map(e => e.replace(/^\./, "").toLowerCase()).filter(e => e).join(" ")
					}, m => {
						if (m.error) { root.problem = m.error; return; }
						root.app.reload();
						root.editing = Object.assign({}, root.editing, { id: m.tag, name: nameField.text });
						root.app.say("Tag saved");
					})
				}
				PillButton {
					visible: (root.editing?.id ?? 0) > 0
					text: "Delete tag"
					tone: Theme.danger
					onClicked: root.app.backend.ask("tag-delete", { tag: root.editing.id }, () => { root.editing = null; root.app.reload(); root.app.say("Tag deleted. The files are still there."); })
				}
			}
			Text { text: "Deleting a tag never deletes files."; color: Theme.textDim; font.pixelSize: 11 }
		}
	}
}
