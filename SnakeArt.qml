import QtQuick
import QtQuick.Shapes

// A little snake after its apple: Snake's picture on the games shelf (PanelPlay.qml)
Item {
	id: root
	implicitWidth: 108
	implicitHeight: 42
	readonly property color skin: Theme.light ? "#23804b" : Theme.good
	Shape {
		anchors.fill: parent
		preferredRendererType: Shape.CurveRenderer
		ShapePath {
			fillColor: "transparent"
			strokeColor: root.skin
			strokeWidth: 9
			joinStyle: ShapePath.RoundJoin
			capStyle: ShapePath.RoundCap
			PathPolyline { path: [Qt.point(8, 34), Qt.point(32, 34), Qt.point(32, 10), Qt.point(56, 10), Qt.point(56, 24), Qt.point(74, 24)] }
		}
	}
	Repeater {
		model: [21.6, 26.4]
		Rectangle { required property real modelData; x: 74; y: modelData - 1.2; width: 2.4; height: 2.4; radius: 1.2; color: Theme.light ? "white" : Theme.ink }
	}
	Rectangle { x: 91; y: 19.5; width: 9; height: 9; radius: 4.5; color: Theme.light ? "#d8364d" : Theme.danger }
	Rectangle { x: 95.5; y: 16.5; width: 4.4; height: 2.4; radius: 1.2; rotation: -28; color: root.skin }
}
