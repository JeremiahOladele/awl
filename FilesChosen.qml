import QtQuick

// The right side of Files Plus when several files are chosen: how many, how big, and what can be
// done to all of them at once.
Item {
	id: root
	required property var app
	signal tagging
	signal linking(from: Item)

	readonly property var picked: {
		const out = [], c = app.chosenIds;
		for (let i = 0; i < app.rows.count; i++) { const r = app.rows.get(i); if (c.includes(r.fid)) out.push(r); }
		return out;
	}
	readonly property real bytes: picked.reduce((a, r) => a + r.size, 0)
	readonly property bool binned: picked.length > 0 && picked.every(r => r.binned > 0)

	Rectangle { width: 1; height: parent.height; color: FilesLook.line }

	Column {
		x: 20
		y: 20
		width: parent.width - 40
		spacing: 16

		// A small stack of the first few
		Item {
			width: parent.width
			height: 150
			Repeater {
				model: root.picked.slice(0, 4).reverse()
				Rectangle {
					required property var modelData
					required property int index
					readonly property int depth: Math.min(4, root.picked.length) - 1 - index
					width: 130; height: 130
					x: (parent.width - width) / 2 + (depth - 1.5) * 16
					y: 8 + depth * 4
					rotation: (depth - 1.5) * 5
					radius: 14
					color: FilesLook.surface
					border { width: 1; color: FilesLook.raised }
					FileThumb { anchors { fill: parent; margins: 8 } thumb: modelData.thumb; kind: modelData.kind; ext: modelData.ext }
				}
			}
		}
		Text {
			width: parent.width
			horizontalAlignment: Text.AlignHCenter
			text: `${root.app.chosenIds.length} files chosen`
			color: Theme.text
			font { pixelSize: 17; weight: Font.DemiBold }
		}
		Text {
			width: parent.width
			horizontalAlignment: Text.AlignHCenter
			text: FilesLook.size(root.bytes) + " in all"
			color: Theme.textDim
			font.pixelSize: 12
		}
		Column {
			width: parent.width
			spacing: 8
			component Act: PillButton { width: parent.width; height: 36 }
			Act { visible: !root.binned; text: "Tag them"; icon: "tag"; strong: true; onClicked: root.tagging() }
			Act { id: linkAct; visible: !root.binned; text: "Link them together"; icon: "link"; onClicked: root.linking(linkAct) }
			Act { visible: !root.binned; text: "Copy them"; icon: "copy"; onClicked: root.app.copyFiles(root.app.pathsOf(root.app.chosenIds)) }
			Act { visible: !root.binned; text: "Move them to the recycle bin"; icon: "trash"; onClicked: root.app.binMany(root.app.chosenIds) }
			Act { visible: root.binned; text: "Recover them"; icon: "undo"; strong: true; onClicked: root.app.recover(root.app.chosenIds) }
			Act { visible: root.binned; text: "Delete them forever"; icon: "trash"; onClicked: root.app.forgetForGood(root.app.chosenIds) }
			Act { text: "Choose just one"; icon: "close"; onClicked: root.app.chooseNone() }
		}
		Text {
			width: parent.width
			wrapMode: Text.Wrap
			text: "Ctrl+click adds or takes away a file, Shift+click takes a whole run, and dragging a box over the list takes every file it touches. Ctrl+A takes them all. Drag the chosen files into another app to give it them."
			color: Theme.textDim
			font.pixelSize: 11
			lineHeight: 1.25
		}
	}
}
