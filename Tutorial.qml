import Quickshell
import Quickshell.Wayland
import QtQuick

// The tour (Tutor.qml), on the first screen: a card beside what it's about, and a pulsing ring at
// the edge to go to. Laid out over the whole screen in awl's own units, like Frame.qml's canvas, so
// it sits beside the real start menu, side panel and the rest (Tutor.rects) at any size awl is
// shown at. Only the card takes the cursor: everything else, the ring included, lets it through.
PanelWindow {
	id: root
	visible: Tutor.on
	screen: Quickshell.screens[0] ?? null
	color: "transparent"
	WlrLayershell.layer: WlrLayer.Overlay
	WlrLayershell.namespace: "awl-tutorial"
	WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
	exclusionMode: ExclusionMode.Ignore
	anchors { left: true; right: true; top: true; bottom: true }
	mask: Region { item: box }

	readonly property var step: Tutor.current
	readonly property string where: step?.where ?? "c"
	readonly property string spot: step?.spot ?? ""
	// the thing the step names to click, where it is now (Frame's units), once its panel is open
	property rect markRect: Qt.rect(0, 0, 0, 0)
	function findMark(): void {
		const s = root.step, find = s?.mark ? Tutor.finders[s.mark] : null;
		const it = find && (!s.markWhen || s.markWhen()) ? find() : null;
		if (!it || !it.visible || it.width <= 0 || !Tutor.frameCanvas) { markRect = Qt.rect(0, 0, 0, 0); return; }
		const p = it.mapToItem(Tutor.frameCanvas, 0, 0);
		markRect = Qt.rect(p.x, p.y, it.width, it.height);
	}
	Timer { interval: 120; repeat: true; running: Tutor.on; triggeredOnStart: true; onTriggered: root.findMark() }

	Scaled {
		id: canvas
		readonly property real gap: 28
		function has(r: var): bool { return r !== undefined && r !== null && r.width > 0 && r.height > 0; }
		// where the card goes, beside what the step is about, kept on the screen
		readonly property point at: {
			const r = Tutor.rects, W = width, H = height, w = box.width, h = box.height, g = gap;
			const side = Theme.sides;
			const leftOf = has(r.plate) ? r.plate.x + r.plate.width : side.l;
			let x = (W - w) / 2, y = (H - h) / 2;
			if (root.where === "b") {
				if (has(r.menu)) {
					x = r.menu.x + r.menu.width + g;
					if (x + w > W - side.r - g) x = r.menu.x - w - g;
					y = r.menu.y + r.menu.height - h;
				} else y = H - side.b - h - 110;
			} else if (root.where === "l") {
				x = leftOf + g;
				y = side.t + 70;
			} else if (root.where === "lb") {
				x = leftOf + g;
				y = H - side.b - h - 50;
			} else if (root.where === "r") {
				let right = W - side.r - 90;
				if (has(r.controls)) right = Math.min(right, r.controls.x);
				if (has(r.side)) right = Math.min(right, r.side.x);
				x = right - w - g;
			} else if (root.where === "t") {
				y = has(r.dash) ? r.dash.y + r.dash.height + g : side.t + 130;
			} else if (root.where === "br") {
				x = has(r.status) ? r.status.x - w - g : W - side.r - w - 100;
				y = H - side.b - h - (has(r.status) ? g : 70);
			}
			return Qt.point(Math.max(side.l + g, Math.min(W - side.r - w - g, x)),
				Math.max(side.t + g, Math.min(H - side.b - h - g, y)));
		}
		// the ring: on the edge (or the dock) to go to
		readonly property point ringAt: {
			const W = width, H = height, side = Theme.sides, m = root.markRect;
			if (m.width > 0) return Qt.point(m.x + m.width / 2, m.y + m.height / 2);
			return root.spot === "b" ? Qt.point(W / 2, H - side.b / 2)
				: root.spot === "t" ? Qt.point(W / 2, side.t / 2)
				: root.spot === "r" ? Qt.point(W - side.r / 2, H / 2)
				: root.spot === "l" ? Qt.point(side.l / 2, side.t + 60)
				: root.spot === "lb" ? Qt.point(side.l / 2, H - side.b - 110)
				: root.spot === "br" ? Qt.point(W - 22, H - 22)
				: root.spot === "rt" ? Qt.point(W - 16, side.t + 76 / Theme.scale + 14)
				: Qt.point(-100, -100);
		}

		Item {
			id: ring
			visible: (root.spot !== "" || root.markRect.width > 0) && !Tutor.doneNow
			x: canvas.ringAt.x - width / 2
			y: canvas.ringAt.y - height / 2
			width: 44; height: 44
			Repeater {
				model: 2
				Rectangle {
					required property int index
					anchors.centerIn: parent
					width: parent.width; height: width
					radius: width / 2
					color: "transparent"
					border { width: 3; color: Theme.slider }
					SequentialAnimation on scale {
						running: ring.visible
						loops: Animation.Infinite
						PauseAnimation { duration: index * 600 }
						NumberAnimation { from: 0.5; to: 2.2; duration: 1200; easing.type: Easing.OutCubic }
					}
					SequentialAnimation on opacity {
						running: ring.visible
						loops: Animation.Infinite
						PauseAnimation { duration: index * 600 }
						NumberAnimation { from: 1; to: 0; duration: 1200; easing.type: Easing.OutCubic }
					}
				}
			}
		}

		Rectangle {
			id: box
			x: canvas.at.x
			y: canvas.at.y
			Behavior on x { NumberAnimation { duration: Theme.ms(260); easing.type: Easing.OutCubic } }
			Behavior on y { NumberAnimation { duration: Theme.ms(260); easing.type: Easing.OutCubic } }
			width: 380
			height: inner.implicitHeight + 40
			radius: 24
			color: Theme.shade
			border { width: 1; color: Qt.alpha(Theme.text, 0.16) }

			Column {
				id: inner
				x: 22; y: 20
				width: parent.width - 44
				spacing: 12
				Row {
					width: parent.width
					Text {
						width: parent.width - skip.width
						text: Tutor.step === 0 ? "Tour of awl" : "Step " + Tutor.step + " of " + (Tutor.steps.length - 2)
						color: Theme.textDim
						font.pixelSize: 12
					}
					Text {
						id: skip
						visible: Tutor.step < Tutor.steps.length - 1
						text: "Leave the tour"
						color: skipHit.containsMouse ? Theme.text : Theme.textDim
						font { pixelSize: 12; underline: skipHit.containsMouse }
						MouseArea { id: skipHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Tutor.stop() }
					}
				}
				Text {
					width: parent.width
					wrapMode: Text.Wrap
					text: root.step?.title ?? ""
					color: Theme.text
					font { pixelSize: 20; weight: Font.DemiBold }
				}
				Text {
					width: parent.width
					wrapMode: Text.Wrap
					text: root.step?.text ?? ""
					color: Theme.text
					font.pixelSize: 14
					lineHeight: 1.15
				}
				// a step you do: it says it saw it, then moves on
				Row {
					visible: Tutor.waits
					spacing: 8
					Rectangle {
						width: 10; height: 10; radius: 5
						anchors.verticalCenter: parent.verticalCenter
						color: Tutor.doneNow ? Theme.good : Theme.slider
						SequentialAnimation on opacity {
							running: Tutor.on && Tutor.waits && !Tutor.doneNow
							loops: Animation.Infinite
							NumberAnimation { to: 0.3; duration: 700 }
							NumberAnimation { to: 1; duration: 700 }
						}
					}
					Text {
						text: Tutor.doneNow ? "Done!" : "Waiting for you to do it…"
						color: Tutor.doneNow ? Theme.good : Theme.textDim
						font.pixelSize: 12
					}
				}
				Row {
					spacing: 8
					PillButton {
						visible: Tutor.step > 0 && Tutor.step < Tutor.steps.length - 1
						height: 34
						text: "Back"
						onClicked: Tutor.back()
					}
					PillButton {
						height: 34
						strong: !Tutor.waits
						icon: Tutor.step === Tutor.steps.length - 1 ? "check" : ""
						text: Tutor.waits ? "Skip this step" : (root.step?.next ?? "Next")
						onClicked: Tutor.next("pressed “" + text + "”")
					}
					// for people who have used awl before: the whole tour, not one step
					PillButton {
						visible: Tutor.step === 0
						height: 34
						text: "Skip the tour"
						onClicked: Tutor.stop()
					}
				}
			}
		}
	}
}
