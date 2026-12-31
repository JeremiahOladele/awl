import QtQuick

// The right side of Files Plus: all about the file picked. Its picture, tags, prominence, what
// the smart engine read in it, what it is linked to, and where it is kept, with a copy button.
Item {
	id: root
	required property var app
	readonly property var file: app.file
	readonly property bool binned: (file?.binned ?? 0) > 0
	function addTag(): void { if (file) tagMenu.show(addButton); }
	function rename(): void { if (file) { renamer.show(nameText); newName.text = file.name; newName.take(); } }

	Rectangle { width: 1; height: parent.height; color: FilesLook.line }

	Text {
		visible: !root.file
		anchors.centerIn: parent
		text: "Pick a file to see more about it"
		color: Theme.textDim
		font.pixelSize: 13
	}

	Flickable {
		visible: root.file !== null
		anchors { fill: parent; leftMargin: 1 }
		contentHeight: column.height + 40
		clip: true
		boundsBehavior: Flickable.StopAtBounds
		Column {
			id: column
			x: 20
			y: 18
			width: root.width - 40
			spacing: 18

			// In the recycle bin: no preview, just what can be done with it
			Rectangle {
				visible: root.binned
				width: parent.width
				height: binColumn.height + 28
				radius: 14
				color: Qt.alpha(FilesLook.bin, 0.12)
				border { width: 1; color: Qt.alpha(FilesLook.bin, 0.3) }
				Column {
					id: binColumn
					x: 16; y: 14
					width: parent.width - 32
					spacing: 10
					Row {
						spacing: 8
						Icon { name: "trash"; size: 18; color: FilesLook.bin; anchors.verticalCenter: parent.verticalCenter }
						Text { text: "In the recycle bin"; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } anchors.verticalCenter: parent.verticalCenter }
					}
					Text {
						width: parent.width
						wrapMode: Text.Wrap
						text: "Deleted " + FilesLook.when(root.file?.binned ?? 0) + ". It can't be opened or changed until you recover it."
						color: Theme.textDim
						font.pixelSize: 12
					}
					Row {
						spacing: 8
						PillButton { height: 32; text: "Recover"; icon: "undo"; strong: true; onClicked: root.app.recover([root.file.id]) }
						PillButton { height: 32; text: "Delete forever"; onClicked: root.app.forgetForGood([root.file.id]) }
					}
				}
			}
			FileThumb {
				visible: root.app.page !== "viewer" && !root.binned
				width: parent.width
				height: thumb ? 170 : 110
				thumb: root.file?.thumb ?? ""
				kind: root.file?.kind ?? "other"
				ext: root.file?.ext ?? ""
				runs: root.file?.runs ?? false
				fit: true
				MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.app.open(root.file.id) }
			}
			Column {
				width: parent.width
				spacing: 3
				Text { id: nameText; width: parent.width; wrapMode: Text.WrapAnywhere; maximumLineCount: 3; text: root.file?.name ?? ""; color: Theme.text; font { pixelSize: 16; weight: Font.DemiBold } }
				Text {
					width: parent.width
					wrapMode: Text.Wrap
					color: Theme.textDim
					font.pixelSize: 12
					text: {
						const f = root.file;
						if (!f) return "";
						const m = f.meta ?? {};
						const parts = [(f.ext ? f.ext.toUpperCase() + " " : "") + FilesLook.kind(f.kind).name.toLowerCase(), FilesLook.size(f.size)];
						if (f.runs) parts.push("a script you can run");
						else if (f.sets) parts.push("only sets variables, nothing to run");
						if (m.w) parts.push(m.w + " × " + m.h);
						if (m.duration) parts.push(FilesLook.time(m.duration));
						if (m.pages) parts.push(m.pages + (m.pages === 1 ? " page" : " pages"));
						if (m.lines) parts.push(m.lines + " lines");
						return parts.join(" · ");
					}
				}
			}

			component Label: Text { color: Theme.textDim; font { pixelSize: 11; weight: Font.DemiBold; letterSpacing: 0.8 } }

			Column {
				width: parent.width
				spacing: 8
				Label { text: "TAGS" }
				Flow {
					width: parent.width
					spacing: 6
					Repeater {
						model: FilesLook.withBin(root.file?.tags ?? [], root.binned)
						TagChip {
							required property var modelData
							name: modelData.name
							tone: modelData.color
							smart: modelData.source === "smart"
							removable: !root.binned
							size: 26
							onClicked: { root.app.filters = [{ id: modelData.id, name: modelData.name, color: modelData.color }]; root.app.page = "files"; }
							onRemoved: root.app.tagFile(root.file.id, modelData.id, false)
						}
					}
					Rectangle {
						id: addButton
						visible: !root.binned
						width: addText.width + 22
						height: 26
						radius: 13
						color: "transparent"
						border { width: 1; color: Qt.alpha(Theme.text, addHit.containsMouse ? 0.4 : 0.2) }
						Text { id: addText; anchors.centerIn: parent; text: "+ Add tag"; color: Theme.textDim; font.pixelSize: 12 }
						MouseArea { id: addHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.addTag() }
					}
				}
			}

			Column {
				width: parent.width
				spacing: 8
				Label { text: "PROMINENCE · " + (root.file?.score ?? 0) }
				Rectangle {
					width: parent.width; height: 6; radius: 3
					color: FilesLook.raised
					Rectangle { width: parent.width * Math.min(1, (root.file?.score ?? 0) / Math.max(1, root.file?.most ?? 1)); height: 6; radius: 3; color: Theme.slider }
				}
				Grid {
					columns: 2
					columnSpacing: 12
					rowSpacing: 5
					component Cell: Text { color: Theme.text; font.pixelSize: 12 }
					Cell { text: "Opened in Files Plus"; color: Theme.textDim; width: column.width - 90 }
					Cell { text: times(root.file?.uses?.here ?? 0) }
					Cell { text: "Opened or asked for by apps"; color: Theme.textDim; width: column.width - 90 }
					Cell { text: times(root.file?.uses?.app ?? 0) }
					Cell { text: "Last opened"; color: Theme.textDim; width: column.width - 90 }
					Cell { text: root.file?.last ? FilesLook.when(root.file.last) : "Never" }
				}
			}

			Column {
				visible: (root.file?.seen ?? "") !== ""
				width: parent.width
				spacing: 8
				Label { text: "SEEN IN IT" }
				Text { width: parent.width; wrapMode: Text.Wrap; text: root.file?.seen ?? ""; color: Theme.text; font.pixelSize: 12; lineHeight: 1.2 }
			}
			// Other pictures that look like this one (the picture model has looked at it)
			PillButton {
				visible: (root.file?.looked ?? false) && !root.binned
				height: 32
				text: "More like this"
				icon: "grid"
				onClicked: root.app.likeThis(root.file.id, root.file.name)
			}

			Column {
				width: parent.width
				spacing: 8
				Item {
					width: parent.width
					height: 16
					Label { text: "LINKED TO · " + (root.file?.links?.filter(l => l.state !== "removed").length ?? 0) }
					Text {
						anchors.right: parent.right
						text: "See links"
						color: Theme.slider
						font.pixelSize: 12
						MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.app.page = "links" }
					}
				}
				Repeater {
					model: (root.file?.links ?? []).slice(0, 6)
					Rectangle {
						required property var modelData
						width: column.width
						height: 38
						radius: 9
						color: Qt.alpha(Theme.text, linkHit.containsMouse ? 0.1 : 0.055)
						FileThumb { id: lt; x: 7; anchors.verticalCenter: parent.verticalCenter; width: 24; height: 24; thumb: modelData.thumb; kind: modelData.kind; ext: modelData.ext }
						Text { anchors { left: lt.right; leftMargin: 9; right: who.left; rightMargin: 6; verticalCenter: parent.verticalCenter } elide: Text.ElideMiddle; text: modelData.name; color: Theme.text; font.pixelSize: 12 }
						Text {
							id: who
							anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
							text: modelData.source === "smart" ? (modelData.state === "pending" ? "found?" : "found") : "you"
							color: modelData.source === "smart" ? FilesLook.smart : Theme.textDim
							font.pixelSize: 11
						}
						MouseArea { id: linkHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.app.select(modelData.id) }
					}
				}
				Repeater {
					model: root.file?.groups ?? []
					Text {
						required property var modelData
						text: "In the group " + modelData.name + " · " + modelData.count + " files"
						color: Theme.textDim
						font.pixelSize: 12
						MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.app.show("group:" + modelData.id) }
					}
				}
			}

			Column {
				width: parent.width
				spacing: 8
				Label { text: root.binned ? "WAS AT" : "PATH" }
				Rectangle {
					width: parent.width
					height: pathText.height + 18
					radius: 9
					color: FilesLook.surface
					Text {
						id: pathText
						anchors { left: parent.left; leftMargin: 11; right: copyButton.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
						wrapMode: Text.WrapAnywhere
						text: FilesLook.tilde((root.binned ? root.file?.origin : root.file?.path) ?? "")
						color: Theme.text
						font { pixelSize: 11; family: "monospace" }
					}
					Rectangle {
						id: copyButton
						anchors { right: parent.right; rightMargin: 7; verticalCenter: parent.verticalCenter }
						width: 56; height: 28; radius: 7
						color: Qt.alpha(Theme.text, copyHit.containsMouse ? 0.18 : 0.1)
						Text { anchors.centerIn: parent; text: "Copy"; color: Theme.text; font.pixelSize: 12 }
						MouseArea { id: copyHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.app.copyPath(root.binned ? root.file.origin : root.file.path) }
					}
				}
			}
		}
	}
	function times(n: int): string { return n === 1 ? "1 time" : n + " times"; }

	// Tags to put on the file, or take off
	FilesPopup {
		id: tagMenu
		parent: root.app.popupLayer
		boxWidth: 280
		property string want: ""
		onClosed: tagFind.text = ""
		Column {
			x: 6
			y: 6
			width: 268
			spacing: 4
			Field { id: tagFind; width: parent.width; height: 36; hint: "Find a tag"; icon: "search" }
			Flickable {
				width: parent.width
				height: Math.min(tagList.height, 300)
				contentHeight: tagList.height
				clip: true
				Column {
					id: tagList
					width: parent.width
					Repeater {
						model: root.app.tagsInOrder.filter(t => t.name.toLowerCase().includes(tagFind.text.trim().toLowerCase()))
						Rectangle {
							id: tagRow
							required property var modelData
							readonly property bool has: (root.file?.tags ?? []).some(t => t.id === modelData.id)
							width: tagList.width
							height: 34
							radius: 9
							color: Qt.alpha(Theme.text, tagPick.containsMouse ? 0.1 : 0)
							Rectangle { x: modelData.parent ? 26 : 12; anchors.verticalCenter: parent.verticalCenter; width: 10; height: 10; radius: 5; color: modelData.color }
							Text { x: modelData.parent ? 46 : 32; anchors.verticalCenter: parent.verticalCenter; text: modelData.name; color: Theme.text; font.pixelSize: 13 }
							Icon { visible: tagRow.has; anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter } name: "check"; size: 15; color: Theme.slider }
							MouseArea { id: tagPick; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.app.tagFile(root.file.id, modelData.id, !tagRow.has) }
						}
					}
				}
			}
			Rectangle {
				visible: tagFind.text.trim() !== "" && !root.app.tagData.tags.some(t => t.name.toLowerCase() === tagFind.text.trim().toLowerCase())
				width: parent.width
				height: 36
				radius: 9
				color: Qt.alpha(Theme.slider, makeHit.containsMouse ? 0.3 : 0.18)
				Text { anchors.centerIn: parent; text: "Make the tag “" + tagFind.text.trim() + "”"; color: Theme.text; font.pixelSize: 13 }
				MouseArea {
					id: makeHit
					anchors.fill: parent
					cursorShape: Qt.PointingHandCursor
					onClicked: root.app.backend.ask("tag-save", { name: tagFind.text.trim() }, m => { if (m.tag) root.app.tagFile(root.file.id, m.tag, true); tagFind.text = ""; })
				}
			}
		}
	}

	// A new name
	FilesPopup {
		id: renamer
		parent: root.app.popupLayer
		boxWidth: 300
		Column {
			x: 8
			y: 8
			width: 284
			spacing: 8
			Field {
				id: newName
				width: parent.width
				height: 38
				onAccepted: done()
				function done(): void {
					root.app.backend.ask("rename", { file: root.file.id, name: newName.text }, m => {
						if (m.error) root.app.say(m.error); else { root.app.say("Renamed"); root.app.reload(); }
					});
					renamer.hide();
				}
			}
			Row {
				anchors.right: parent.right
				spacing: 6
				PillButton { height: 32; text: "Cancel"; onClicked: renamer.hide() }
				PillButton { height: 32; text: "Rename"; strong: true; onClicked: newName.done() }
			}
		}
	}
}
