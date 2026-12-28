import Quickshell
import QtQuick

// While Clipper records: a pill in the top right corner, joined to both the top and the right
// border. On top the dot and the recording's name; under the name how long and how big so far.
// After a moment it folds to just the dot; a click opens it again, and the dot in the open pill
// stops the recording. With the Discord preset it turns yellow past the size Discord takes.
// Afterwards it shows the finishing work, and any message.
Item {
	id: root
	readonly property bool shown: Clipper.recording || Clipper.busy !== "" || Clipper.message !== ""
	readonly property bool wide: !Clipper.recording || Clipper.pillOpen
	// How far the top and right border are out: over a full screen app they are away, and the pill
	// sits in the screen's corner by itself.
	property real edgeT: 1
	property real edgeR: 1

	property real reach: shown ? 1 : 0
	Behavior on reach { NumberAnimation { duration: Theme.ms(320); easing.type: Easing.OutCubic } }
	// Grows out of the corner: the shape runs on into the top and the right border
	readonly property rect glass: reach <= 0 ? Qt.rect(0, 0, 0, 0)
		: Qt.rect(x, -Theme.rounding * 2, parent.width - x + Theme.rounding, Theme.rounding * 2 + y + height)
	readonly property Region region: Region { item: root.reach > 0 ? root : null }

	readonly property color warn: Theme.warning
	readonly property color tone: Clipper.overLimit ? warn : "#e5484d"

	readonly property real fullWidth: Clipper.recording ? Math.max(nameText.implicitWidth, details.implicitWidth) + 76 : one.implicitWidth + 74
	readonly property real fullHeight: Clipper.recording ? 66 : 48
	width: (wide ? fullWidth : 60) * reach
	height: (wide ? fullHeight : 60) * reach
	Behavior on width { NumberAnimation { duration: Theme.ms(300); easing.type: Easing.OutCubic } }
	Behavior on height { NumberAnimation { duration: Theme.ms(300); easing.type: Easing.OutCubic } }
	x: parent.width - Theme.sides.r * edgeR - width
	y: Theme.sides.t * edgeT
	clip: true
	visible: reach > 0 && !(Clipper.recording && ClipSettings.get("hideRecDot")) // Clipper's "keep it out of recordings"

	Rectangle {
		anchors.fill: parent
		bottomLeftRadius: Theme.rounding
		color: Theme.shade
	}
	MouseArea { // open: folds it; folded: opens it
		anchors.fill: parent
		cursorShape: Qt.PointingHandCursor
		onClicked: if (Clipper.recording) { if (Clipper.pillOpen) Clipper.pillOpen = false; else Clipper.showPill(); }
	}

	// Pinned to the corner, so it stays put while the pill grows and folds
	Item {
		anchors { right: parent.right; bottom: parent.bottom }
		width: root.wide ? root.fullWidth : 60
		height: root.wide ? root.fullHeight : 60

		// Clipper's mark, breathing while it records; open, a click on it stops. Folded, it sits in the middle.
		ClipperMark {
			id: dot
			visible: Clipper.recording
			x: root.wide ? 16 : (parent.width - width) / 2
			y: root.wide ? 10 : (parent.height - height) / 2
			size: 30
			color: root.tone
			breathing: Clipper.recording && !Clipper.paused && !stopHit.containsMouse
			scale: stopHit.containsMouse ? 1.12 : 1
			Behavior on scale { NumberAnimation { duration: Theme.ms(150) } }
			Behavior on color { ColorAnimation { duration: Theme.ms(300) } }
			MouseArea {
				id: stopHit
				anchors { fill: parent; margins: -6 }
				enabled: Clipper.pillOpen
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				onClicked: Clipper.stop("the red dot at the top")
			}
		}
		// The name, beside the dot
		Text {
			id: nameText
			visible: Clipper.recording
			opacity: root.wide ? 1 : 0
			Behavior on opacity { NumberAnimation { duration: Theme.ms(200) } }
			x: 56
			y: 13
			text: Clipper.recName
			color: Theme.text
			font { pixelSize: 14; weight: Font.DemiBold }
		}
		// Under it: how long, how big, and Discord's size
		Text {
			id: details
			visible: Clipper.recording
			opacity: root.wide ? 1 : 0
			Behavior on opacity { NumberAnimation { duration: Theme.ms(200) } }
			x: 56
			y: 36
			textFormat: Text.StyledText
			color: Theme.textDim
			font.pixelSize: 12
			text: {
				const t = Math.floor(Clipper.seconds), mm = Math.floor(t / 60), ss = String(t % 60).padStart(2, "0");
				const mb = (Clipper.size / 1e6).toFixed(Clipper.size < 1e7 ? 1 : 0);
				return (Clipper.paused ? "Paused · " : "") + `${mm}:${ss}  ·  <font color="${Theme.text}">${mb} MB</font>` + (Clipper.discord ? ` of ${Clipper.limitMB}` : "");
			}
		}
		// Not recording: the work after it, or a message
		Icon { visible: !Clipper.recording; x: 18; anchors.verticalCenter: parent.verticalCenter; name: Clipper.busy ? "spark" : "info"; size: 18 }
		Text {
			id: one
			visible: !Clipper.recording
			x: 48
			anchors.verticalCenter: parent.verticalCenter
			color: Theme.text
			font.pixelSize: 13
			text: Clipper.busy ? Clipper.busy + (Clipper.busyPart > 0 && Clipper.busyPart < 1 ? ` ${Math.round(Clipper.busyPart * 100)}%` : "…") : Clipper.message
		}
	}
}
