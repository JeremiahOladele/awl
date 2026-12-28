import QtQuick
import QtQuick.Shapes

// One of Fl.icons, drawn as a stroke (or filled) on a 24×24 grid and scaled to `size`.
Item {
	id: root
	property string d
	property color color: Fl.text
	property real size: 18
	property real stroke: 2.5
	property bool filled: false
	width: size
	height: size
	Shape {
		width: 24
		height: 24
		anchors.centerIn: parent
		scale: root.size / 24
		preferredRendererType: Shape.CurveRenderer
		ShapePath {
			strokeColor: root.filled ? "transparent" : root.color
			strokeWidth: root.stroke
			fillColor: root.filled ? root.color : "transparent"
			capStyle: ShapePath.RoundCap
			joinStyle: ShapePath.RoundJoin
			PathSvg { path: root.d }
		}
	}
}
