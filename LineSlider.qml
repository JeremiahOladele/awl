import QtQuick

// Thin sideways slider. Only the knob moves it, dragged: a click elsewhere on it, or scrolling over
// it, does nothing (and scrolls whatever it sits in), so passing over it with the wheel never changes
// a value. `bar`: the knob is a small upright bar standing past the line (as on the Media tab)
// instead of a round one; it can be grabbed a little either side of it.
Item {
	id: root
	property real value: 0 // 0 to 1
	property bool usable: true
	property bool bar: false
	readonly property bool pressed: touch.pressed
	signal moved(value: real)

	property real shown: value
	Behavior on shown { enabled: !root.pressed; NumberAnimation { duration: Theme.ms(160); easing.type: Easing.OutCubic } }

	implicitWidth: 160
	implicitHeight: 20
	opacity: usable ? 1 : 0.4

	Rectangle {
		id: track
		anchors.fill: parent
		radius: height / 2
		color: Qt.alpha(Theme.text, 0.10)
		Rectangle {
			width: root.bar ? knob.x + knob.width / 2 : knob.x + knob.width
			height: parent.height
			radius: height / 2
			color: Theme.slider
		}
		Rectangle {
			id: knob
			width: root.bar ? 4 : parent.height
			height: root.bar ? parent.height + 14 : width
			y: (parent.height - height) / 2
			radius: root.bar ? 2 : width / 2
			x: root.shown * (track.width - width)
			color: Theme.text
			scale: root.pressed ? 1.12 : knobOver ? 1.2 : 1
			Behavior on scale { NumberAnimation { duration: Theme.ms(180); easing.type: Easing.OutBack; easing.overshoot: 2.2 } }
			readonly property bool knobOver: touch.containsMouse && touch.onKnob(touch.mouseX)
		}
	}
	MouseArea {
		id: touch
		anchors { fill: parent; margins: -5 }
		enabled: root.usable
		preventStealing: true
		hoverEnabled: true
		cursorShape: knob.knobOver || pressed ? Qt.PointingHandCursor : Qt.ArrowCursor
		readonly property real slack: Math.max(3, (16 - knob.width) / 2) // a thin knob is easier to grab
		function onKnob(x: real): bool { return x - 5 >= knob.x - slack && x - 5 <= knob.x + knob.width + slack; }
		// Grab the knob and drag: it moves by as much as the cursor does, from where it was.
		property real fromX: 0
		property real fromValue: 0
		property bool dragged: false
		onPressed: m => {
			if (!onKnob(m.x)) { m.accepted = false; return; } // only the knob
			fromX = m.x; fromValue = root.value; dragged = false;
		}
		onPositionChanged: m => {
			if (!pressed) return; // only hovering
			if (!dragged && Math.abs(m.x - fromX) < 3) return;
			dragged = true;
			root.moved(Math.max(0, Math.min(1, fromValue + (m.x - fromX) / (track.width - knob.width))));
		}
		// no onWheel: the wheel goes on to whatever the slider sits in
	}
}
