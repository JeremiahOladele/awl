import QtQuick

// Mini system control under the dock's clock: what Settings.pill names (network, Bluetooth and
// battery unless changed in the side panel's System tab). Hovering one puts its state in `hint`,
// which the border shows as a name plate next to the dock. A click uses it: switches it, or opens
// its page in the side panel (`asked`). Scrolling changes volume and brightness. A right click
// opens the page where you choose what is here.
Rectangle {
	id: root
	signal asked(string what) // the side panel should open at this ("pill" = choosing what's here)

	property Item over: null // the hovered cell
	// { title, detail, y } of the hovered item, y being its centre in this pill; or null
	readonly property var hint: over && over.info
		? { title: over.info.title, detail: over.info.detail, y: cells.y + over.y + over.height / 2 } : null

	width: 40
	height: cells.height + 8
	radius: width / 2
	color: Qt.alpha(Theme.text, 0.07)
	border { width: 1; color: Qt.alpha(Theme.text, 0.10) }
	// by what it holds, not its height: hidden, its cells would count as hidden and it would stay so
	visible: Array.from(Settings.pill).some(id => SystemState.about(id) !== null)

	function use(what: string): void {
		switch (what) {
		case "volume": return SystemState.mute();
		case "airplane": return SystemState.setAirplane(!SystemState.airplane);
		case "mobile": return SystemState.setMobile(!(SystemState.radios?.cellularOn ?? false));
		case "awake": return Mode.setAwake(!Mode.awake);
		case "gaming": return Mode.toggleGaming();
		case "battery":
		case "brightness": return;
		default: root.asked(what);
		}
	}

	Column {
		id: cells
		anchors { left: parent.left; right: parent.right; margins: 3 }
		y: 4
		Repeater {
			model: Settings.pill
			Item {
				id: cell
				required property string modelData
				readonly property var info: SystemState.about(modelData)
				visible: info !== null
				width: cells.width
				height: info !== null ? 34 : 0
				Rectangle {
					anchors { fill: parent; margins: 1 }
					radius: height / 2
					color: cell.info?.on && cell.modelData !== "volume" ? Qt.alpha(Theme.slider, hit.containsMouse ? 0.5 : 0.36)
						: Qt.alpha(Theme.text, hit.containsMouse ? 0.16 : 0)
					Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
				}
				PillIcon { anchors.centerIn: parent; what: cell.modelData }
				MouseArea {
					id: hit
					anchors.fill: parent
					hoverEnabled: true
					acceptedButtons: Qt.LeftButton | Qt.RightButton
					cursorShape: ["battery", "brightness"].includes(cell.modelData) ? Qt.ArrowCursor : Qt.PointingHandCursor
					onContainsMouseChanged: {
						if (containsMouse) root.over = cell;
						else if (root.over === cell) root.over = null;
					}
					onClicked: mouse => mouse.button === Qt.RightButton ? root.asked("pill") : root.use(cell.modelData)
					property real turned: 0 // a touchpad's small steps add up to notches
					onWheel: wheel => {
						if (cell.modelData !== "volume" && cell.modelData !== "brightness") { wheel.accepted = false; return; }
						turned += wheel.angleDelta.y;
						const up = Math.trunc(turned / 120);
						if (up === 0) return;
						turned -= up * 120;
						if (cell.modelData === "volume") SystemState.stepVolume(up * 0.05);
						else SystemState.stepLight(up * 5);
					}
				}
				Component.onDestruction: if (root.over === cell) root.over = null
			}
		}
	}
}
