import QtQuick
import QtQuick.Shapes

// Circle that draws itself from the top as `value` goes from 0 to 1.
Shape {
	id: root
	property real value: 0
	property real thickness: 4
	property color color: Theme.text
	visible: value > 0
	preferredRendererType: Shape.CurveRenderer
	ShapePath {
		strokeColor: root.color
		strokeWidth: root.thickness
		fillColor: "transparent"
		capStyle: ShapePath.RoundCap
		PathAngleArc {
			centerX: root.width / 2
			centerY: root.height / 2
			radiusX: (root.width - root.thickness) / 2
			radiusY: radiusX
			startAngle: -90
			sweepAngle: 360 * root.value
		}
	}
}
