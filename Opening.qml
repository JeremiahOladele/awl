import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import QtQuick

// A small notice at the bottom while an app takes its time to open, saying why if that is known.
// `glass` is the shape the border grows for it.
Item {
	id: root
	property bool allowed: true // not while the start menu is there
	readonly property var app: Apps.opening // { id, name, icon, entry } or null
	property var state_: ({})

	// Most apps are quick; only speak up when nothing has happened yet.
	property bool out: false
	onAppChanged: {
		state_ = {};
		out = false;
		slow.restart();
		enough.restart();
	}
	Timer { id: slow; interval: 1200; onTriggered: if (root.app) root.out = true }
	Timer { id: enough; interval: root.state_.stale ? 20000 : 10000; onTriggered: Apps.opening = null }
	Connections { // a new window: there it is
		target: ToplevelManager.toplevels
		function onObjectInsertedPost() { Apps.opening = null; }
	}
	Timer {
		running: root.app !== null
		interval: 1000
		repeat: true
		triggeredOnStart: true
		onTriggered: if (!look.running) look.running = true
	}
	Process {
		id: look
		command: ["python3", Quickshell.shellPath("scripts/app-state.py"), root.app?.id ?? ""]
		stdout: StdioCollector { onStreamFinished: if (root.app && text.trim()) root.state_ = JSON.parse(text) }
	}
	Process {
		id: stop
		property var entry: null
		onExited: Apps.launch(entry)
	}

	// Keeps its content while sliding away
	property var last: ({ name: "", icon: "" })
	property var lastState: ({})
	Binding on last { when: root.app !== null; value: root.app ?? root.last; restoreMode: Binding.RestoreNone }
	Binding on lastState { when: root.app !== null; value: root.state_; restoreMode: Binding.RestoreNone }

	property real reach: out && app !== null && allowed ? 1 : 0
	Behavior on reach { NumberAnimation { duration: Theme.ms(340); easing.type: Easing.OutCubic } }
	readonly property rect glass: reach <= 0 ? Qt.rect(0, 0, 0, 0) : Qt.rect(x, y, width, parent.height - y + Theme.rounding * 2)
	readonly property Region region: Region { item: root.reach > 0 ? root : null }

	width: 480
	height: 70
	x: Math.round((parent.width + Theme.sides.l - Theme.sides.r - width) / 2)
	y: parent.height - Theme.sides.b - height * reach
	visible: reach > 0

	Rectangle {
		anchors.fill: parent
		topLeftRadius: Theme.rounding
		topRightRadius: Theme.rounding
		color: Theme.shade
	}
	IconImage {
		id: picture
		anchors { left: parent.left; leftMargin: 18; verticalCenter: parent.verticalCenter }
		implicitSize: 36
		source: root.last.icon
	}
	Column {
		anchors { left: picture.right; leftMargin: 14; right: again.visible ? again.left : parent.right; rightMargin: 18; verticalCenter: parent.verticalCenter }
		spacing: 5
		Text {
			width: parent.width
			elide: Text.ElideRight
			textFormat: Text.PlainText
			text: root.lastState.setup ? `${root.last.name} is downloading its own files first`
				: root.lastState.stale ? `${root.last.name} is stuck from your last session` : `Opening ${root.last.name}…`
			color: Theme.text
			font { pixelSize: 14; weight: Font.DemiBold }
		}
		Text {
			visible: root.lastState.setup === true || root.lastState.stale === true
			text: root.lastState.setup ? `${Math.floor(root.lastState.done / root.lastState.total * 100)}%  ·  ${Format.size(root.lastState.done)} / ${Format.size(root.lastState.total)}`
				: "It runs, but can't show a window here."
			color: Theme.textDim
			font.pixelSize: 12
		}
		Bar { visible: root.lastState.setup === true; width: parent.width; height: 5; color: Theme.slider; value: visible ? root.lastState.done / root.lastState.total : 0 }
	}
	PillButton {
		id: again
		anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
		visible: root.lastState.stale === true
		text: "Restart it"
		strong: true
		onClicked: {
			stop.entry = root.app.entry;
			stop.command = ["python3", Quickshell.shellPath("scripts/app-state.py"), root.app.id, "stop"];
			Apps.opening = null;
			Apps.lastLaunch = { id: "", at: 0 }; // starting it again right away is meant
			stop.running = true;
		}
	}
}
