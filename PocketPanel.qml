import Quickshell
import QtQuick

// The top-right panel: dragged down out of the top right corner of the border, like the status menu
// is dragged up out of the bottom right one. Two tabs, each its own size: the Vault (PocketVault.qml,
// passwords and codes behind one password) and Mail (PocketMail.qml, the Gmail inbox).
// `glass` is the shape the border grows to hold it, out of the top and right edges.
Item {
	id: root
	required property string screenName
	property real topGap: 0            // room left under the recording pill, while there is one
	readonly property bool open: Ui.pocketScreen === screenName
	readonly property bool wantsKeys: open
	readonly property int tab: Ui.pocketTab

	property real reach: open ? 1 : 0
	Behavior on reach { NumberAnimation { duration: Theme.ms(360); easing.type: root.open ? Easing.OutQuint : Easing.InOutCubic } }
	readonly property rect glass: reach <= 0 ? Qt.rect(0, 0, 0, 0)
		: Qt.rect(x, -Theme.rounding, parent.width - x + Theme.rounding, y + height + Theme.rounding)
	readonly property Region region: Region { item: root.reach > 0 ? root : null }

	// the most a page may take: the screen's height less the borders and some room
	readonly property real room: Math.max(240, (parent?.height ?? 800) - Theme.sides.t - Theme.sides.b - topGap - tabs.height - 80)
	readonly property Item page: tab === 0 ? vault : mail
	property real pageWidth: page.implicitWidth
	Behavior on pageWidth { NumberAnimation { duration: Theme.ms(240); easing.type: Easing.OutCubic } }
	width: pageWidth + 32
	height: (tabs.height + page.implicitHeight + 34) * reach
	x: parent.width - Theme.sides.r - width
	y: Theme.sides.t + topGap
	clip: true
	visible: reach > 0

	Rectangle { anchors.fill: parent; bottomLeftRadius: Theme.rounding; color: Theme.shade }
	MouseArea { anchors.fill: parent } // clicks on it don't close it
	Shortcut { sequence: "Escape"; enabled: root.open; onActivated: Ui.pocketScreen = "" }

	// closed: shown secrets are put away at once; the vault locks two minutes later (sooner by
	// itself after 5 minutes without use, and at once when the screen locks: shell.qml)
	onOpenChanged: {
		if (open) { lockLater.stop(); Keeper.start(); }
		else { Keeper.hideAll(); lockLater.restart(); Inbox.close(); }
	}
	Timer { id: lockLater; interval: 120000; onTriggered: Keeper.lock() }

	Tabs {
		id: tabs
		y: 6
		width: parent.width
		tabs: [{ name: "Vault", icon: Keeper.unlocked ? "unlock" : "lock" }, { name: Inbox.unread > 0 ? "Mail · " + Inbox.unread : "Mail", icon: "mail" }]
		current: root.tab
		onCurrentChanged: Ui.pocketTab = current
	}
	Item {
		x: 16
		y: tabs.y + tabs.height + 12
		width: root.pageWidth
		PocketVault { id: vault; width: parent.width; visible: root.tab === 0; shown: root.open && root.tab === 0; room: root.room }
		PocketMail { id: mail; width: parent.width; visible: root.tab === 1; shown: root.open && root.tab === 1; room: root.room }
	}
}
