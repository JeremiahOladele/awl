import QtQuick
import QtQuick.Shapes

Item {
	id: root
	property string kind: "wifi"
	property real level: 1
	property real size: 20
	readonly property bool wired: kind.startsWith("wired")
	readonly property bool limited: kind.endsWith("limited")
	readonly property bool connecting: kind === "wifi-connecting"
	property int step: 0 // which bar is lit while connecting

	implicitWidth: size
	implicitHeight: size

	Timer {
		running: root.connecting && root.visible
		interval: 300
		repeat: true
		onTriggered: root.step = (root.step + 1) % 4
	}

	// A solid fan: the whole of it faint, and as much of it as the signal reaches in full
	readonly property int bars: connecting ? step + 1
		: kind === "wifi" || limited ? [0, 0.25, 0.5, 0.75].filter(t => level > t - 0.001).length : 0
	property real reach: bars / 4
	Behavior on reach { NumberAnimation { duration: Theme.ms(200); easing.type: Easing.OutCubic } }
	component Fan: Shape {
		id: fan
		property real radius: 16
		property real shade: 1
		anchors.centerIn: parent
		width: 24
		height: 24
		scale: root.size / 24
		visible: !root.wired
		preferredRendererType: Shape.CurveRenderer
		ShapePath {
			id: edge
			readonly property real r: Math.max(0.01, fan.radius)
			readonly property real k: r * Math.SQRT1_2
			strokeColor: Qt.alpha(Theme.text, fan.shade)
			strokeWidth: 1.4
			fillColor: strokeColor
			joinStyle: ShapePath.RoundJoin
			startX: 12; startY: 20
			PathLine { x: 12 - edge.k; y: 20 - edge.k }
			PathArc { x: 12 + edge.k; y: 20 - edge.k; radiusX: edge.r; radiusY: edge.r }
			PathLine { x: 12; y: 20 }
		}
	}
	Fan { shade: 0.3 }
	Fan { radius: 16 * root.reach; visible: !root.wired && root.reach > 0.02 }

	Icon { anchors.centerIn: parent; size: root.size; visible: root.wired; name: "ethernet"; solid: true }
	Icon { anchors.centerIn: parent; size: root.size; visible: root.kind === "wifi-off"; name: "slash" }
	Icon { anchors.centerIn: parent; size: root.size; visible: root.kind === "wifi-none"; name: "cross" }
	Icon { anchors { centerIn: parent; horizontalCenterOffset: root.wired ? root.size * 0.17 : 0 }
		size: root.size; visible: root.limited; name: "alert"; color: Theme.warning; stroke: 2.4 }
}
