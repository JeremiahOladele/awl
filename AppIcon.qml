import Quickshell
import Quickshell.Widgets
import Quickshell.Wayland
import QtQuick

// One app. Click switches to it (again for its next window), or starts it if it isn't running.
Item {
	id: root
	required property string appId
	readonly property var entry: Apps.find(appId)
	readonly property var windows: ToplevelManager.toplevels.values.filter(w =>
		w.appId === appId || (entry !== null && Apps.find(w.appId) === entry))
	readonly property bool active: windows.some(w => w.activated)
	readonly property string image: Apps.iconOf(appId)
	property bool selected: false // just opened: pointed out for a moment

	width: parent?.width ?? 0
	height: width

	// What the plate beside the dock says about it
	function tell(): void {
		const n = windows.length;
		Ui.showApp(root, {
			title: entry?.name || Apps.nameOf(appId),
			detail: n === 0 ? "Not open" : n === 1 ? "Open" : `${n} windows`,
			windows: Array.from(windows)
		});
	}
	onWindowsChanged: if (touch.containsMouse) tell()
	Component.onDestruction: Ui.hideApp(root)

	function use(): void {
		if (windows.length > 0) Windows.focus(windows[(windows.findIndex(w => w.activated) + 1) % windows.length], true);
		else if (entry) Apps.launch(entry);
	}

	Rectangle {
		anchors.centerIn: parent
		width: 27 // inside the ring of dots
		height: 27
		radius: 13.5
		color: Qt.alpha(Theme.text, 0.2)
		border { width: 1.2; color: Qt.alpha(Theme.text, 0.5) }
		opacity: root.selected ? 1 : 0
		scale: root.selected ? 1 : 0.7
		Behavior on opacity { NumberAnimation { duration: Theme.ms(260) } }
		Behavior on scale { NumberAnimation { duration: Theme.ms(320); easing.type: Easing.OutBack } }
	}
	Item {
		anchors.fill: parent
		scale: touch.pressed ? 0.92 : touch.containsMouse ? 1.16 : 1
		Behavior on scale { NumberAnimation { duration: Theme.ms(140); easing.type: Easing.OutCubic } }

		IconImage {
			anchors.centerIn: parent
			implicitSize: 24
			source: root.image
			visible: root.image !== ""
		}
		// Apps without an icon show their first letter.
		Text {
			anchors.centerIn: parent
			visible: root.image === ""
			text: (root.entry?.name || Apps.nameOf(root.appId)).charAt(0).toUpperCase()
			color: Theme.text
			font { pixelSize: 16; weight: Font.DemiBold }
		}
	}

	// With two or more windows, one dot each, spread evenly around the icon: the one in use is
	// bright, the others grey. Pairs sit left and right, even counts start on the left, odd ones at the
	// top. A new one shows up faintly on top of the first, all of them turn to the new spacing, and
	// then it brightens.
	readonly property int count: windows.length > 1 ? windows.length : 0
	property int laid: count // the count they are spread for, a moment behind when one is added
	onCountChanged: {
		// Kept item by item, so the dots already there stay as they are and only move
		while (dotList.count < count) dotList.append({});
		while (dotList.count > count) dotList.remove(dotList.count - 1);
		if (count > laid && laid > 0) spread.restart();
		else {
			spread.stop();
			laid = count;
		}
	}
	Component.onCompleted: { for (let i = 0; i < count; i++) dotList.append({}); }
	ListModel { id: dotList }
	Timer { id: spread; interval: Theme.ms(70); onTriggered: root.laid = root.count }
	function start(n: int): real { return n % 2 ? -90 : 180; }
	Repeater {
		model: dotList
		Rectangle {
			id: dot
			required property int index
			readonly property bool placed: index < root.laid
			readonly property real goal: start(root.laid > 0 ? root.laid : root.count)
				+ index * 360 / Math.max(1, root.laid > 0 ? root.laid : root.count)
			function start(n: int): real { return root.start(n); }
			property real angle: goal
			Behavior on angle { RotationAnimation { direction: RotationAnimation.Shortest; duration: Theme.ms(240); easing.type: Easing.OutCubic } }
			property bool settled: false
			Component.onCompleted: settled = placed // there from the start: no fade
			onPlacedChanged: if (placed) settle.restart()
			Timer { id: settle; interval: Theme.ms(240); onTriggered: dot.settled = true } // once it has turned into place
			readonly property bool current: root.windows[index]?.activated ?? false
			readonly property real size: root.count > 12 ? 3 : 4
			width: size
			height: size
			radius: size / 2
			x: root.width / 2 + Math.cos(angle * Math.PI / 180) * 16 - size / 2
			y: root.height / 2 + Math.sin(angle * Math.PI / 180) * 16 - size / 2
			opacity: settled ? 1 : 0.25
			Behavior on opacity { NumberAnimation { duration: Theme.ms(160) } }
			color: current ? Theme.text : Qt.alpha(Theme.text, 0.28) // white on dark glass, dark on light
			Behavior on color { ColorAnimation { duration: Theme.ms(160) } }
		}
	}

	MouseArea {
		id: touch
		anchors.fill: parent
		hoverEnabled: true
		cursorShape: Qt.PointingHandCursor
		onClicked: root.use()
		onContainsMouseChanged: containsMouse ? root.tell() : Ui.hideApp(root)
	}
}
