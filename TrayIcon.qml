import Quickshell
import Quickshell.Widgets
import Quickshell.Services.SystemTray
import QtQuick

// One background app. Click opens it, right click shows its menu, holding it stops it.
Item {
	id: root
	required property SystemTrayItem modelData
	property real hold: 0
	property bool stopping: false

	width: parent?.width ?? 0
	height: width

	// Several copies of one app share an id; this is which of them it is.
	readonly property int twin: SystemTray.items.values.filter(i => i.id === modelData.id).indexOf(modelData)
	function tell(): void {
		Ui.showApp(root, {
			title: modelData.tooltipTitle || Apps.find(modelData.id)?.name || modelData.title || modelData.id,
			detail: "In the background",
			tray: { id: modelData.id, twin, stop: () => root.stop() }
		});
	}
	Component.onDestruction: Ui.hideApp(root)

	readonly property bool menuOpen: menu.visible
	function showMenu(): void {
		if (modelData.hasMenu) menu.open();
	}

	function stop(): void {
		stopping = true;
		giveUp.restart();
		Quickshell.execDetached([Quickshell.shellPath("scripts/stop-tray-app.sh"), modelData.id, String(twin)]);
	}
	// Still here after a while: it didn't stop, so show it normally again.
	Timer { id: giveUp; interval: 5000; onTriggered: root.stopping = false }

	QsMenuAnchor {
		id: menu
		menu: root.modelData.menu
		anchor { item: root; edges: Edges.Right | Edges.Top; gravity: Edges.Right | Edges.Bottom }
	}

	Rectangle {
		anchors { fill: parent; margins: 2 }
		radius: width / 2
		color: Qt.alpha(Theme.text, touch.containsMouse ? 0.16 : 0)
		Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
	}
	IconImage {
		anchors.centerIn: parent
		implicitSize: 18
		source: root.modelData.icon
		opacity: root.stopping ? 0.3 : 1
		scale: 1 - root.hold * 0.15
		Behavior on opacity { NumberAnimation { duration: Theme.ms(200) } }
	}
	Ring {
		anchors { fill: parent; margins: 1 }
		thickness: 2.5
		color: Theme.danger
		value: root.hold
	}

	MouseArea {
		id: touch
		// Letting go or sliding off cancels.
		readonly property bool holding: pressedButtons === Qt.LeftButton && containsMouse && !root.stopping
		property bool tap: false
		anchors.fill: parent
		hoverEnabled: true
		preventStealing: true
		acceptedButtons: Qt.LeftButton | Qt.RightButton
		cursorShape: Qt.PointingHandCursor
		onPressed: tap = true
		onContainsMouseChanged: containsMouse ? root.tell() : Ui.hideApp(root)
		onHoldingChanged: {
			fill.stop();
			drain.stop();
			(holding ? fill : drain).start();
		}
		onClicked: event => {
			if (event.button === Qt.RightButton) root.showMenu();
			else if (!tap || root.stopping) return; // was a hold that got cancelled
			else if (root.modelData.onlyMenu) root.showMenu();
			else root.modelData.activate();
		}
	}
	SequentialAnimation {
		id: fill
		PauseAnimation { duration: Theme.ms(200) }
		ScriptAction { script: touch.tap = false }
		NumberAnimation { target: root; property: "hold"; from: 0; to: 1; duration: Theme.holdTime - 200 }
		ScriptAction { script: root.stop() }
	}
	NumberAnimation { id: drain; target: root; property: "hold"; to: 0; duration: Theme.ms(200); easing.type: Easing.OutCubic }
}
