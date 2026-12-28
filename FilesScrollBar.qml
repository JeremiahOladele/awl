import QtQuick

// A scroll bar to drag, for any scrolling part of Files Plus (the tagging rules, the tag picker…): the
// knob shows where you are and how much there is, and dragging it, or pressing anywhere along it, goes
// straight there. Only there when there is more than fits. (The file list has its own: FileTable's rail.)
Item {
	id: root
	required property Flickable flick
	readonly property real room: Math.max(0, flick.contentHeight - flick.height)
	readonly property real knobH: Math.max(36, height * Math.min(1, flick.height / Math.max(1, flick.contentHeight)))
	readonly property real track: Math.max(1, height - knobH)
	property bool dragging: false
	property real grab: 0
	visible: room > 1
	width: 14
	z: 5

	function move(y: real): void {
		const part = Math.max(0, Math.min(1, (y - grab) / track));
		flick.contentY = flick.originY + part * room;
	}

	Rectangle {
		anchors.horizontalCenter: parent.horizontalCenter
		width: 4
		height: parent.height
		radius: 2
		color: Qt.alpha(Theme.text, hit.containsMouse || root.dragging ? 0.08 : 0.04)
	}
	Rectangle {
		id: knob
		anchors.horizontalCenter: parent.horizontalCenter
		y: root.room > 0 ? Math.max(0, Math.min(1, (root.flick.contentY - root.flick.originY) / root.room)) * root.track : 0
		width: hit.containsMouse || root.dragging ? 8 : 5
		height: root.knobH
		radius: width / 2
		color: Qt.alpha(Theme.text, root.dragging ? 0.5 : hit.containsMouse ? 0.38 : 0.24)
		Behavior on width { NumberAnimation { duration: Theme.ms(120) } }
	}
	MouseArea {
		id: hit
		anchors.fill: parent
		hoverEnabled: true
		preventStealing: true
		cursorShape: Qt.PointingHandCursor
		onPressed: mouse => {
			// On the knob: it keeps where you took it. Elsewhere: the knob's middle comes to the pointer.
			root.grab = mouse.y >= knob.y && mouse.y <= knob.y + knob.height ? mouse.y - knob.y : root.knobH / 2;
			root.dragging = true;
			root.move(mouse.y);
		}
		onPositionChanged: mouse => { if (pressed) root.move(mouse.y); }
		onReleased: root.dragging = false
		onCanceled: root.dragging = false
	}
}
