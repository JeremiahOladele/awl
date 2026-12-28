import QtQuick
import QtQuick.Shapes

// Clipper's mark: two round-ended arcs around a dot, turned 30°. `breathing` (while recording)
// moves the arcs slowly out from the middle and back.
Item {
	id: root
	property real size: 24
	property color color: Theme.text
	property bool breathing: false
	property real stroke: 3.2
	implicitWidth: size
	implicitHeight: size

	// How far out the arcs are, in the 24-unit drawing
	property real out: 0
	SequentialAnimation on out {
		running: root.breathing
		loops: Animation.Infinite
		NumberAnimation { to: 1.4; duration: 1300; easing.type: Easing.InOutSine }
		NumberAnimation { to: 0; duration: 1300; easing.type: Easing.InOutSine }
		onRunningChanged: if (!running) root.out = 0
	}

	component Part: Shape {
		id: part
		property string path
		property real dx: 0
		property real dy: 0
		property bool filled: false
		width: 24; height: 24
		preferredRendererType: Shape.CurveRenderer
		transform: Translate { x: dx; y: dy }
		ShapePath {
			strokeColor: root.color
			strokeWidth: root.stroke
			fillColor: "transparent"
			capStyle: ShapePath.RoundCap
			PathSvg { path: part.path }
		}
	}
	Item {
		width: 24; height: 24
		scale: root.size / 24
		transformOrigin: Item.TopLeft
		// Each arc moves along the line through its middle: 30° and 210°
		Part { path: "M18.13 6.86 A8 8 0 0 1 10.61 19.88"; dx: root.out * 0.866; dy: root.out * 0.5 }
		Part { path: "M5.87 17.14 A8 8 0 0 1 13.39 4.12"; dx: -root.out * 0.866; dy: -root.out * 0.5 }
		Rectangle { x: 12 - width / 2; y: 12 - height / 2; width: 3.4; height: 3.4; radius: 1.7; color: root.color }
	}
}
