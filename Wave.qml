import QtQuick
import QtQuick.Shapes

// Where a track is, as in the Media tab: the part played is a wave that moves while it plays (flat
// while paused), the rest a plain line, a small upright bar between. Drag it, or click where to go.
Item {
	id: root
	property real value: 0      // 0 to 1
	property bool moving: false // playing: the wave rolls
	property bool usable: true
	readonly property bool dragging: touch.pressed && touch.dragged
	property real preview: 0    // where the drag would go
	signal picked(share: real)

	implicitHeight: 32
	readonly property real shownValue: dragging ? preview : value
	readonly property real end: Math.max(0, Math.min(width, shownValue * width))
	readonly property real middle: height / 2

	property real amp: moving ? 3.6 : 0
	Behavior on amp { NumberAnimation { duration: Theme.ms(400); easing.type: Easing.InOutQuad } }
	property real phase: 0
	NumberAnimation on phase { running: root.moving && root.visible; from: 0; to: 2 * Math.PI; duration: 1800; loops: Animation.Infinite }
	readonly property real wavelength: 26

	readonly property var points: {
		const pts = [];
		const stop = Math.max(0, end - 8);
		for (let x = 2; x < stop; x += 2)
			pts.push(Qt.point(x, middle + amp * Math.sin(x / wavelength * 2 * Math.PI - phase)));
		pts.push(Qt.point(stop, middle + amp * Math.sin(stop / wavelength * 2 * Math.PI - phase)));
		return pts;
	}

	Shape {
		anchors.fill: parent
		preferredRendererType: Shape.CurveRenderer
		// played: the wave
		ShapePath {
			strokeColor: root.end > 10 ? Theme.slider : "transparent"
			strokeWidth: 5.5
			fillColor: "transparent"
			capStyle: ShapePath.RoundCap
			joinStyle: ShapePath.RoundJoin
			PathPolyline { path: root.points }
		}
		// still to come: a plain line
		ShapePath {
			strokeColor: root.width - root.end > 11 ? Qt.alpha(Theme.text, 0.22) : "transparent"
			strokeWidth: 5.5
			fillColor: "transparent"
			capStyle: ShapePath.RoundCap
			startX: Math.min(root.width - 3, root.end + 8)
			startY: root.middle
			PathLine { x: root.width - 3; y: root.middle }
		}
	}
	// where it is
	Rectangle {
		x: root.end - width / 2
		anchors.verticalCenter: parent.verticalCenter
		width: 5
		height: root.dragging || touch.containsMouse && root.usable ? 28 : 24
		radius: 2
		color: Theme.text
		Behavior on height { NumberAnimation { duration: Theme.ms(120) } }
	}

	MouseArea {
		id: touch
		anchors { fill: parent; topMargin: -6; bottomMargin: -6 }
		enabled: root.usable
		hoverEnabled: true
		preventStealing: true
		cursorShape: root.usable ? Qt.PointingHandCursor : Qt.ArrowCursor
		property bool dragged: false
		property real fromX: 0
		function share(x: real): real { return Math.max(0, Math.min(1, x / root.width)); }
		onPressed: m => { fromX = m.x; dragged = false; root.preview = share(m.x); }
		onPositionChanged: m => {
			if (!pressed) return;
			if (!dragged && Math.abs(m.x - fromX) < 3) return;
			dragged = true;
			root.preview = share(m.x);
		}
		onReleased: m => { root.picked(share(m.x)); dragged = false; }
	}
}
