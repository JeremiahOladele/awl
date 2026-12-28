import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import QtQuick

// One of a scene's sources on the screen itself while recording (ClipperRecorder.qml): a camera, or
// another window's live picture (`toplevel` set). Over everything, and clicks pass through it. `rect`
// is where, in the screen's own units. A camera draws into `view` while it's here.
PanelWindow {
	id: root
	property var rect: ({ x: 0, y: 0, w: 320, h: 180 })
	property string shape: "rounded"
	property var toplevel: null // a window's Wayland toplevel: shows that window instead of a camera
	color: "transparent"
	exclusionMode: ExclusionMode.Ignore
	WlrLayershell.layer: WlrLayer.Overlay
	WlrLayershell.namespace: "awl-clipper-camera"
	mask: Region {}
	anchors { left: true; top: true }
	margins { left: Math.round(rect.x); top: Math.round(rect.y) }
	implicitWidth: Math.round(rect.w)
	implicitHeight: Math.round(rect.h)
	readonly property alias view: camView
	ClipperCamView { id: camView; anchors.fill: parent; shape: root.shape; visible: root.toplevel === null }
	ClippingRectangle {
		anchors.fill: parent
		visible: root.toplevel !== null
		color: "#0c0b10"
		radius: root.shape === "circle" ? width / 2 : root.shape === "rounded" ? Math.min(width, height) * 0.12 : 0
		ScreencopyView {
			anchors.fill: parent
			captureSource: root.toplevel
			live: true
		}
	}
}
