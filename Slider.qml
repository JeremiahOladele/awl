import QtQuick

// Tall slider whose round knob carries the icon. Only the knob moves it, dragged: a click elsewhere
// on it, or scrolling over it, does nothing (and scrolls whatever it sits in), so passing over it
// with the wheel never changes a value. A click on the knob that doesn't drag it is `tapped`.
Item {
	id: root
	property real value: 0 // 0 to 1
	property bool usable: true
	readonly property bool pressed: touch.pressed
	default property alias icon: art.data
	// Being dragged (not just a click on the knob): the knob shows the number instead of its icon
	readonly property bool dragging: touch.pressed && touch.dragged
	signal moved(value: real)
	signal tapped
	signal pulled // dragged sideways out to the left rather than up or down
	readonly property bool hovered: touch.containsMouse
	readonly property bool knobHovered: touch.containsMouse && touch.mouseY - 4 >= knob.y && touch.mouseY - 4 <= knob.y + knob.height

	// Follows the finger while dragging, and glides when something else changes it.
	property real shown: value
	Behavior on shown { enabled: !root.pressed; NumberAnimation { duration: Theme.ms(160); easing.type: Easing.OutCubic } }

	implicitWidth: 34
	implicitHeight: 160
	opacity: usable ? 1 : 0.4

	Rectangle {
		id: track
		anchors { top: parent.top; horizontalCenter: parent.horizontalCenter }
		width: 30
		height: parent.height - 24
		radius: width / 2
		color: Qt.alpha(Theme.text, 0.10)

		Rectangle {
			anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
			height: parent.height - knob.y
			radius: width / 2
			color: Theme.slider
		}
		Rectangle {
			id: knob
			width: parent.width
			height: width
			radius: width / 2
			y: (1 - root.shown) * (track.height - height)
			color: Theme.text
			// Pops up a little under the cursor
			scale: root.dragging ? 1.12 : root.knobHovered || root.pressed ? 1.18 : 1
			Behavior on scale { NumberAnimation { duration: Theme.ms(180); easing.type: Easing.OutBack; easing.overshoot: 2.2 } }
			Item {
				id: art
				anchors.fill: parent
				opacity: root.dragging ? 0 : 1
				scale: root.dragging ? 0.6 : 1
				Behavior on opacity { NumberAnimation { duration: Theme.ms(120) } }
				Behavior on scale { NumberAnimation { duration: Theme.ms(120) } }
			}
			Text {
				anchors.centerIn: parent
				text: Math.round(root.value * 100)
				color: Theme.inverse
				font { pixelSize: text.length > 2 ? 11 : 13; weight: Font.Bold }
				opacity: root.dragging ? 1 : 0
				scale: root.dragging ? 1 : 0.6
				Behavior on opacity { NumberAnimation { duration: Theme.ms(120) } }
				Behavior on scale { NumberAnimation { duration: Theme.ms(120) } }
			}
		}
	}
	Text {
		anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter }
		text: root.usable ? Math.round(root.value * 100) + "%" : "None"
		color: Theme.text
		font.pixelSize: 12
	}
	MouseArea {
		id: touch
		anchors.fill: track
		anchors.margins: -4
		enabled: root.usable
		preventStealing: true
		hoverEnabled: true
		cursorShape: root.knobHovered || pressed ? Qt.PointingHandCursor : Qt.ArrowCursor
		property real grip: 0 // where on the knob it was grabbed
		property real start: 0
		property real startX: 0
		property bool onKnob: false
		property bool dragged: false
		function at(y: real): real { return Math.max(0, Math.min(1, 1 - (y - 4 - grip) / (track.height - knob.height))); }
		onPressed: m => {
			const inside = m.y - 4 - knob.y;
			onKnob = inside >= 0 && inside <= knob.height;
			if (!onKnob) { m.accepted = false; return; } // only the knob
			grip = inside;
			start = m.y;
			startX = m.x;
			dragged = false;
		}
		onPositionChanged: m => {
			if (!pressed) return;
			if (startX - m.x > 28 && startX - m.x > Math.abs(m.y - start) * 1.5) { root.pulled(); return; }
			if (Math.abs(m.y - start) > 4) dragged = true;
			if (dragged) root.moved(at(m.y));
		}
		onReleased: if (!dragged) root.tapped()
		// no onWheel: the wheel goes on to whatever the slider sits in
	}
}
