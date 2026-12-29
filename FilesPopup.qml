import QtQuick

// A box that opens over everything beside the item it was opened from, and closes on a click
// outside it or Escape. Place one at the top of the window; open it with show(item).
Item {
	id: root
	default property alias content: box.data
	property alias box: box
	property real boxWidth: 260
	property bool above: false
	property bool sticky: false // a click outside or Escape doesn't close it: only its own button does
	signal closed
	anchors.fill: parent
	visible: false
	z: 50
	function show(from: Item): void {
		const at = from.mapToItem(root, 0, 0);
		box.x = Math.max(8, Math.min(root.width - boxWidth - 8, at.x));
		box.y = above ? at.y - box.height - 6 : at.y + from.height + 6;
		visible = true;
		box.forceActiveFocus();
	}
	function hide(): void { if (visible) { visible = false; closed(); } }
	MouseArea { anchors.fill: parent; onPressed: if (!root.sticky) root.hide() }
	MouseArea { x: box.x; y: box.y; width: box.width; height: box.height } // clicks inside stay inside
	Rectangle {
		id: box
		width: root.boxWidth
		height: childrenRect.height + 12
		radius: 14
		color: Theme.light ? "#ffffff" : "#221f2e"
		border { width: 1; color: FilesLook.raised }
		Keys.onEscapePressed: if (!root.sticky) root.hide()
		Keys.onPressed: event => event.accepted = true // keys pressed in a box are never for what is behind it
		onHeightChanged: if (root.above && root.visible) y = Math.max(8, y)
	}
}
