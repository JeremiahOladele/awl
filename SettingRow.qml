import QtQuick

// One option from Settings.qml with a slider. Anything placed inside goes below the slider.
Rectangle {
	id: root
	property string setting
	property string title
	property string about
	property bool usable: true
	enabled: usable
	opacity: usable ? 1 : 0.4
	property real from: 0
	property real to: 1
	property real step: 0.01
	property bool live: true // apply while dragging, or only on letting go
	property var format: null // how the amount is written, from the value; a percentage if not given
	default property alias extra: below.data
	property real unset: NaN // what the setting at 0 stands for, when 0 means "Auto" (the size: Theme.autoScale)
	readonly property bool isAuto: !isNaN(unset) && saved === 0
	readonly property real saved: Settings[setting]
	property real value: isAuto ? unset : saved
	onSavedChanged: if (!touch.pressed) value = isAuto ? unset : saved
	onUnsetChanged: if (isAuto && !touch.pressed) value = unset
	Component.onCompleted: value = isAuto ? unset : saved

	width: parent.width
	height: content.height + 36
	radius: 20
	color: Qt.alpha(Theme.text, 0.065)

	function pick(x: real): void {
		const raw = from + (to - from) * Math.max(0, Math.min(1, (x - knob.width / 2) / (track.width - knob.width)));
		value = Math.round(raw / step) * step;
		if (live) Settings.set(setting, value);
	}

	Column {
		id: content
		anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 22 }
		spacing: 12
		Item {
			width: parent.width
			height: words.height
			Column {
				id: words
				anchors { left: parent.left; right: amount.left; rightMargin: 16 }
				spacing: 2
				Text { text: root.title; color: Theme.text; font { pixelSize: 16; weight: Font.DemiBold } }
				Text { width: parent.width; wrapMode: Text.Wrap; text: root.about; color: Theme.textDim; font.pixelSize: 13 }
			}
			Text {
				id: amount
				anchors { right: reset.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
				text: (root.isAuto && Math.abs(root.value - root.unset) < 0.004 ? "Auto " : "") + (root.format ? root.format(root.value) : Math.round(root.value * 100) + "%")
				color: Theme.text
				font { pixelSize: 18; weight: Font.Bold }
			}
			Item { // back to normal
				id: reset
				readonly property real normal: Settings.defaults[root.setting]
				anchors { right: parent.right; verticalCenter: parent.verticalCenter }
				width: 32
				height: 32
				opacity: (isNaN(root.unset) ? Math.abs(root.value - normal) > 0.004 : !root.isAuto) ? (back.containsMouse ? 1 : 0.6) : 0
				Icon { anchors.centerIn: parent; name: "restart"; size: 18 }
				MouseArea {
					id: back
					anchors.fill: parent
					enabled: parent.opacity > 0
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onClicked: Settings.set(root.setting, reset.normal)
				}
			}
		}
		Rectangle {
			id: track
			width: parent.width
			height: 26
			radius: 13
			color: Qt.alpha(Theme.text, 0.10)
			readonly property real filled: (root.value - root.from) / (root.to - root.from)
			Rectangle {
				width: knob.x + knob.width
				height: parent.height
				radius: 13
				color: Theme.slider
			}
			Rectangle {
				id: knob
				x: track.filled * (track.width - width)
				width: 26
				height: 26
				radius: 13
				color: Theme.text
				scale: touch.pressed ? 1.12 : 1
				Behavior on scale { NumberAnimation { duration: Theme.ms(120) } }
			}
			// Only the knob moves it, dragged; a click elsewhere or the wheel over it does nothing
			// (the wheel scrolls the page), so scrolling past it never changes a setting
			MouseArea {
				id: touch
				anchors { fill: parent; margins: -5 }
				hoverEnabled: true
				readonly property bool overKnob: containsMouse && mouseX - 5 >= knob.x - 3 && mouseX - 5 <= knob.x + knob.width + 3
				cursorShape: overKnob || pressed ? Qt.PointingHandCursor : Qt.ArrowCursor
				property real grip: 0 // where on the knob it was grabbed, from its middle
				onPressed: m => {
					const inside = m.x - 5 - knob.x;
					if (inside < -3 || inside > knob.width + 3) { m.accepted = false; return; }
					grip = inside - knob.width / 2;
				}
				onPositionChanged: m => { if (pressed) root.pick(m.x - 5 - grip); }
				onReleased: Settings.set(root.setting, root.value)
			}
		}
		Item { id: below; width: parent.width; height: childrenRect.height; visible: children.length > 0 }
	}
}
