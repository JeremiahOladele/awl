import QtQuick
import QtQuick.Shapes

// A built-in wallpaper: a sky, a sun and two hills (colours from one of Fl.scenes).
Item {
	id: root
	property var scene: Fl.scenes[0]
	clip: true
	Rectangle { anchors.fill: parent; color: root.scene.sky }
	Shape {
		// drawn on 600×360 and stretched to cover, keeping its shape
		readonly property real k: Math.max(root.width / 600, root.height / 360)
		width: 600; height: 360
		scale: k
		transformOrigin: Item.TopLeft
		x: (root.width - 600 * k) / 2
		y: root.height - 360 * k
		preferredRendererType: Shape.CurveRenderer
		ShapePath { strokeColor: "transparent"; fillColor: root.scene.sun; PathAngleArc { centerX: 430; centerY: 120; radiusX: 46; radiusY: 46; sweepAngle: 360 } }
		ShapePath { strokeColor: "transparent"; fillColor: root.scene.h1; PathSvg { path: "M0 250 Q150 150 300 230 T600 200 V360 H0z" } }
		ShapePath { strokeColor: "transparent"; fillColor: root.scene.h2; PathSvg { path: "M0 300 Q200 240 380 300 T600 280 V360 H0z" } }
	}
}
