import Quickshell
import QtQuick

// The look of awl's native apps (terminal, Settings, Config, installer) and its small tool windows:
// one glass box, the name centred at the top, and two small buttons. Native apps stay inside the
// border at one size (awlNative in hyprland.lua); built-in apps use AppWindow.qml instead.
Scaled {
	id: root
	property string title
	property bool solid: false // one plain color instead of glass, for tool windows full of content
	property bool canSplit: false // a native app: it can join split screen (its button opens the picker)
	property bool movable: false // a floating tool window: dragging its top strip moves it
	default property alias content: inner.data
	readonly property alias body: inner
	signal done

	// Keeps running out of sight until the dock or Alt+Tab brings it back.
	function minimize(): void {
		Quickshell.execDetached(["hyprctl", "eval", `for _, window in ipairs(hl.get_windows()) do
			if window.pid == ${Quickshell.processId} then
				hl.dispatch(hl.dsp.window.move({ workspace = "special:minimized-" .. window.address, follow = false, window = "address:" .. window.address }))
			end
		end`]);
	}

	function move(): void { if (root.Window.window) root.Window.window.startSystemMove(); }
	function splitPick(): void {
		Quickshell.execDetached(["hyprctl", "eval", `awl_split_pick_pid(${Quickshell.processId})`]);
	}

	Rectangle {
		anchors.fill: parent
		visible: root.solid
		radius: 22
		color: AppLook.base
	}
	Glass {
		visible: !root.solid
		anchors.fill: parent
		tint: Qt.alpha(Theme.tint, 1 - (1 - Theme.tint.a) * (Theme.liquid ? 0.7 : 0.56)) // a bit denser, there is text on it
		boxes: [Qt.rect(0.5, 0.5, root.width - 1, root.height - 1)]
	}
	Item { // the top strip, to drag the window by (the buttons are above it)
		visible: root.movable
		anchors { left: parent.left; right: parent.right; top: parent.top }
		height: root.title ? heading.y + heading.height + 10 : 40
		DragHandler { target: null; onActiveChanged: if (active) root.move() }
		HoverHandler { cursorShape: Qt.SizeAllCursor }
	}
	Text {
		id: heading
		anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 14 }
		text: root.title
		color: Theme.text
		font { pixelSize: 15; weight: Font.DemiBold }
	}
	component Corner: Rectangle {
		id: corner
		property alias icon: drawn.name
		property string tip
		signal clicked
		width: 28
		height: 28
		radius: 14
		color: Qt.alpha(Theme.text, over.pressed ? 0.28 : over.containsMouse ? 0.16 : 0)
		Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
		Icon { id: drawn; anchors.centerIn: parent; size: 16 }
		MouseArea {
			id: over
			anchors.fill: parent
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			onClicked: corner.clicked()
		}
		Tip { visible: corner.tip !== "" && over.containsMouse; text: corner.tip }
	}
	Row {
		z: 10
		anchors { right: parent.right; rightMargin: 14; top: parent.top; topMargin: root.title ? heading.y + heading.height / 2 - 14 : 16 }
		spacing: 4
		Corner { icon: "minimize"; onClicked: root.minimize() }
		Corner { icon: "split"; visible: root.canSplit; tip: "Split screen"; onClicked: root.splitPick() }
		Corner { icon: "close"; onClicked: root.done() }
	}
	Item {
		id: inner
		anchors { fill: parent; topMargin: root.title ? heading.y + heading.height : 0 }
	}
}
