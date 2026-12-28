import Quickshell
import Quickshell.Hyprland
import Quickshell.Bluetooth
import Quickshell.Services.Notifications
import QtQuick

// The side panel: pulled out of the volume and brightness sliders on the right edge. A quarter of
// the screen wide, top border to bottom border. Two tabs: Notifications (grouped by app) and System
// (Wi-Fi, Bluetooth, airplane mode, hotspot, mobile data, project), each one usable right here, and
// the choice of what the dock's small pill shows ("Dock pill"). Each tab shows on a card of its own.
// With no notifications, the card is a corner for small games (PanelPlay.qml); while one is played it
// takes the keyboard.
// A page sent from Flare ("Send to sidebar") adds a third tab, Video: Flare lays the page over the
// card, like a phone beside you. On that tab the panel stays open (clicks elsewhere go to the windows)
// until it's dragged closed by its grip on the left; hidden, the video pauses, and plays on when shown.
// It is the border itself grown wide: `glass` runs on into the top and bottom borders.
Item {
	id: root
	required property string screenName
	readonly property bool open: Ui.sideScreen === screenName
	property int tab: 0
	function tabButton(i: int): Item { return tabs.button(i); }
	property string page: "" // System: the page open over the tiles ("" = the tiles)
	onOpenChanged: if (!open) page = ""
	readonly property bool wantsKeys: play.wantsKeys
	readonly property bool hasVideo: FlareLink.side.loaded === true
	readonly property bool pinned: open && tab === 2 && hasVideo // stays open: closed by dragging it away
	onHasVideoChanged: if (!hasVideo && tab === 2) tab = 0
	// A page was sent from Flare: open on it, on the screen in use
	Connections {
		target: FlareLink
		function onSideSent() { root.showVideo(); }
		function onRaised(site) { if (site === "side") root.showVideo(); }
	}
	function showVideo(): void {
		if ((Hyprland.focusedMonitor?.name ?? "") !== screenName && Quickshell.screens.length > 1) return;
		Ui.closeMenu();
		Ui.statusScreen = "";
		Ui.sideScreen = screenName;
		tab = 2;
		page = "";
	}
	// Dragged by its grip: how far toward the edge
	property real drag: 0
	property bool dragging: false
	NumberAnimation on drag { id: dragBack; to: 0; duration: Theme.ms(220); easing.type: Easing.OutCubic; running: false }
	onReachChanged: if (reach === 0 && !open) drag = 0

	property real reach: open ? 1 : 0
	Behavior on reach { NumberAnimation { duration: Theme.ms(380); easing.type: root.open ? Easing.OutQuint : Easing.InOutCubic } }
	readonly property rect glass: reach <= 0 ? Qt.rect(0, 0, 0, 0) : Qt.rect(x, -Theme.rounding, parent.width - x + Theme.rounding, parent.height + Theme.rounding * 2)
	property real topGap: 0 // room left at the top for the recording pill in the corner
	readonly property Region region: Region { item: root.reach > 0 ? root : null }

	readonly property real full: Math.max(380, Math.round(parent.width / 4))
	width: Math.max(0, full * reach - drag)
	x: parent.width - Theme.sides.r - width
	y: Theme.sides.t
	height: parent.height - Theme.sides.t - Theme.sides.b
	clip: true
	visible: reach > 0

	MouseArea { anchors.fill: parent; onWheel: wheel => wheel.accepted = false } // clicks on it don't close it

	// The grip, while it stays open for a video: drag it toward the edge to close the panel
	MouseArea {
		id: grip
		z: 5
		visible: root.pinned || root.dragging
		anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
		width: 16
		hoverEnabled: true
		cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
		property real fromX: 0
		onPressed: e => { dragBack.stop(); fromX = mapToItem(null, e.x, 0).x - root.drag; root.dragging = true; }
		onPositionChanged: e => { if (pressed) root.drag = Math.max(0, Math.min(root.full, mapToItem(null, e.x, 0).x - fromX)); }
		onReleased: {
			root.dragging = false;
			if (root.drag > Math.min(110, root.full / 4)) Ui.sideScreen = "";
			else dragBack.start();
		}
		onCanceled: { root.dragging = false; dragBack.start(); }
		Rectangle {
			anchors.centerIn: parent
			width: 4; height: 46; radius: 2
			color: Qt.alpha(Theme.text, grip.containsMouse || grip.pressed ? 0.5 : 0.25)
			Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
		}
	}

	Item {
		id: inside
		anchors { top: parent.top; bottom: parent.bottom; right: parent.right }
		width: root.full

		Tabs {
			id: tabs
			anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 4 + root.topGap }
			Behavior on anchors.topMargin { NumberAnimation { duration: Theme.ms(250); easing.type: Easing.OutCubic } }
			tabs: [{ name: "Notifications", icon: "bell" }, { name: "System", icon: "sliders" }].concat(root.hasVideo ? [{ name: "Video", icon: "video" }] : [])
			current: root.tab
			onCurrentChanged: root.tab = current
		}
		// A number on the bell
		Rectangle {
			visible: Notifs.count > 0 && root.tab !== 0
			x: inside.width / 2 - tabs.tabs.length * 60 + 70
			y: tabs.y + 4
			width: Math.max(18, countText.width + 10); height: 18; radius: 9
			color: Theme.slider
			Text { id: countText; anchors.centerIn: parent; text: Notifs.count; color: Theme.ink; font { pixelSize: 11; weight: Font.Bold } }
		}

		// What each tab shows sits on this card
		Rectangle {
			id: card
			anchors { left: parent.left; right: parent.right; top: tabs.bottom; bottom: parent.bottom; margins: 12; topMargin: 8 }
			radius: 22
			color: Theme.card
			border { width: 1; color: Theme.cardEdge }
		}

		// ================================================================ Notifications
		Item {
			anchors { fill: card; margins: 12 }
			visible: root.tab === 0

			Item {
				id: notifHead
				width: parent.width
				height: 34
				Text {
					anchors.verticalCenter: parent.verticalCenter
					leftPadding: 4
					text: Notifs.count === 0 || play.playing ? "Notifications" : Notifs.count === 1 ? "1 notification" : Notifs.count + " notifications"
					color: Theme.textDim
					font.pixelSize: 13
				}
				// New ones while a game is out: back to them
				PillButton {
					visible: play.playing && Notifs.count > 0
					anchors { right: parent.right; verticalCenter: parent.verticalCenter }
					height: 28
					text: Notifs.count + " new"
					icon: "bell"
					onClicked: play.playing = false
				}
			}
			PanelPlay {
				id: play
				anchors { left: parent.left; right: parent.right; top: notifHead.bottom; topMargin: 6; bottom: parent.bottom }
				visible: Notifs.count === 0 || playing
				shown: root.open && root.tab === 0
			}
			ListView {
				anchors { left: parent.left; right: parent.right; top: notifHead.bottom; topMargin: 6; bottom: parent.bottom }
				visible: !play.visible
				clip: true
				spacing: 8
				boundsBehavior: Flickable.StopAtBounds
				model: Notifs.groups
				delegate: AppNotifs { width: ListView.view.width }
				footer: Item { width: 1; height: 66 } // room to scroll the last one clear of the button
			}
			// Clears them all
			Rectangle {
				visible: Notifs.count > 0 && !play.playing
				anchors { right: parent.right; bottom: parent.bottom }
				width: 50; height: 50; radius: 17
				color: Qt.alpha(Theme.slider, clearHit.containsMouse ? 1 : 0.88)
				Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
				Icon { anchors.centerIn: parent; name: "clearall"; size: 22; color: Theme.ink; stroke: 2.2 }
				MouseArea { id: clearHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Notifs.clearAll() }
				Tip { visible: clearHit.containsMouse; text: "Clear all" }
			}
		}

		// ================================================================ Video (from Flare)
		Item {
			id: video
			anchors { fill: card; margins: 8 }
			visible: root.tab === 2 && root.hasVideo
			Item {
				id: videoHead
				width: parent.width
				height: 40
				RoundIcon {
					id: videoBack
					anchors.verticalCenter: parent.verticalCenter
					width: 34; height: 34; icon: "left"; iconSize: 15
					usable: FlareLink.side.canBack === true
					onClicked: FlareLink.sideGo("back")
				}
				Text {
					anchors { left: videoBack.right; leftMargin: 8; right: videoTools.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
					text: FlareLink.side.title || "Video"
					color: Theme.text
					textFormat: Text.PlainText
					elide: Text.ElideRight
					font.pixelSize: 13
				}
				Row {
					id: videoTools
					anchors { right: parent.right; verticalCenter: parent.verticalCenter }
					spacing: 4
					RoundIcon {
						id: toFlare
						width: 34; height: 34; icon: "open"; iconSize: 15
						onClicked: FlareLink.sideGo("flare")
						Tip { visible: toFlare.hovered; text: "Open in Flare" }
					}
					RoundIcon {
						id: videoClose
						width: 34; height: 34; icon: "close"; iconSize: 15
						onClicked: FlareLink.sideGo("close")
						Tip { visible: videoClose.hovered; text: "Close the video" }
					}
				}
			}
			// Where Flare lays the page; below, meanwhile, a card saying it's on its way
			Item {
				id: videoSpot
				anchors { left: parent.left; right: parent.right; top: videoHead.bottom; topMargin: 6; bottom: parent.bottom }
				readonly property bool active: root.open && root.tab === 2 && root.hasVideo && root.reach === 1 && root.drag === 0 && !root.dragging
				readonly property string screenName: QsWindow.window?.screen?.name ?? ""
				function place(): void {
					if (!active || width < 40 || height < 40) { away(); return; }
					const p = mapToItem(null, 0, 0), q = mapToItem(null, width, height);
					FlareLink.sideShow(p.x, p.y, q.x - p.x, q.y - p.y, screenName, Theme.scale);
					Ui.sideSpot = Qt.rect(p.x, p.y, q.x - p.x, q.y - p.y);
					Ui.sideSpotScreen = screenName;
				}
				function away(): void {
					FlareLink.sideHide();
					if (Ui.sideSpotScreen === screenName) { Ui.sideSpot = Qt.rect(0, 0, 0, 0); Ui.sideSpotScreen = ""; }
				}
				onActiveChanged: active ? settle.restart() : away() // put away at once: it pauses
				onWidthChanged: settle.restart()
				onHeightChanged: settle.restart()
				Connections {
					target: Theme
					function onScaleChanged() { settle.restart(); }
				}
				Connections {
					target: FlareLink
					function onUpChanged() { settle.restart(); }
				}
				Timer { id: settle; interval: 60; onTriggered: videoSpot.place() }
				Component.onDestruction: away()
				Rectangle {
					anchors.fill: parent
					radius: 16
					color: Qt.alpha(Theme.text, 0.06)
					Icon { anchors.centerIn: parent; name: "video"; size: 34; color: Theme.textDim }
				}
			}
		}

		// ================================================================ System
		Item {
			id: system
			anchors { fill: card; margins: 12 }
			visible: root.tab === 1

			// What the tiles show: kept by SystemState, which asks more often while this is showing
			readonly property var radios: SystemState.radios
			readonly property var spot: SystemState.spot
			readonly property var adapter: SystemState.adapter
			readonly property bool airplane: SystemState.airplane
			readonly property string problem: SystemState.problem
			Binding { target: SystemState; property: "panelLooking"; value: root.open && root.tab === 1 }

			Flickable {
				anchors.fill: parent
				visible: root.page === ""
				contentHeight: tiles.height + 64 // room for the Settings button
				clip: true
				boundsBehavior: Flickable.StopAtBounds
				Column {
					id: tiles
					width: parent.width
					spacing: 10
					Flow {
						width: parent.width
						spacing: 10
						Tile {
							icon: "wifi"
							name: "Wi-Fi"
							on: system.radios?.wifi ?? false
							state: !(system.radios?.wifi ?? true) ? "Off" : SystemState.network.kind.startsWith("wifi") && SystemState.network.title !== "Wi-Fi" ? SystemState.network.title : "On"
							opens: "wifi"
							onSwitched: SystemState.setWifi(!(system.radios?.wifi ?? false))
						}
						Tile {
							icon: "bluetooth"
							name: "Bluetooth"
							on: system.adapter?.enabled ?? false
							state: !system.adapter ? "None" : SystemState.bluetooth.kind === "connected" ? SystemState.bluetooth.title : system.adapter.enabled ? "On" : "Off"
							opens: "bluetooth"
							canSwitch: system.adapter !== null
							onSwitched: system.adapter.enabled = !system.adapter.enabled
						}
						Tile {
							icon: "plane"
							name: "Airplane mode"
							on: system.airplane
							state: system.airplane ? "On" : "Off"
							onSwitched: SystemState.setAirplane(!system.airplane)
						}
						Tile {
							icon: "hotspot"
							name: "Hotspot"
							on: system.spot?.on ?? false
							state: system.spot?.on ? (system.spot.clients.length === 1 ? "1 connected" : system.spot.clients.length + " connected") : "Off"
							opens: "hotspot"
							canSwitch: system.spot?.made ?? false
							onSwitched: system.spot.on ? SystemState.stopSpot() : SystemState.startSpot()
						}
						Tile {
							visible: system.radios?.cellular ?? false
							icon: "antenna"
							name: "Mobile data"
							on: system.radios?.cellularOn ?? false
							state: on ? "On" : "Off"
							onSwitched: SystemState.setMobile(!on)
						}
						Tile {
							icon: "project"
							name: "Project"
							state: "Screens"
							canSwitch: false
							opens: "project"
						}
					}
					Text { visible: system.problem !== ""; width: parent.width; wrapMode: Text.Wrap; text: system.problem; color: Theme.warning; font.pixelSize: 12 }
				}
			}

			// What the dock's small pill shows
			PillButton {
				z: 2
				visible: root.page === ""
				anchors { left: parent.left; bottom: parent.bottom; bottomMargin: 4 }
				height: 36
				text: "Dock pill"
				icon: "edit"
				onClicked: root.page = "pill"
			}

			// Settings, on the same page when there is one
			Rectangle {
				z: 2
				anchors { right: parent.right; bottom: parent.bottom }
				width: 44; height: 44; radius: 22
				color: Qt.alpha(Theme.text, gearHit.containsMouse ? 0.18 : 0.1)
				Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
				Icon { anchors.centerIn: parent; name: "gear"; size: 20 }
				MouseArea {
					id: gearHit
					anchors.fill: parent
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onClicked: {
						const where = ({ wifi: "wifi", hotspot: "hotspot", project: "display" })[root.page] ?? "";
						Quickshell.execDetached(["env", "AWL_PAGE=" + where, "qs", "-p", Quickshell.shellDir + "/SettingsApp.qml"]);
						Ui.sideScreen = "";
					}
				}
				Tip { visible: gearHit.containsMouse; text: "Open Settings" }
			}

			// One thing, all of it: the same pages as in Settings
			Item {
				anchors.fill: parent
				visible: root.page !== ""
				Item {
					id: pageHead
					width: parent.width
					height: 44
					Rectangle {
						width: 36; height: 36; radius: 18
						anchors.verticalCenter: parent.verticalCenter
						color: Qt.alpha(Theme.text, backHit.containsMouse ? 0.14 : 0.07)
						Icon { anchors.centerIn: parent; name: "left"; size: 18 }
						MouseArea { id: backHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.page = "" }
					}
					Text {
						x: 48
						anchors.verticalCenter: parent.verticalCenter
						text: ({ wifi: "Wi-Fi", bluetooth: "Bluetooth", hotspot: "Hotspot", project: "Project", pill: "Dock pill" })[root.page] ?? ""
						color: Theme.text
						font { pixelSize: 16; weight: Font.DemiBold }
					}
				}
				Loader {
					anchors { left: parent.left; right: parent.right; top: pageHead.bottom; topMargin: 6; bottom: parent.bottom; leftMargin: -8; rightMargin: -8 }
					active: root.page !== ""
					sourceComponent: ({ wifi: wifiPage, bluetooth: btPage, hotspot: spotPage, project: projectPage, pill: pillPage })[root.page] ?? null
				}
				Component { id: wifiPage; WifiPage { showing: true } }
				Component { id: btPage; BluetoothPage { showing: true } }
				Component { id: spotPage; HotspotPage { showing: true } }
				Component { id: projectPage; ProjectPage { showing: true } }
				Component { id: pillPage; PillPage { showing: true } }
			}
		}
	}

	// A tile: tap the left to switch it, the arrow for everything about it
	component Tile: Rectangle {
		id: tile
		property string icon
		property string name
		property string state
		property bool on: false
		property bool canSwitch: true
		property string opens: ""
		signal switched
		width: (system.width - 10) / 2
		height: 82
		radius: 20
		color: on ? Qt.alpha(Theme.slider, left.containsMouse ? 0.42 : 0.32) : Qt.alpha(Theme.text, left.containsMouse ? 0.1 : 0.065)
		Behavior on color { ColorAnimation { duration: Theme.ms(160) } }
		Rectangle {
			x: 14; y: 14
			width: 30; height: 30; radius: 15
			color: tile.on ? Theme.slider : Qt.alpha(Theme.text, 0.1)
			Icon { anchors.centerIn: parent; name: tile.icon; size: 17; color: tile.on ? Theme.ink : Theme.text; solid: true }
		}
		Column {
			x: 14
			y: 50
			width: parent.width - (tile.opens ? 44 : 28)
			Text { width: parent.width; elide: Text.ElideRight; text: tile.name; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
		}
		Text {
			x: 52; y: 21
			width: parent.width - 52 - (tile.opens ? 34 : 12)
			elide: Text.ElideRight
			text: tile.state
			color: Theme.textDim
			font.pixelSize: 11
		}
		MouseArea {
			id: left
			anchors { left: parent.left; top: parent.top; bottom: parent.bottom; right: tile.opens ? more.left : parent.right }
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			onClicked: tile.canSwitch ? tile.switched() : (root.page = tile.opens)
		}
		Rectangle {
			id: more
			visible: tile.opens !== ""
			anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
			width: 36
			topRightRadius: 20; bottomRightRadius: 20
			color: Qt.alpha(Theme.text, moreHit.containsMouse ? 0.1 : 0)
			Rectangle { width: 1; height: parent.height - 24; anchors.verticalCenter: parent.verticalCenter; color: Qt.alpha(Theme.text, 0.12) }
			Icon { anchors.centerIn: parent; name: "right"; size: 16 }
			MouseArea { id: moreHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.page = tile.opens }
		}
	}

	// ---- One app's notifications: its icon and name, the newest; open for all of them
	component AppNotifs: Rectangle {
		id: group
		required property var modelData
		property bool expanded: false
		readonly property var newest: modelData.list[0]
		height: head.height + (expanded ? list.height + 8 : 0)
		radius: 18
		color: Qt.alpha(Theme.text, 0.065)
		clip: true
		Behavior on height { NumberAnimation { duration: Theme.ms(200); easing.type: Easing.OutCubic } }

		Item {
			id: head
			width: parent.width
			height: 62 + (group.expanded ? 0 : newestText.height + 12)
			Rectangle {
				id: appIcon
				x: 12; y: 12
				width: 38; height: 38; radius: 12
				color: Qt.alpha(Theme.text, 0.08)
				Image {
					id: img
					anchors { fill: parent; margins: 5 }
					source: group.modelData.icon
					sourceSize: Qt.size(64, 64)
					fillMode: Image.PreserveAspectFit
					visible: status === Image.Ready
				}
				Icon { visible: img.status !== Image.Ready; anchors.centerIn: parent; name: "bell"; size: 18 }
			}
			Column {
				anchors { left: appIcon.right; leftMargin: 12; right: headButtons.left; rightMargin: 6 }
				y: 13
				Text { width: parent.width; elide: Text.ElideRight; text: group.modelData.app; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
				Text {
					text: (group.modelData.list.length > 1 ? group.modelData.list.length + " notifications · " : "") + Notifs.when(group.newest)
					color: Theme.textDim
					font.pixelSize: 11
				}
			}
			Row {
				id: headButtons
				anchors { right: parent.right; rightMargin: 8 }
				y: 15
				spacing: 2
				Rectangle {
					width: 32; height: 32; radius: 16
					color: Qt.alpha(Theme.text, openHit.containsMouse ? 0.12 : 0)
					Icon { anchors.centerIn: parent; name: group.expanded ? "up" : "down"; size: 15 }
					MouseArea { id: openHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: group.expanded = !group.expanded }
				}
				Rectangle {
					width: 32; height: 32; radius: 16
					color: Qt.alpha(Theme.text, shutHit.containsMouse ? 0.12 : 0)
					Icon { anchors.centerIn: parent; name: "close"; size: 14 }
					MouseArea { id: shutHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Notifs.clearApp(group.modelData.app) }
					Tip { visible: shutHit.containsMouse; text: "Clear " + group.modelData.app }
				}
			}
			// Folded: the newest one
			Column {
				id: newestText
				visible: !group.expanded
				anchors { left: parent.left; right: parent.right; leftMargin: 62; rightMargin: 14 }
				y: 58
				spacing: 2
				Text { width: parent.width; elide: Text.ElideRight; text: group.newest?.summary ?? ""; color: Theme.text; font.pixelSize: 13 }
				Text { visible: text !== ""; width: parent.width; elide: Text.ElideRight; maximumLineCount: 2; wrapMode: Text.Wrap; textFormat: Text.StyledText; text: group.newest?.body ?? ""; color: Theme.textDim; font.pixelSize: 12 }
			}
			MouseArea { anchors { fill: parent; rightMargin: headButtons.width + 10 } cursorShape: Qt.PointingHandCursor; onClicked: group.expanded = !group.expanded }
		}
		// Open: each of them
		Column {
			id: list
			y: head.height
			x: 10
			width: parent.width - 20
			spacing: 6
			Repeater {
				model: group.expanded ? group.modelData.list : []
				Rectangle {
					id: one
					required property var modelData
					width: list.width
					height: words.height + 20
					radius: 14
					color: Qt.alpha(Theme.text, 0.05)
					border { width: modelData.urgency === NotificationUrgency.Critical ? 1.5 : 0; color: Theme.warning }
					Column {
						id: words
						x: 12; y: 10
						width: parent.width - 52
						spacing: 3
						Text { width: parent.width; wrapMode: Text.Wrap; text: one.modelData.summary; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
						Text { visible: text !== ""; width: parent.width; wrapMode: Text.Wrap; maximumLineCount: 6; elide: Text.ElideRight; textFormat: Text.StyledText; text: one.modelData.body; color: Theme.textDim; font.pixelSize: 12 }
						Text { text: Notifs.when(one.modelData); color: Qt.alpha(Theme.textDim, 0.8); font.pixelSize: 10 }
						Flow {
							visible: one.modelData.actions.length > 0
							width: parent.width
							spacing: 6
							topPadding: 4
							Repeater {
								model: one.modelData.actions
								PillButton { required property var modelData; height: 28; text: modelData.text; onClicked: modelData.invoke() }
							}
						}
					}
					Rectangle {
						anchors { right: parent.right; top: parent.top; margins: 6 }
						width: 28; height: 28; radius: 14
						color: Qt.alpha(Theme.text, oneHit.containsMouse ? 0.12 : 0)
						Icon { anchors.centerIn: parent; name: "close"; size: 12 }
						MouseArea { id: oneHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Notifs.dismiss(one.modelData) }
					}
				}
			}
		}
	}
}
