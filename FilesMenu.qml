import QtQuick

// The right-click menu. open([{ text, icon, keys, danger, off, act }, …], x, y): an empty entry (null or
// false) is left out, "-" is a line between groups. ↑ ↓ and Enter work in it too.
FilesPopup {
	id: root
	boxWidth: 252
	property var items: []
	property int at: -1
	function open(list: var, x: real, y: real): void {
		const out = [];
		for (const i of list) if (i && (i !== "-" || out.length && out[out.length - 1] !== "-")) out.push(i);
		if (out[out.length - 1] === "-") out.pop();
		if (!out.length) return;
		items = out;
		at = -1;
		const tall = out.reduce((n, i) => n + (i === "-" ? 9 : 34), 12);
		box.x = Math.max(8, Math.min(root.width - boxWidth - 8, x));
		box.y = Math.max(8, Math.min(root.height - tall - 8, y));
		visible = true;
		keys.forceActiveFocus();
	}
	function run(i: int): void {
		const item = items[i];
		if (!item || item === "-" || item.off) return;
		hide();
		item.act();
	}
	function step(by: int): void {
		for (let i = 1; i <= items.length; i++) {
			const j = (at + by * i + items.length * 2 + (at < 0 && by < 0 ? 1 : 0)) % items.length;
			if (items[j] !== "-" && !items[j].off) { at = j; return; }
		}
	}
	Item {
		id: keys
		Keys.onUpPressed: root.step(-1)
		Keys.onDownPressed: root.step(1)
		Keys.onReturnPressed: root.run(root.at)
		Keys.onEnterPressed: root.run(root.at)
	}
	Column {
		x: 6
		y: 6
		width: root.boxWidth - 12
		Repeater {
			model: root.items
			Item {
				id: entry
				required property var modelData
				required property int index
				readonly property bool line: modelData === "-"
				readonly property color tone: modelData.danger ? Theme.danger : Theme.text
				width: parent.width
				height: line ? 9 : 34
				Rectangle { visible: entry.line; anchors.centerIn: parent; width: parent.width - 16; height: 1; color: FilesLook.line }
				Rectangle {
					visible: !entry.line
					anchors.fill: parent
					radius: 9
					opacity: entry.modelData.off ? 0.4 : 1
					color: Qt.alpha(entry.tone, root.at === entry.index && !entry.modelData.off ? 0.12 : 0)
					Icon { x: 11; anchors.verticalCenter: parent.verticalCenter; name: entry.modelData.icon ?? ""; size: 15; color: entry.tone }
					Text {
						anchors { left: parent.left; leftMargin: 36; right: hint.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
						text: entry.modelData.text ?? ""
						color: entry.tone
						elide: Text.ElideRight
						font.pixelSize: 13
					}
					Text { id: hint; anchors { right: parent.right; rightMargin: 11; verticalCenter: parent.verticalCenter } text: entry.modelData.keys ?? ""; color: Theme.textDim; font.pixelSize: 11 }
					MouseArea {
						anchors.fill: parent
						hoverEnabled: true
						cursorShape: entry.modelData.off ? Qt.ArrowCursor : Qt.PointingHandCursor
						onPositionChanged: root.at = entry.index
						onClicked: root.run(entry.index)
					}
				}
			}
		}
	}
}
