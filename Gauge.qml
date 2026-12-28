import QtQuick
import QtQuick.Shapes

// Open ring that fills clockwise as `value` goes from 0 to 1.
Shape {
	id: root
	property real value: 0
	property real thickness: 8
	property real from: 135   // degrees, clockwise from the right
	property real sweep: 270
	property color color: Theme.text
	preferredRendererType: Shape.CurveRenderer

	component Arc: ShapePath {
		id: arc
		property real turn: 0
		strokeWidth: root.thickness
		fillColor: "transparent"
		capStyle: ShapePath.RoundCap
		PathAngleArc {
			centerX: root.width / 2
			centerY: root.height / 2
			radiusX: (root.width - root.thickness) / 2
			radiusY: (root.height - root.thickness) / 2
			startAngle: root.from
			sweepAngle: arc.turn
		}
	}
	Arc { strokeColor: Qt.alpha(Theme.text, 0.13); turn: root.sweep }
	Arc { strokeColor: root.color; turn: Math.max(0.01, root.sweep * Math.min(1, root.value)) }
}
