import Quickshell
import QtQuick

// The frame of awl's built-in apps (Files Plus, Notes; Flare draws the same in flare/Fl.qml): one
// solid surface, no glass and no title bar. The window buttons sit at the top right; the app's own
// top strip (`bar`, such as its tabs) goes left of them, moves the window when dragged and covers
// the screen on a double-click. Dragging an edge or a corner resizes the window.
//
// awl has three kinds of apps (awlNative and awlBuiltIn in hyprland.lua): native ones are glass and
// stay inside the border at one size (AwlWindow.qml); built-in ones use this and are moved, resized,
// minimized and made full screen like any app; every other app comes with its own title bar.
Scaled {
	id: root
	property string title // in the middle of the strip, when there is one and the app puts nothing in it
	property real barHeight: 0 // the top strip; 0 = none, the app has its own (drag it with move())
	property alias bar: barSlot.data
	default property alias content: inner.data
	readonly property alias body: inner
	readonly property real buttonsWidth: buttons.width + 24 // what the window buttons take at the top right
	signal done

	// Keeps running out of sight until the dock or Alt+Tab brings it back.
	function minimize(): void {
		Quickshell.execDetached(["hyprctl", "eval", `for _, window in ipairs(hl.get_windows()) do
			if window.pid == ${Quickshell.processId} then
				hl.dispatch(hl.dsp.window.move({ workspace = "special:minimized-" .. window.address, follow = false, window = "address:" .. window.address }))
			end
		end`]);
	}
	// Cover the screen, or back to the size it had (awl_maximize in hyprland.lua)
	function toggleFull(): void {
		Quickshell.execDetached(["hyprctl", "eval", `awl_maximize_pid(${Quickshell.processId})`]);
	}
	// The maximize button held: the split screen picker, for this window (SplitPicker.qml)
	function splitPick(): void {
		Quickshell.execDetached(["hyprctl", "eval", `awl_split_pick_pid(${Quickshell.processId})`]);
	}
	function move(): void { if (root.Window.window) root.Window.window.startSystemMove(); }
	function resize(edges: int): void { if (root.Window.window) root.Window.window.startSystemResize(edges); }

	Rectangle {
		anchors.fill: parent
		radius: 22
		color: AppLook.base
		border { width: 1; color: AppLook.edge }
	}

	// The strip: dragged, it moves the window; double-clicked, full screen
	Item {
		id: strip
		visible: root.barHeight > 0
		anchors { left: parent.left; right: parent.right; top: parent.top }
		height: root.barHeight
		DragHandler { target: null; onActiveChanged: if (active) root.move() }
		TapHandler { onDoubleTapped: root.toggleFull() }
	}
	Text {
		visible: root.barHeight > 0 && root.title !== "" && barSlot.children.length === 0
		anchors.centerIn: strip
		text: root.title
		color: Theme.text
		font { pixelSize: 15; weight: Font.DemiBold }
	}
	Item {
		id: barSlot
		anchors { left: parent.left; leftMargin: 10; right: buttons.left; rightMargin: 10; top: parent.top }
		height: root.barHeight
	}

	component Corner: Rectangle {
		id: corner
		property alias icon: drawn.name
		property string tip
		property bool holdable: false
		signal clicked
		signal held
		width: 30
		height: 30
		radius: 15
		color: Qt.alpha(icon === "close" && over.containsMouse ? Theme.danger : Theme.text, over.pressed ? 0.28 : over.containsMouse ? 0.16 : 0)
		Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
		Icon { id: drawn; anchors.centerIn: parent; size: 16 }
		// held: a ring fills while it is held
		Rectangle {
			anchors.fill: parent
			visible: corner.holdable
			radius: width / 2
			color: "transparent"
			border { width: 2; color: Theme.slider }
			opacity: over.pressed ? 0.9 : 0
			scale: over.pressed ? 1 : 0.4
			Behavior on scale { NumberAnimation { duration: over.pressed ? 450 : 120 } }
			Behavior on opacity { NumberAnimation { duration: 120 } }
		}
		MouseArea {
			id: over
			anchors.fill: parent
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			pressAndHoldInterval: 450
			onClicked: corner.clicked()
			onPressAndHold: m => { if (corner.holdable) corner.held(); else m.accepted = false; }
		}
		Tip { visible: corner.tip !== "" && over.containsMouse; text: corner.tip }
	}
	Row {
		id: buttons
		z: 10
		anchors { right: parent.right; rightMargin: 14; top: parent.top; topMargin: root.barHeight > 0 ? (root.barHeight - 30) / 2 : 16 }
		spacing: 4
		Corner { icon: "minimize"; onClicked: root.minimize() }
		Corner { icon: "expand"; tip: "Cover the screen, or back · hold for split screen"; holdable: true; onClicked: root.toggleFull(); onHeld: root.splitPick() }
		Corner { icon: "close"; onClicked: root.done() }
	}

	Item {
		id: inner
		anchors { fill: parent; topMargin: root.barHeight }
	}

	// The edges and corners resize the window
	component Edge: MouseArea {
		required property int edges
		z: 20
		hoverEnabled: true
		acceptedButtons: Qt.LeftButton
		cursorShape: edges === (Qt.LeftEdge | Qt.TopEdge) || edges === (Qt.RightEdge | Qt.BottomEdge) ? Qt.SizeFDiagCursor
			: edges === (Qt.RightEdge | Qt.TopEdge) || edges === (Qt.LeftEdge | Qt.BottomEdge) ? Qt.SizeBDiagCursor
			: edges === Qt.LeftEdge || edges === Qt.RightEdge ? Qt.SizeHorCursor : Qt.SizeVerCursor
		onPressed: root.resize(edges)
	}
	readonly property real grip: 7
	readonly property real cornerGrip: 18
	Edge { edges: Qt.LeftEdge; anchors { left: parent.left; top: parent.top; bottom: parent.bottom; topMargin: root.cornerGrip; bottomMargin: root.cornerGrip } width: root.grip }
	Edge { edges: Qt.RightEdge; anchors { right: parent.right; top: parent.top; bottom: parent.bottom; topMargin: root.cornerGrip; bottomMargin: root.cornerGrip } width: root.grip }
	Edge { edges: Qt.TopEdge; anchors { top: parent.top; left: parent.left; right: parent.right; leftMargin: root.cornerGrip; rightMargin: root.cornerGrip } height: root.grip / 2 }
	Edge { edges: Qt.BottomEdge; anchors { bottom: parent.bottom; left: parent.left; right: parent.right; leftMargin: root.cornerGrip; rightMargin: root.cornerGrip } height: root.grip }
	Edge { edges: Qt.LeftEdge | Qt.TopEdge; anchors { left: parent.left; top: parent.top } width: root.cornerGrip / 2; height: root.cornerGrip / 2 }
	Edge { edges: Qt.RightEdge | Qt.TopEdge; anchors { right: parent.right; top: parent.top } width: root.cornerGrip / 2; height: root.cornerGrip / 2 }
	Edge { edges: Qt.LeftEdge | Qt.BottomEdge; anchors { left: parent.left; bottom: parent.bottom } width: root.cornerGrip; height: root.cornerGrip }
	Edge { edges: Qt.RightEdge | Qt.BottomEdge; anchors { right: parent.right; bottom: parent.bottom } width: root.cornerGrip; height: root.cornerGrip }
}
