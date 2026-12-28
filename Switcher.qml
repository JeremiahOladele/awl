import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Widgets
import QtQuick
import QtQuick.Shapes

// Alt+Tab. Open windows wind inwards along a golden spiral, last used first and biggest. Tab walks
// along it, letting go of Alt switches, a click switches right away, scrolling zooms in and out.
// Opened over a split screen that has room (Splits.qml), the app picked joins that split instead.
PanelWindow {
	id: root
	property bool open: false
	property bool shown: false  // a quick Alt+Tab switches without showing anything
	property var list: []       // windows, frozen in order while open
	property int selected: 0
	property int offset: 0      // how many windows are zoomed past
	property var intoSplit: null // the split screen in front when it opened, with room: picks join it
	function addressOf(window: var): string {
		return window ? Splits.bare(Hyprland.toplevels.values.find(t => t.wayland === window)?.address ?? "") : "";
	}
	readonly property int depth: Theme.spiralDepth
	readonly property int more: Math.max(0, list.length - offset - depth)
	// Places to lay out: the windows in view, and one spare in the middle when there are more.
	readonly property int places: Math.min(list.length - offset, depth) + (more > 0 ? 1 : 0)

	function step(by: int): void {
		if (!open) {
			if (Windows.ordered.length === 0) return;
			const here = Hyprland.focusedMonitor?.name;
			screen = Quickshell.screens.find(s => s.name === here) ?? Quickshell.screens[0];
			list = Windows.ordered;
			offset = selected = 0;
			// the window in front; while Hyprland's list isn't in yet, the shown split holding its app
			const front = list[0], fa = addressOf(front);
			const sp = fa ? Splits.of(fa) : Splits.list.find(x => x.shown && x.apps.some(app => app.class === front?.appId)) ?? null;
			intoSplit = sp && sp.shown && sp.apps.length < Splits.most ? sp : null;
			// With the last used window minimized, the first Tab goes to it rather than past it.
			if (by > 0 && Windows.isMinimized(list[0])) selected = -1;
			open = true;
			reveal.restart();
		}
		selected = (selected + by + list.length) % list.length;
		if (selected < offset) offset = selected;
		else if (selected >= offset + depth) offset = selected - depth + 1;
	}

	function zoom(by: int): void {
		offset = Math.max(0, Math.min(list.length - 1, offset + by));
		selected = Math.max(offset, Math.min(offset + depth - 1, selected));
	}

	function choose(window: var): void {
		if (!open) return;
		const sp = intoSplit;
		cancel();
		if (!window) return;
		const a = addressOf(window);
		if (sp && a && !sp.apps.some(app => Splits.bare(app.address) === a)) {
			// back from minimized first: a minimized window can't join
			Quickshell.execDetached(["hyprctl", "eval", `local w = hl.get_window("address:0x${a}")
				if w and w.workspace.name:find("special:minimized", 1, true) then
					hl.dispatch(hl.dsp.window.move({ workspace = hl.get_active_workspace().id, follow = false, window = "address:0x${a}" }))
				end
				awl_split(${sp.id}, "0x${a}")`]);
			return;
		}
		Windows.focus(window, false);
	}

	function cancel(): void {
		open = shown = false;
		intoSplit = null;
		reveal.stop();
	}

	Timer { id: reveal; interval: 110; onTriggered: root.shown = true }

	// A window that closes meanwhile drops out.
	Connections {
		target: ToplevelManager.toplevels
		enabled: root.open
		function onValuesChanged() {
			const open = Array.from(ToplevelManager.toplevels.values);
			root.list = root.list.filter(w => open.includes(w));
			if (root.list.length === 0) return root.cancel();
			root.selected = Math.min(root.selected, root.list.length - 1);
			root.offset = Math.min(root.offset, root.selected);
		}
	}

	visible: shown || view.opacity > 0
	color: "transparent"
	anchors { top: true; bottom: true; left: true; right: true }
	exclusionMode: ExclusionMode.Ignore
	WlrLayershell.layer: WlrLayer.Overlay
	WlrLayershell.namespace: "awl-switch"
	mask: open ? null : nothing
	Region { id: nothing }

	Scaled {
	Rectangle {
		id: view
		// The space inside the border
		anchors {
			fill: parent
			leftMargin: Theme.sides.l; topMargin: Theme.sides.t; rightMargin: Theme.sides.r; bottomMargin: Theme.sides.b
		}
		radius: Theme.radius
		color: Qt.alpha(Theme.deep, 0.78)
		opacity: root.shown ? 1 : 0
		scale: root.shown ? 1 : 0.97
		Behavior on opacity { NumberAnimation { duration: Theme.ms(170) } }
		Behavior on scale { NumberAnimation { duration: Theme.ms(260); easing.type: Easing.OutCubic } }

		WheelHandler {
			property real turned: 0
			acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad // a touchpad's small steps add up to notches
			onWheel: event => {
				turned += event.angleDelta.y;
				const notches = Math.trunc(turned / 120);
				if (notches === 0) return;
				turned -= notches * 120;
				root.zoom(notches);
			}
		}

		Item {
			id: spiral
			anchors { fill: parent; margins: 12 }

			// Place n of the spiral. Each takes the golden share of what is left, turning left, top,
			// right, bottom; the last one takes all of it.
			function place(n: int): rect {
				let x = 0, y = 0, w = width, h = height;
				for (let i = 0; i < n && i < root.places - 1; i++) {
					const side = i % 4, a = (side % 2 ? h : w) * 0.618034;
					if (side % 2) h -= a; else w -= a;
					if (side === 0) x += a;
					if (side === 1) y += a;
				}
				if (n >= root.places - 1) return Qt.rect(x, y, w, h);
				const side = n % 4, tw = side % 2 ? w : w * 0.618034, th = side % 2 ? h * 0.618034 : h;
				return Qt.rect(side === 2 ? x + w - tw : x, side === 3 ? y + h - th : y, tw, th);
			}

			Repeater {
				model: ScriptModel { values: root.list }
				Item {
					id: tile
					required property var modelData
					readonly property int at: root.list.indexOf(modelData)
					readonly property int slot: at - root.offset
					readonly property bool seen: slot >= 0 && slot < root.depth
					readonly property bool current: at === root.selected
					readonly property rect spot: {
						if (slot >= 0) return spiral.place(slot);
						// Zoomed past: grows out of the picture
						return Qt.rect(-spiral.width * 0.7, -spiral.height * 0.2, spiral.width * 0.9, spiral.height * 1.4);
					}
					readonly property var entry: Apps.find(modelData.appId)
					x: spot.x + 5
					y: spot.y + 5
					width: Math.max(1, spot.width - 10)
					height: Math.max(1, spot.height - 10)
					opacity: seen ? 1 : 0
					visible: opacity > 0
					z: current ? 1 : 0

					component Glide: NumberAnimation { duration: Theme.ms(340); easing.type: Easing.OutCubic }
					Behavior on x { enabled: root.shown; Glide {} }
					Behavior on y { enabled: root.shown; Glide {} }
					Behavior on width { enabled: root.shown; Glide {} }
					Behavior on height { enabled: root.shown; Glide {} }
					Behavior on opacity { enabled: root.shown; Glide {} }

					ClippingRectangle {
						id: pane
						anchors.fill: parent
						radius: Math.min(18, width / 5, height / 5)
						color: Qt.alpha(Theme.base, 0.9)

						IconImage {
							anchors.centerIn: parent
							visible: !picture.hasContent
							implicitSize: Math.min(64, pane.width * 0.5, pane.height * 0.5)
							source: Apps.iconOf(tile.modelData.appId)
						}
						ScreencopyView {
							id: picture
							// Covers the whole tile, cropping what sticks out
							readonly property real grow: hasContent ? Math.max(pane.width / sourceSize.width, pane.height / sourceSize.height) : 0
							anchors.centerIn: parent
							width: sourceSize.width * grow
							height: sourceSize.height * grow
							captureSource: root.visible && tile.seen && !retry.running ? tile.modelData : null
							live: tile.slot < 3
							// A capture can fail while its window is still settling.
							onStopped: if (!hasContent) retry.start()
							Timer { id: retry; interval: 120 }
						}

						Rectangle {
							visible: pane.width > 90 && pane.height > 70
							anchors { left: parent.left; bottom: parent.bottom; margins: 10 }
							width: Math.min(name.implicitWidth + 46, parent.width - 20)
							height: 32
							radius: 16
							color: Qt.alpha(Theme.deep, 0.82)
							IconImage {
								id: badge
								anchors { left: parent.left; leftMargin: 9; verticalCenter: parent.verticalCenter }
								implicitSize: 18
								source: Apps.iconOf(tile.modelData.appId)
							}
							Text {
								id: name
								anchors { left: badge.right; leftMargin: 8; right: parent.right; rightMargin: 11; verticalCenter: parent.verticalCenter }
								text: tile.modelData.title || tile.entry?.name || tile.modelData.appId
								textFormat: Text.PlainText
								elide: Text.ElideRight
								color: Theme.text
								font.pixelSize: 13
							}
						}
					}
					Rectangle {
						anchors.fill: parent
						radius: pane.radius
						color: "transparent"
						border {
							width: tile.current ? 3 : 1
							color: tile.current ? Theme.text : Qt.alpha(Theme.text, press.containsMouse ? 0.6 : 0.2)
						}
					}
					MouseArea {
						id: press
						anchors.fill: parent
						enabled: tile.seen
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onClicked: root.choose(tile.modelData)
					}
				}
			}

			// The spiral itself: a quarter turn through each place
			Shape {
				anchors.fill: parent
				preferredRendererType: Shape.CurveRenderer
				z: 2
				ShapePath {
					strokeColor: Qt.alpha(Theme.text, 0.3)
					strokeWidth: 1.5
					fillColor: "transparent"
					capStyle: ShapePath.RoundCap
					PathSvg {
						path: {
							let d = "";
							for (let i = 0; i < root.places; i++) {
								const r = spiral.place(i), side = i % 4;
								if (i === 0) d = `M${r.x} ${r.y + r.height}`;
								d += ` A${r.width} ${r.height} 0 0 1 ${side < 2 ? r.x + r.width : r.x} ${side === 1 || side === 2 ? r.y + r.height : r.y}`;
							}
							return d;
						}
					}
				}
			}

			Text {
				readonly property rect spot: spiral.place(root.depth)
				visible: root.more > 0
				x: spot.x
				y: spot.y
				width: spot.width
				height: spot.height
				horizontalAlignment: Text.AlignHCenter
				verticalAlignment: Text.AlignVCenter
				text: "+" + root.more
				color: Theme.text
				font { pixelSize: 14; weight: Font.DemiBold }
			}
		}
		// Over a split screen: say what a pick does
		Rectangle {
			visible: root.intoSplit !== null
			anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 18 }
			width: hint.implicitWidth + 32
			height: 34
			radius: 17
			color: Qt.alpha(Theme.deep, 0.92)
			border { width: 1; color: Theme.cardEdge }
			Row {
				id: hint
				anchors.centerIn: parent
				spacing: 8
				Icon { anchors.verticalCenter: parent.verticalCenter; name: "split"; size: 16 }
				Text {
					anchors.verticalCenter: parent.verticalCenter
					text: "The app you pick joins this split screen"
					color: Theme.text
					font.pixelSize: 13
				}
			}
		}
	}
	}
}
