import QtQuick
import QtQuick.Effects
import QtMultimedia

// The camera's picture in a shape (box, rounded or circle), mirrored like a mirror: Clipper's Record
// tab shows it on the preview and, while recording, on the screen itself (ClipperCamScreen.qml).
// It has no camera of its own: the Record tab has one, and points it at `output` of whichever view
// is showing, so the camera stays open when the picture moves from the preview to the screen.
Item {
	id: root
	property string shape: "rounded"
	property bool hasCamera: true
	readonly property alias output: video
	readonly property bool showing: video.sourceRect.width > 0

	Item {
		id: picture
		anchors.fill: parent
		layer.enabled: true
		layer.effect: MultiEffect {
			maskEnabled: true
			maskSource: shapeMask
			maskThresholdMin: 0.5
			maskSpreadAtMin: 1
		}
		Rectangle { anchors.fill: parent; color: "#1b1a22" }
		VideoOutput {
			id: video
			anchors.fill: parent
			fillMode: VideoOutput.PreserveAspectCrop
			transform: Scale { origin.x: video.width / 2; xScale: -1 }
		}
		Text {
			anchors.centerIn: parent
			visible: !root.showing
			text: root.hasCamera ? "Camera" : "No camera"
			color: Qt.alpha("white", 0.6)
			font.pixelSize: Math.max(10, Math.min(15, root.width / 10))
		}
	}
	Item {
		id: shapeMask
		anchors.fill: parent
		layer.enabled: true
		visible: false
		Rectangle {
			anchors.fill: parent
			radius: root.shape === "circle" ? width / 2 : root.shape === "rounded" ? Math.min(width, height) * 0.12 : 0
			color: "black"
		}
	}
}
