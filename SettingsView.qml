import Quickshell
import QtQuick

// The Settings app: a search box at the top left, the kinds of settings down the left, and the
// settings of the one picked. Add a kind to `pages` and its page below.
AwlWindow {
	canSplit: true
	id: root
	title: "Settings"
	focus: true
	Keys.onEscapePressed: search.text ? search.text = "" : done()

	readonly property var pages: [
		{ id: "network", name: "Network", icon: "wifi" },
		{ id: "bluetooth", name: "Bluetooth", icon: "bluetooth" },
		{ id: "display", name: "Display", icon: "screen" },
		{ id: "sound", name: "Sound", icon: "speaker" },
		{ id: "printers", name: "Printers", icon: "file" },
		{ id: "power", name: "Power", icon: "battery" },
		{ id: "keyboard", name: "Keyboard and touchpad", icon: "edit" },
		{ id: "time", name: "Date and time", icon: "globe" },
		{ id: "storage", name: "Storage", icon: "disk" },
		{ id: "accounts", name: "Accounts", icon: "key" },
		{ id: "apps", name: "Default apps", icon: "grid" },
		{ id: "about", name: "About this PC", icon: "info" }
	]
	property int page: Math.max(0, pages.findIndex(p => p.id === ({ wifi: "network", hotspot: "network", vpn: "network" }[Quickshell.env("AWL_PAGE")] ?? Quickshell.env("AWL_PAGE"))))
	property string flash: "" // the title of a card to point out, found by searching

	// What the search box finds: one line per setting, with words people may look for it by (Places.qml,
	// which the start menu's search uses too)
	readonly property var findable: Places.settings.map(f => ({ page: Places.pageIndex(f.page), title: f.title, words: f.words }))
	readonly property var found: {
		const want = search.text.trim().toLowerCase();
		if (!want) return [];
		const parts = want.split(/\s+/);
		return findable.filter(f => parts.every(p => (f.title + " " + f.words + " " + pages[f.page].name).toLowerCase().includes(p))).slice(0, 7);
	}
	function go(item: var): void {
		page = item.page;
		flash = "";
		flash = item.title;
		search.text = "";
		forget.restart();
	}
	Timer { id: forget; interval: 2200; onTriggered: root.flash = "" }
	// Sent from the start menu's search (Places.qml): a page, and the card on it to point out
	function show(id: string, card: string): void {
		const i = pages.findIndex(p => p.id === id);
		if (i >= 0) page = i;
		flash = "";
		flash = card;
		if (card) forget.restart();
	}
	Component.onCompleted: { const card = Quickshell.env("AWL_FLASH") ?? ""; if (card) Qt.callLater(() => show(pages[page].id, card)); }

	Field {
		id: search
		x: 18
		y: 14
		z: 3
		width: 236
		icon: "search"
		hint: "Search settings"
		onAccepted: if (root.found.length) root.go(root.found[0])
		Component.onCompleted: take()
	}
	// What was found, below the search box
	Rectangle {
		z: 3
		anchors { left: search.left; top: search.bottom; topMargin: 6 }
		width: 300
		height: results.height + 12
		radius: 18
		visible: search.text.trim() !== ""
		color: Qt.rgba(Theme.tint.r, Theme.tint.g, Theme.tint.b, 0.97)
		border { width: 1; color: Qt.alpha(Theme.text, 0.14) }
		Column {
			id: results
			x: 6
			y: 6
			width: parent.width - 12
			Text {
				visible: root.found.length === 0
				width: parent.width
				height: 40
				leftPadding: 12
				verticalAlignment: Text.AlignVCenter
				text: "Nothing found"
				color: Theme.textDim
				font.pixelSize: 13
			}
			Repeater {
				model: root.found
				Rectangle {
					required property var modelData
					required property int index
					width: results.width
					height: 44
					radius: 13
					color: Qt.alpha(Theme.text, hit.containsMouse ? 0.12 : index === 0 ? 0.06 : 0)
					Icon { id: kind; x: 12; anchors.verticalCenter: parent.verticalCenter; name: root.pages[modelData.page].icon; size: 17; color: Theme.textDim }
					Column {
						anchors { left: kind.right; leftMargin: 11; verticalCenter: parent.verticalCenter }
						Text { text: modelData.title; color: Theme.text; font.pixelSize: 14 }
						Text { text: root.pages[modelData.page].name; color: Theme.textDim; font.pixelSize: 11 }
					}
					MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.go(modelData) }
				}
			}
		}
	}

	// The kinds of settings
	Column {
		id: side
		anchors { left: search.left; top: search.bottom; topMargin: 16 }
		width: search.width
		spacing: 4
		Repeater {
			model: root.pages
			Rectangle {
				id: entry
				required property var modelData
				required property int index
				readonly property bool current: root.page === index
				width: side.width
				height: 44
				radius: 22
				color: Qt.alpha(Theme.text, current ? 0.15 : pick.containsMouse ? 0.08 : 0)
				Behavior on color { ColorAnimation { duration: Theme.ms(140) } }
				Icon { id: mark; x: 16; anchors.verticalCenter: parent.verticalCenter; name: entry.modelData.icon; size: 18; color: entry.current ? Theme.text : Theme.textDim }
				Text {
					anchors { left: mark.right; leftMargin: 13; verticalCenter: parent.verticalCenter }
					text: entry.modelData.name
					color: Theme.text
					font { pixelSize: 14; weight: entry.current ? Font.DemiBold : Font.Normal }
				}
				MouseArea { id: pick; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.page = entry.index }
			}
		}
	}

	// The settings of the kind picked. Each page is only made when it is first opened.
	Item {
		id: area
		anchors { left: side.right; leftMargin: 18; right: parent.right; top: parent.top; bottom: parent.bottom }
		component Slot: Loader {
			id: slot
			required property int index
			anchors.fill: parent
			active: root.page === index || item !== null
			visible: opacity > 0
			opacity: root.page === index ? 1 : 0
			Behavior on opacity { NumberAnimation { duration: Theme.ms(180) } }
			onLoaded: { item.flash = Qt.binding(() => root.page === slot.index ? root.flash : ""); item.showing = Qt.binding(() => root.page === slot.index); }
		}
		Slot { index: 0; sourceComponent: NetworkPage {} }
		Slot { index: 1; sourceComponent: BluetoothPage {} }
		Slot { index: 2; sourceComponent: DisplayPage {} }
		Slot { index: 3; sourceComponent: SoundPage {} }
		Slot { index: 4; sourceComponent: PrintersPage {} }
		Slot { index: 5; sourceComponent: PowerPage {} }
		Slot { index: 6; sourceComponent: KeyboardPage {} }
		Slot { index: 7; sourceComponent: DateTimePage {} }
		Slot { index: 8; sourceComponent: StoragePage {} }
		Slot { index: 9; sourceComponent: AccountsPage {} }
		Slot { index: 10; sourceComponent: DefaultAppsPage {} }
		Slot { index: 11; sourceComponent: AboutPage {} }
	}
}
