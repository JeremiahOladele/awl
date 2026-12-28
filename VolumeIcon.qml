import QtQuick
import QtQuick.Shapes

// A solid speaker with a fan of sound in front, like the Wi-Fi fan: the whole fan faint, and as far
// as the volume reaches in full. Crossed out at zero.
Item {
	id: root
	property real level: 0
	property color color: Theme.inverse
	width: 20
	height: 20
	property real reach: Math.max(0, Math.min(1, level))
	Behavior on reach { NumberAnimation { duration: Theme.ms(160); easing.type: Easing.OutCubic } }

	Icon { anchors.centerIn: parent; size: 20; name: "speaker"; solid: true; color: root.color }
	// A ring's slice in front of the speaker, from radius 3.4 out to `radius`
	component Fan: Shape {
		id: fan
		property real radius: 11.6
		property real shade: 1
		anchors.centerIn: parent
		width: 24
		height: 24
		scale: root.width / 24
		preferredRendererType: Shape.CurveRenderer
		ShapePath {
			id: edge
			readonly property real r: Math.max(3.5, fan.radius)
			readonly property real a: 38 * Math.PI / 180
			strokeColor: Qt.alpha(root.color, fan.shade)
			strokeWidth: 1.4
			fillColor: strokeColor
			joinStyle: ShapePath.RoundJoin
			startX: 10.4 + 3.4 * Math.cos(edge.a); startY: 12 - 3.4 * Math.sin(edge.a)
			PathLine { x: 10.4 + edge.r * Math.cos(edge.a); y: 12 - edge.r * Math.sin(edge.a) }
			PathArc { x: 10.4 + edge.r * Math.cos(edge.a); y: 12 + edge.r * Math.sin(edge.a); radiusX: edge.r; radiusY: edge.r }
			PathLine { x: 10.4 + 3.4 * Math.cos(edge.a); y: 12 + 3.4 * Math.sin(edge.a) }
			PathArc { x: 10.4 + 3.4 * Math.cos(edge.a); y: 12 - 3.4 * Math.sin(edge.a); radiusX: 3.4; radiusY: 3.4; direction: PathArc.Counterclockwise }
		}
	}
	Fan { shade: 0.3 }
	Fan { radius: 3.4 + 8.2 * root.reach; visible: root.reach > 0.01 }
	Icon { anchors.centerIn: parent; size: 20; name: "slash"; color: root.color; visible: root.level <= 0 }
}
