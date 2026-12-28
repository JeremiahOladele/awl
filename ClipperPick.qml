import Quickshell
import Quickshell.Hyprland
import QtQuick

// Clipper's picker, under the bar in the border's own window: while the bar is on Box, drag a box;
// on Window, click a window. Either is taken the moment it is picked. Pictures are cut from the
// screen as it was when Print was pressed (shown here, held still); recordings see it live.
// Right click or Esc closes Clipper.
Item {
	id: root
	required property string screenName
	readonly property bool on: Clipper.picking === screenName
	visible: on
	readonly property var monitor: Hyprland.monitors.values.find(m => m.name === screenName)
	readonly property bool windows: Clipper.area === "window"
	onOnChanged: { from = Qt.point(-1, -1); to = from; dragging = false; if (on) Hyprland.refreshToplevels(); }
	onWindowsChanged: if (windows) Hyprland.refreshToplevels()

	// The windows on this screen, the one on top first: { x, y, w, h, title }
	readonly property var shown: {
		const ws = monitor?.activeWorkspace?.id, mx = monitor?.x ?? 0, my = monitor?.y ?? 0;
		return Hyprland.toplevels.values.map(t => t.lastIpcObject).filter(o => o && o.workspace?.id === ws && o.mapped !== false && o.size)
			.sort((a, b) => (b.floating - a.floating) || (a.focusHistoryID - b.focusHistoryID))
			.map(o => ({ x: o.at[0] - mx, y: o.at[1] - my, w: o.size[0], h: o.size[1], title: o.title || o.class }));
	}
	property point pointer: Qt.point(-1, -1)
	readonly property var under: windows ? shown.find(w => pointer.x >= w.x && pointer.x < w.x + w.w && pointer.y >= w.y && pointer.y < w.y + w.h) ?? null : null

	property point from: Qt.point(-1, -1)
	property point to: Qt.point(-1, -1)
	property bool dragging: false
	readonly property rect box: windows ? (under ? Qt.rect(under.x, under.y, under.w, under.h) : Qt.rect(0, 0, 0, 0))
		: dragging ? Qt.rect(Math.min(from.x, to.x), Math.min(from.y, to.y), Math.abs(to.x - from.x), Math.abs(to.y - from.y)) : Qt.rect(0, 0, 0, 0)

	function done(): void {
		// Plain numbers, read before anything changes: a rect read from a property stays tied to it,
		// so once dragging stops it would read as the empty box and the capture would be skipped.
		const b = { x: Math.round(box.x), y: Math.round(box.y), w: Math.round(box.width), h: Math.round(box.height) };
		dragging = false;
		if (b.w < 4 || b.h < 4) return; // a click, not a box: keep drawing
		Clipper.take(b, "");
	}

	// The still screen (pictures)
	Image { anchors.fill: parent; source: root.on && Clipper.kind === "picture" ? Clipper.still : ""; cache: false }
	// Darker everywhere but the box
	Item {
		anchors.fill: parent
		readonly property rect b: root.box
		readonly property color dim: Qt.rgba(0, 0, 0, 0.4)
		Rectangle { x: 0; y: 0; width: parent.width; height: parent.b.y; color: parent.dim }
		Rectangle { x: 0; y: parent.b.y + parent.b.height; width: parent.width; height: parent.height - y; color: parent.dim }
		Rectangle { x: 0; y: parent.b.y; width: parent.b.x; height: parent.b.height; color: parent.dim }
		Rectangle { x: parent.b.x + parent.b.width; y: parent.b.y; width: parent.width - x; height: parent.b.height; color: parent.dim }
		Rectangle {
			x: parent.b.x - 1; y: parent.b.y - 1; width: parent.b.width + 2; height: parent.b.height + 2
			visible: parent.b.width > 0
			color: "transparent"
			border { width: 2; color: Theme.slider }
			radius: 3
		}
		// Its size (and the window's name), under it
		Rectangle {
			visible: parent.b.width > 0
			x: Math.max(8, Math.min(root.width - width - 8, parent.b.x))
			y: parent.b.y + parent.b.height + 8 > root.height - 34 ? Math.max(8, parent.b.y - 34) : parent.b.y + parent.b.height + 8
			width: sizeText.width + 18; height: 26; radius: 13
			color: Theme.text
			Text {
				id: sizeText
				anchors.centerIn: parent
				text: (root.windows && root.under ? root.under.title + "  ·  " : "") + Math.round(parent.parent.b.width * Clipper.monitorScale) + " × " + Math.round(parent.parent.b.height * Clipper.monitorScale)
				color: Theme.inverse
				font.pixelSize: 12
			}
		}
	}
	MouseArea {
		anchors.fill: parent
		hoverEnabled: true
		cursorShape: root.windows ? Qt.PointingHandCursor : Qt.CrossCursor
		acceptedButtons: Qt.LeftButton | Qt.RightButton
		onPositionChanged: mouse => { root.pointer = Qt.point(mouse.x, mouse.y); if (root.dragging) root.to = Qt.point(mouse.x, mouse.y); }
		onPressed: mouse => {
			if (mouse.button === Qt.RightButton || root.windows) return;
			root.from = Qt.point(mouse.x, mouse.y);
			root.to = root.from;
			root.dragging = true;
		}
		onReleased: mouse => {
			if (mouse.button === Qt.RightButton) { Clipper.close(); return; }
			root.done();
		}
	}
}
