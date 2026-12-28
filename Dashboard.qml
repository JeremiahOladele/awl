import Quickshell
import Quickshell.Io
import QtQuick

// Tabs that drop out of the middle of the top border when the cursor is pressed against the screen
// edge there. `glass` is the shape the border grows to hold them.
Item {
	id: root
	property bool touched: false // cursor is against the middle of the screen edge
	property bool near: false    // cursor is on the border above
	readonly property alias tab: bar.current

	// To add a tab, add a line here. A page gets `shown`, true while it is on screen. It may say how
	// big it wants to be (wantWidth, wantHeight: its own area, below the tabs) and the panel grows or
	// shrinks to fit, the way the start menu does; `dash`, if it has one, is set to this panel (for
	// `still`: open and not moving, and `wantsKeys`).
	readonly property var tabs: [
		{ name: "Dashboard", icon: "grid", page: "OverviewPage.qml" },
		{ name: "Performance", icon: "gauge", page: "PerformancePage.qml" },
		{ name: "Media", icon: "music", page: "MediaPage.qml" }
	]

	property bool open: false
	property real reach: open ? 1 : 0
	Behavior on reach { NumberAnimation { duration: Theme.ms(420); easing.type: root.open ? Easing.OutQuint : Easing.InOutCubic } }
	readonly property rect glass: reach <= 0 ? Qt.rect(0, 0, 0, 0)
		: Qt.rect(x, -Theme.rounding * 2, width, Theme.rounding * 2 + y + height)
	readonly property Region region: Region { item: root.reach > 0 ? root : null }

	// A brief touch is ignored; leaving has a little grace.
	// FlareLink.hover: the cursor is on the music site laid over the Media tab (Flare draws it)
	readonly property bool wanted: touched || (open && (near || over.hovered || FlareLink.hover || FlareLink.held || shrunk))
	onWantedChanged: wait.restart()

	// The cursor stayed put but what was under it went: the music site was put away (FlareLink.held),
	// or the panel shrank away from under it (`shrunk`: a click led to something shorter). Hyprland
	// tells the panel only at the cursor's next move, so the panel stays open until then: until its
	// own hover has the cursor, or the cursor moves away from the panel (Hyprland says where). Moving
	// toward it, as after a click that made it smaller, keeps it open.
	property bool shrunk: false
	property var heldAt: null
	property real heldOff: 0 // how far off the panel the cursor has been, at the closest
	readonly property bool holding: open && (FlareLink.held || shrunk)
	onHoldingChanged: heldAt = null
	function letGo(): void { FlareLink.held = false; shrunk = false; }
	Timer { interval: 300; repeat: true; triggeredOnStart: true; running: root.holding; onTriggered: whereCursor.running = true }
	Process {
		id: whereCursor
		command: ["hyprctl", "cursorpos", "-j"]
		stdout: StdioCollector {
			onStreamFinished: {
				let at = null;
				try { at = JSON.parse(text); } catch (e) {}
				if (!at || at.x === undefined) { root.letGo(); return; }
				const screen = root.QsWindow.window?.screen;
				const a = root.mapToItem(null, 0, 0), b = root.mapToItem(null, root.width, root.height);
				const x = at.x - (screen?.x ?? 0), y = at.y - (screen?.y ?? 0);
				const off = Math.hypot(Math.max(a.x - x, 0, x - b.x), Math.max(a.y - y, 0, y - b.y)); // 0 on it
				if (root.heldAt === null) { root.heldAt = at; root.heldOff = off; return; }
				// hasn't moved: measured again, against the panel as it is now (it may still be shrinking)
				if (Math.abs(at.x - root.heldAt.x) + Math.abs(at.y - root.heldAt.y) < 3) { root.heldOff = off; return; }
				if (off > root.heldOff + 24) root.letGo(); // went away from it
				else root.heldOff = Math.min(root.heldOff, off);
			}
		}
		onExited: code => { if (code !== 0) root.letGo(); }
	}
	Timer {
		id: wait
		interval: root.wanted ? 120 : 500
		onTriggered: root.open = root.wanted
	}
	onOpenChanged: { Stats.watching = open; if (!open) letGo(); }

	function faceItem(): Item { return page.item?.faceItem ?? null; } // the tour points at it
	readonly property real wantW: page.item?.wantWidth ?? 892
	readonly property real wantH: page.item?.wantHeight ?? 329
	// The page sits on a card, as in the side panel: `edge` around the card, `pad` inside it
	readonly property real edge: 10
	readonly property real pad: 12
	property real full: Math.min(bar.implicitHeight + 4 + 2 * pad + edge + wantH, parent.height - Theme.border - 24)
	width: Math.min(wantW + 2 * (edge + pad), parent.width - Theme.dock - 80)
	height: full * reach
	component Resize: NumberAnimation { duration: Theme.ms(360); easing.type: Easing.OutCubic }
	Behavior on width { enabled: root.reach === 1; Resize { id: growW } }
	Behavior on full { enabled: root.reach === 1; Resize { id: growH } }
	// Open and not moving: something laid over it (the music site) can be put in place
	readonly property bool still: open && reach === 1 && !growW.running && !growH.running
	readonly property bool wantsKeys: page.item?.wantsKeys ?? false
	x: Math.round((parent.width + Theme.sides.l - Theme.sides.r - width) / 2)
	y: Theme.border
	clip: true
	visible: reach > 0
	// When the page last asked for another size, and when the cursor last moved on the panel
	property real resizedAt: 0
	property real movedAt: 0
	onWantWChanged: resizedAt = Date.now()
	onWantHChanged: resizedAt = Date.now()
	HoverHandler {
		id: over
		property point last // where the cursor last was on the panel, in the window
		onPointChanged: if (hovered) { last = point.scenePosition; root.movedAt = Date.now(); }
		onHoveredChanged: {
			if (hovered) { root.letGo(); return; }
			// Off the panel because the panel moved (shrank) and the cursor didn't: its last spot is outside
			// now. Hyprland tells only at the cursor's next move, which may be after the shrinking is done.
			const at = root.mapToItem(null, 0, 0), end = root.mapToItem(null, root.width, root.height); // in the window, scaled
			if ((growH.running || growW.running || root.resizedAt > root.movedAt)
				&& (last.x < at.x || last.x >= end.x || last.y >= end.y))
				root.shrunk = true;
		}
	}

	MouseArea { anchors.fill: parent }

	Item {
		id: body
		anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
		height: root.full

		Tabs {
			id: bar
			anchors { left: parent.left; right: parent.right }
			tabs: root.tabs
			shown: root.open
		}

		// Clear glass with a faint card for the page, like the side panel
		Rectangle {
			id: card
			anchors { left: parent.left; right: parent.right; top: bar.bottom; bottom: parent.bottom; margins: root.edge; topMargin: 4 }
			radius: Theme.rounding
			color: Theme.card
			border { width: 1; color: Theme.cardEdge }
		}

		Loader {
			id: page
			anchors { fill: card; margins: root.pad }
			active: root.reach > 0
			Component.onCompleted: load()
			onLoaded: if (item.dash !== undefined) item.dash = root
			function load(): void { setSource(root.tabs[root.tab].page, { shown: Qt.binding(() => root.open) }); }
			Connections {
				target: root
				function onTabChanged() { page.load(); }
			}
		}
	}
}
