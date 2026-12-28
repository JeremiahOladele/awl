import Quickshell
import QtQuick

// Clipper's bar: Print brings it down out of the top border, on a picture of a box, already
// drawing (ClipperPick, under it). Picture or video; the whole screen, a box or a window; how sharp;
// sound; Capture for the whole screen. "Last 30 s" saves what just happened.
// `glass` is the shape the border grows to hold it.
Item {
	id: root
	required property string screenName
	readonly property bool open: Clipper.screen === screenName
	property bool choosing: false // the qualities are showing below the bar
	onOpenChanged: { choosing = false; if (open) keys.forceActiveFocus(); }

	property real reach: open ? 1 : 0
	Behavior on reach { NumberAnimation { duration: Theme.ms(380); easing.type: root.open ? Easing.OutQuint : Easing.InOutCubic } }
	readonly property rect glass: reach <= 0 ? Qt.rect(0, 0, 0, 0) : Qt.rect(x, -Theme.rounding * 2, width, Theme.rounding * 2 + y + height)
	readonly property Region region: Region { item: root.reach > 0 ? root : null }

	property real full: 72 + (choosing ? picks.height + 14 : 0)
	Behavior on full { NumberAnimation { duration: Theme.ms(260); easing.type: Easing.OutCubic } }
	width: Math.min(row.width + 36, parent.width - Theme.dock - 80)
	height: full * reach
	x: Math.round((parent.width + Theme.sides.l - Theme.sides.r - width) / 2)
	y: Theme.border
	clip: true
	visible: reach > 0

	Rectangle { anchors.fill: parent; bottomLeftRadius: Theme.rounding; bottomRightRadius: Theme.rounding; color: Theme.shade }
	MouseArea { anchors.fill: parent }

	Item {
		id: keys
		Keys.onEscapePressed: root.choosing ? root.choosing = false : Clipper.close()
		Keys.onReturnPressed: if (Clipper.area === "screen") Clipper.capture()
		Keys.onEnterPressed: if (Clipper.area === "screen") Clipper.capture()
	}

	// One choice of a few: [ Picture | Video ]
	component Choice: Rectangle {
		id: choice
		property var items: [] // [key, label, icon]
		property string value
		signal picked(key: string)
		width: inner.width + 6
		height: 40
		radius: 20
		color: Qt.alpha(Theme.text, 0.08)
		Row {
			id: inner
			x: 3
			anchors.verticalCenter: parent.verticalCenter
			Repeater {
				model: choice.items
				Rectangle {
					required property var modelData
					readonly property bool on: choice.value === modelData[0]
					width: label.width + 44
					height: 34
					radius: 17
					color: on ? Theme.slider : Qt.alpha(Theme.text, hit.containsMouse ? 0.08 : 0)
					Behavior on color { ColorAnimation { duration: Theme.ms(140) } }
					Icon { x: 13; anchors.verticalCenter: parent.verticalCenter; name: modelData[2]; size: 16; color: parent.on ? Theme.ink : Theme.text }
					Text { id: label; x: 34; anchors.verticalCenter: parent.verticalCenter; text: modelData[1]; color: parent.on ? Theme.ink : Theme.text; font { pixelSize: 13; weight: parent.on ? Font.DemiBold : Font.Normal } }
					MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: choice.picked(modelData[0]) }
				}
			}
		}
	}
	component Round: Rectangle { // a round icon button that can be on or off
		id: round
		property string icon
		property bool on: false
		property string tip
		signal clicked
		width: 40; height: 40; radius: 20
		color: on ? Qt.alpha(Theme.slider, roundHit.containsMouse ? 0.45 : 0.32) : Qt.alpha(Theme.text, roundHit.containsMouse ? 0.14 : 0.08)
		Icon { anchors.centerIn: parent; name: round.icon; size: 18 }
		MouseArea { id: roundHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: round.clicked() }
		Tip { // what it is, below it (drawn over everything, so the border doesn't cut it off)
			visible: roundHit.containsMouse && round.visible && round.tip !== ""
			text: round.tip
			y: round.height + 8
			x: (round.width - implicitWidth) / 2
		}
	}
	component Gap: Rectangle { width: 1; height: 26; anchors.verticalCenter: parent.verticalCenter; color: Qt.alpha(Theme.text, 0.14) }

	Item {
		id: body
		anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
		height: root.full

		Row {
			id: row
			x: 18
			y: 16
			spacing: 10
			Choice {
				items: [["picture", "Picture", "picture"], ["video", "Video", "video"]]
				value: Clipper.kind
				onPicked: key => Clipper.kind = key
			}
			Gap {}
			Choice {
				items: [["screen", "Screen", "screen"], ["box", "Box", "boxpick"], ["window", "Window", "window"]]
				value: Clipper.area
				onPicked: key => Clipper.area = key
			}
			// Video only: how sharp, and which sound
			Gap { visible: Clipper.kind === "video" }
			Rectangle {
				visible: Clipper.kind === "video"
				width: qText.width + 46
				height: 40
				radius: 20
				color: Qt.alpha(Theme.text, qHit.containsMouse || root.choosing ? 0.16 : 0.08)
				Text {
					id: qText
					x: 16
					anchors.verticalCenter: parent.verticalCenter
					text: ClipSettings.qualityName(ClipSettings.get("quality"), Clipper.screenHeight)
					color: Theme.text
					font { pixelSize: 13; weight: Font.DemiBold }
				}
				Icon { anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter } name: root.choosing ? "up" : "down"; size: 14; color: Theme.textDim }
				MouseArea { id: qHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.choosing = !root.choosing }
			}
			Round {
				visible: Clipper.kind === "video"
				icon: ClipSettings.get("sound") ? "sound" : "soundoff"
				on: ClipSettings.get("sound")
				tip: ClipSettings.get("sound") ? "Recording the computer's sound" : "Not recording the computer's sound"
				onClicked: ClipSettings.set("sound", !ClipSettings.get("sound"))
			}
			Round {
				visible: Clipper.kind === "video"
				icon: ClipSettings.get("mic") ? "mic" : "micoff"
				on: ClipSettings.get("mic")
				tip: ClipSettings.get("mic") ? "Recording your microphone" : "Not recording your microphone"
				onClicked: ClipSettings.set("mic", !ClipSettings.get("mic"))
			}
			Gap {}
			// Box and Window are taken as soon as they're picked; Screen has a button
			Text {
				visible: Clipper.area !== "screen"
				anchors.verticalCenter: parent.verticalCenter
				leftPadding: 4
				rightPadding: 4
				text: Clipper.area === "box" ? "Drag a box on the screen" : "Click a window"
				color: Theme.textDim
				font.pixelSize: 13
			}
			Rectangle {
				visible: Clipper.area === "screen"
				width: capText.width + 58
				height: 40
				radius: 20
				color: Clipper.kind === "video" ? Qt.lighter("#e5484d", capHit.containsMouse ? 1.12 : 1) : Qt.lighter(Theme.slider, capHit.containsMouse ? 1.1 : 1)
				Rectangle {
					visible: Clipper.kind !== "video"
					x: 16
					anchors.verticalCenter: parent.verticalCenter
					width: 14; height: 14; radius: 7
					color: "transparent"
					border { width: 2; color: Theme.ink }
				}
				Icon {
					visible: Clipper.kind === "video"
					x: 12
					anchors.verticalCenter: parent.verticalCenter
					name: "record"
					size: 22
					stroke: 2
					color: "#ffffff"
				}
				Text {
					id: capText
					x: 40
					anchors.verticalCenter: parent.verticalCenter
					text: Clipper.kind === "video" ? "Record" : "Capture"
					color: Clipper.kind === "video" ? "#ffffff" : Theme.ink
					font { pixelSize: 14; weight: Font.Bold }
				}
				MouseArea { id: capHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Clipper.capture() }
			}
			// What just happened
			Rectangle {
				width: lastText.width + 50
				height: 40
				radius: 20
				opacity: Clipper.replayOn ? 1 : 0.55
				color: Qt.alpha(Theme.text, lastHit.containsMouse ? 0.16 : 0.08)
				Icon { x: 14; anchors.verticalCenter: parent.verticalCenter; name: "rewind"; size: 17 }
				Text { id: lastText; x: 38; anchors.verticalCenter: parent.verticalCenter; text: "Last " + ClipSettings.get("replaySeconds") + " s"; color: Theme.text; font.pixelSize: 13 }
				MouseArea {
					id: lastHit
					anchors.fill: parent
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onClicked: Clipper.replayOn ? Clipper.clip() : Clipper.say("Keeping the last seconds is off: turn it on in Clipper's settings.")
				}
			}
			Round {
				icon: "gear"
				tip: "Clipper's settings"
				onClicked: {
					Clipper.close();
					Quickshell.execDetached({ command: ["qs", "-p", Quickshell.shellPath("Config.qml")], environment: { AWL_CONFIG_TAB: "clipper" } });
				}
			}
			Round { icon: "close"; tip: "Close (Esc)"; onClicked: Clipper.close() }
		}

		// How sharp: every height up to the screen's, Discord, and your own presets
		Flow {
			id: picks
			x: 18
			y: row.y + row.height + 14
			width: row.width
			spacing: 8
			opacity: root.choosing ? 1 : 0
			Behavior on opacity { NumberAnimation { duration: Theme.ms(180) } }
			Repeater {
				model: ClipSettings.qualities(Clipper.screenHeight)
				Rectangle {
					required property var modelData
					readonly property bool on: ClipSettings.get("quality") === modelData.key
					width: Math.max(64, pickCol.width + 26)
					height: modelData.about ? 46 : 34
					radius: 12
					color: on ? Theme.slider : Qt.alpha(Theme.text, pickHit.containsMouse ? 0.14 : 0.07)
					Column {
						id: pickCol
						anchors.centerIn: parent
						Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.name; color: parent.parent.on ? Theme.ink : Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
						Text { visible: modelData.about !== ""; anchors.horizontalCenter: parent.horizontalCenter; text: modelData.about; color: parent.parent.on ? Theme.ink : Theme.textDim; font.pixelSize: 10 }
					}
					MouseArea { id: pickHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { ClipSettings.set("quality", modelData.key); root.choosing = false; } }
				}
			}
		}
	}
}
