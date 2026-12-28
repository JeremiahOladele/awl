import Quickshell
import Quickshell.Wayland
import QtQuick

// While files are dragged out of Files Plus: the screen a little darker, so it's plain that a drag is
// going on (the files themselves follow the cursor as a fan of cards: FileTable.qml). Clicks and the
// drop pass through it to the app under it (no input region). `qs -c awl ipc call drag on true`.
PanelWindow {
	id: root
	property bool on: false
	color: "transparent"
	visible: shade.opacity > 0
	exclusionMode: ExclusionMode.Ignore
	WlrLayershell.layer: WlrLayer.Top
	WlrLayershell.namespace: "awl-drag-dim"
	mask: Region {}
	anchors { left: true; right: true; top: true; bottom: true }
	Rectangle {
		id: shade
		anchors.fill: parent
		color: "black"
		opacity: root.on ? 0.22 : 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(180); easing.type: Easing.OutCubic } }
	}
}
