//@ pragma AppId awl-share-picker
//@ pragma ShellId awl-share-picker
//@ pragma IconTheme breeze-dark
import Quickshell
import Quickshell.Wayland
import QtQuick

// awl's screen-sharing picker. When an app (Discord, a browser, OBS) asks to share the screen,
// Hyprland's portal (xdg-desktop-portal-hyprland) starts scripts/share-picker, which opens this:
// pick a whole screen, one window, or a part of the screen. The choice is written to the file in
// AWL_SHARE_OUT, which the script hands back to the portal; closing it shares nothing.
ShellRoot {
	Component.onCompleted: Quickshell.watchFiles = false
	FloatingWindow {
		id: window
		title: "Share your screen"
		color: "transparent"
		visible: !view.drawing
		implicitWidth: 860
		implicitHeight: 620
		onClosed: view.cancel()
		SharePickerView { id: view }
	}

	// A part of the screen: drawn over each screen, drag a box
	Variants {
		model: view.drawing ? Quickshell.screens : []
		PanelWindow {
			id: overlay
			required property var modelData
			screen: modelData
			anchors { left: true; right: true; top: true; bottom: true }
			exclusionMode: ExclusionMode.Ignore
			WlrLayershell.layer: WlrLayer.Overlay
			WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
			color: "transparent"
			property point from: Qt.point(0, 0)
			property rect box: Qt.rect(0, 0, 0, 0)
			Rectangle { anchors.fill: parent; color: Qt.rgba(0, 0, 0, 0.35) }
			Rectangle {
				visible: overlay.box.width > 0
				x: overlay.box.x; y: overlay.box.y; width: overlay.box.width; height: overlay.box.height
				color: Qt.rgba(1, 1, 1, 0.08)
				border { width: 2; color: Theme.slider }
				Text {
					anchors { top: parent.bottom; topMargin: 6; left: parent.left }
					text: `${Math.round(overlay.box.width)} × ${Math.round(overlay.box.height)}`
					color: "white"
					font.pixelSize: 13
					style: Text.Outline
					styleColor: Qt.rgba(0, 0, 0, 0.6)
				}
			}
			Text {
				anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 40 }
				visible: overlay.box.width === 0
				text: "Drag over the part of the screen to share  ·  Esc to go back"
				color: "white"
				font.pixelSize: 16
				style: Text.Outline
				styleColor: Qt.rgba(0, 0, 0, 0.6)
			}
			MouseArea {
				anchors.fill: parent
				cursorShape: Qt.CrossCursor
				focus: true
				Keys.onEscapePressed: view.drawing = false
				onPressed: m => { overlay.from = Qt.point(m.x, m.y); overlay.box = Qt.rect(m.x, m.y, 0, 0); }
				onPositionChanged: m => {
					const x = Math.min(overlay.from.x, m.x), y = Math.min(overlay.from.y, m.y);
					overlay.box = Qt.rect(x, y, Math.abs(m.x - overlay.from.x), Math.abs(m.y - overlay.from.y));
				}
				onReleased: {
					const b = overlay.box;
					if (b.width < 8 || b.height < 8) { overlay.box = Qt.rect(0, 0, 0, 0); return; }
					view.shareRegion(overlay.modelData.name, b);
				}
			}
		}
	}
}
