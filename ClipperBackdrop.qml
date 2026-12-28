import Quickshell
import Quickshell.Wayland
import QtQuick

// Black over what's recorded, while Clipper's Record tab records a scene with the screen turned off
// (ClipperRecorder.qml): the scene's other sources are shown over it. Clicks pass through it. `rect`
// is where, in the screen's own units.
PanelWindow {
	id: root
	property var rect: ({ x: 0, y: 0, w: 320, h: 180 })
	color: "black"
	exclusionMode: ExclusionMode.Ignore
	WlrLayershell.layer: WlrLayer.Overlay
	WlrLayershell.namespace: "awl-clipper-backdrop"
	mask: Region {}
	anchors { left: true; top: true }
	margins { left: Math.round(rect.x); top: Math.round(rect.y) }
	implicitWidth: Math.round(rect.w)
	implicitHeight: Math.round(rect.h)
}
