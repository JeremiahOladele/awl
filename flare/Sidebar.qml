import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

// The side panel: workspaces, pinned tabs, islands and tabs, and a bottom row with what's
// playing and downloads. Drag its right edge to resize it; drag it far enough left (or use the
// button at the top) and it shrinks to a slit of site icons. Click the slit's empty space to bring
// the full list back.
Item {
	id: root
	property var sel: []
	property var music
	signal newWorkspace
	signal editWorkspace(string id)

	property bool narrow: false // the window is small (a split-screen spot): slim, whatever the setting
	readonly property bool slim: Fl.s("slim") || narrow
	width: slim ? 58 : Fl.s("sbW") + 8

	function toggleSel(id: string): void {
		const a = sel.slice();
		const i = a.indexOf(id);
		if (i >= 0) a.splice(i, 1); else a.push(id);
		sel = a;
	}
	Connections { target: Fl; function onRevChanged() { root.sel = root.sel.filter(id => Fl.wsOf(id) === Fl.ws()); } }

	readonly property var islandIds: {
		Fl.rev;
		const w = Fl.ws();
		return w.islands.filter(i => w.tabs.some(t => t.island === i.id && !t.pinned))
			.sort((a, b) => (b.pinned ? 1 : 0) - (a.pinned ? 1 : 0)).map(i => i.id);
	}
	readonly property var looseIds: { Fl.rev; return Fl.ws().tabs.filter(t => !t.island && !t.pinned).map(t => t.id); }
	readonly property var pinnedIds: { Fl.rev; return Fl.ws().tabs.filter(t => t.pinned).map(t => t.id); }

	// ---------------------------------------------------------------- full panel
	ColumnLayout {
		visible: !root.slim
		anchors { fill: parent; rightMargin: 8; leftMargin: 12; topMargin: 12; bottomMargin: 10 }
		spacing: 8

		// workspaces
		RowLayout {
			Layout.fillWidth: true
			spacing: 2
			Repeater {
				model: { Fl.rev; return Fl.st.workspaces.map(w => w.id); }
				Btn {
					required property string modelData
					readonly property var w: Fl.wsById(modelData)
					readonly property bool current: { Fl.rev; return Fl.st.ws === modelData; }
					path: w ? Fl.wsIcons[w.icon] || Fl.wsIcons.star : ""
					tint: current ? w.color : Fl.dim
					color: current ? Qt.rgba(1, 1, 1, 0.08) : hovered ? Qt.rgba(1, 1, 1, 0.05) : "transparent"
					tip: w ? w.name : ""
					onClicked: Fl.switchWs(modelData)
					onRightClicked: { wsMenu.target = modelData; wsMenu.popup(); }
				}
			}
			Btn { icon: "plus"; iconSize: 14; tint: Fl.muted; tip: "New workspace"; onClicked: root.newWorkspace() }
			Item { Layout.fillWidth: true }
			Btn { icon: "sidebar"; tint: Fl.muted; tip: "Shrink to icons (Ctrl+B)"; onClicked: Fl.set("slim", true) }
		}
		Text {
			text: { Fl.rev; return Fl.ws().name; }
			color: Fl.muted
			font.pixelSize: 12
			leftPadding: 4
		}

		// selection → island
		Rectangle {
			visible: root.sel.length > 0
			Layout.fillWidth: true
			height: 40
			radius: 12
			color: "#2a2236"
			border.width: 1
			border.color: Qt.alpha(Fl.accent, 0.35)
			RowLayout {
				anchors { fill: parent; leftMargin: 12; rightMargin: 4 }
				Text { Layout.fillWidth: true; text: root.sel.length + (root.sel.length === 1 ? " tab selected" : " tabs selected"); color: Fl.text; font.pixelSize: 12 }
				Rectangle {
					width: makeT.width + 20; height: 28; radius: 8; color: Fl.accent
					Text { id: makeT; anchors.centerIn: parent; text: "Make island"; color: Fl.accentInk; font.pixelSize: 12; font.weight: Font.Bold }
					MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { Fl.makeIsland(root.sel); root.sel = []; } }
				}
				Btn { width: 28; height: 28; icon: "close"; iconSize: 12; tint: Fl.muted; tip: "Cancel"; onClicked: root.sel = [] }
			}
		}

		// pinned tabs
		GridLayout {
			visible: root.pinnedIds.length > 0
			Layout.fillWidth: true
			columns: 4
			columnSpacing: 6
			rowSpacing: 6
			Repeater {
				model: root.pinnedIds
				Rectangle {
					id: tile
					required property string modelData
					readonly property var tab: Fl.view(modelData)
					readonly property bool active: { Fl.rev; return Fl.ws().active === modelData; }
					Layout.fillWidth: true
					height: 38
					radius: 10
					color: active ? Qt.rgba(1, 1, 1, 0.12) : tileHit.containsMouse ? Qt.rgba(1, 1, 1, 0.08) : Fl.panel
					border.width: 1
					border.color: active ? Qt.rgba(1, 1, 1, 0.2) : Fl.line
					Favicon { anchors.centerIn: parent; size: 20; tab: tile.tab }
					MouseArea {
						id: tileHit
						anchors.fill: parent
						hoverEnabled: true
						acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
						onClicked: m => m.button === Qt.RightButton ? tabMenu.show(tile.modelData) : m.button === Qt.MiddleButton ? Fl.closeTab(tile.modelData) : Fl.activate(tile.modelData)
					}
					Tip { visible: tileHit.containsMouse; text: tile.tab ? tile.tab.title : "" }
				}
			}
		}

		// islands and tabs
		Flickable {
			Layout.fillWidth: true
			Layout.fillHeight: true
			contentHeight: list.height
			clip: true
			boundsBehavior: Flickable.StopAtBounds
			ScrollBar.vertical: ScrollBar { width: 6; policy: ScrollBar.AsNeeded }
			Column {
				id: list
				width: parent.width
				spacing: 2
				Repeater {
					model: root.islandIds
					Item {
						id: blk
						required property string modelData
						readonly property var isl: { Fl.rev; return Fl.island(Fl.ws(), modelData); }
						readonly property var ids: { Fl.rev; return Fl.ws().tabs.filter(t => t.island === modelData && !t.pinned).map(t => t.id); }
						width: list.width
						height: col.height + 6
						function edit(): void { name.edit(); }
						Rectangle {
							x: 4; y: 7
							width: 4
							height: col.height - 12
							radius: 2
							color: blk.isl ? blk.isl.color : "transparent"
							MouseArea { id: barHit; anchors { fill: parent; margins: -4 } hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Fl.cycleIsland(blk.modelData) }
							Tip { visible: barHit.containsMouse; text: "Change colour" }
						}
						Column {
							id: col
							x: 12
							width: parent.width - 12
							Item {
								id: head
								width: parent.width
								height: 30
								MouseArea {
									id: headHit
									anchors.fill: parent
									hoverEnabled: true
									acceptedButtons: Qt.LeftButton | Qt.RightButton
									onClicked: m => m.button === Qt.RightButton ? islandMenu.show(blk.modelData) : Fl.islandSet(blk.modelData, "collapsed", !blk.isl.collapsed)
									onDoubleClicked: name.edit()
								}
								TextInput {
									id: name
									anchors { left: parent.left; leftMargin: 6; right: headTools.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
									text: blk.isl ? blk.isl.name : ""
									readOnly: !activeFocus
									enabled: false
									color: blk.isl ? blk.isl.color : Fl.text
									font.pixelSize: 12
									font.weight: Font.Bold
									font.letterSpacing: 0.4
									clip: true
									selectionColor: Qt.alpha(Fl.accent, 0.4)
									function edit(): void { enabled = true; forceActiveFocus(); selectAll(); }
									onEditingFinished: { if (enabled) Fl.islandSet(blk.modelData, "name", text.trim() || "Island"); enabled = false; }
									Keys.onEscapePressed: { text = blk.isl.name; enabled = false; }
								}
								Row {
									id: headTools
									anchors { right: parent.right; verticalCenter: parent.verticalCenter }
									spacing: 0
									Ico { visible: blk.isl && blk.isl.pinned; anchors.verticalCenter: parent.verticalCenter; d: Fl.icons.pin; size: 12; color: blk.isl ? blk.isl.color : Fl.muted }
									Text {
										visible: headHit.containsMouse
										anchors.verticalCenter: parent.verticalCenter
										text: blk.ids.length
										color: Fl.muted
										font.pixelSize: 11
										leftPadding: 6; rightPadding: 2
									}
									Btn {
										visible: headHit.containsMouse || hovered
										width: 24; height: 24; radius: 7; icon: "pin"; iconSize: 12; tint: Fl.muted
										tip: blk.isl && blk.isl.pinned ? "Unpin island" : "Pin island"
										onClicked: Fl.islandSet(blk.modelData, "pinned", !blk.isl.pinned)
									}
									Ico {
										anchors.verticalCenter: parent.verticalCenter
										d: Fl.icons.chevron; size: 14; color: Fl.muted
										rotation: blk.isl && blk.isl.collapsed ? -90 : 0
									}
									Item { width: 4; height: 1 }
								}
							}
							Text {
								visible: blk.isl && blk.isl.collapsed
								width: parent.width - 8
								leftPadding: 6
								bottomPadding: 4
								elide: Text.ElideRight
								text: { Fl.info; return blk.ids.map(id => (Fl.tab(id) || {}).title).join(" · "); }
								color: Fl.muted
								font.pixelSize: 12
							}
							Repeater {
								model: blk.isl && !blk.isl.collapsed ? blk.ids : []
								TabRow {
									required property string modelData
									tabId: modelData
									selecting: root.sel.length > 0
									selected: root.sel.includes(modelData)
									onToggleSelect: root.toggleSel(modelData)
									onMenu: tabMenu.show(modelData)
								}
							}
						}
					}
				}
				Repeater {
					model: root.looseIds
					TabRow {
						required property string modelData
						tabId: modelData
						selecting: root.sel.length > 0
						selected: root.sel.includes(modelData)
						onToggleSelect: root.toggleSel(modelData)
						onMenu: tabMenu.show(modelData)
					}
				}
				Rectangle {
					width: list.width
					height: 34
					radius: 9
					color: newHit.containsMouse ? Qt.rgba(1, 1, 1, 0.05) : "transparent"
					Ico { x: 9; anchors.verticalCenter: parent.verticalCenter; d: Fl.icons.plus; size: 14; color: Fl.muted }
					Text { x: 37; anchors.verticalCenter: parent.verticalCenter; text: "New tab"; color: Fl.muted; font.pixelSize: 13 }
					MouseArea { id: newHit; anchors.fill: parent; hoverEnabled: true; onClicked: Fl.newTab("", "home", "") }
				}
			}
		}

		// what's playing + downloads
		Rectangle { Layout.fillWidth: true; height: 1; color: Fl.line }
		RowLayout {
			Layout.fillWidth: true
			spacing: 2
			Rectangle {
				Layout.fillWidth: true
				height: 42
				radius: 10
				color: nowHit.containsMouse ? Qt.rgba(1, 1, 1, 0.05) : "transparent"
				Rectangle {
					id: art
					x: 6
					anchors.verticalCenter: parent.verticalCenter
					width: 28; height: 28; radius: 7
					color: Fl.s("src") === "sp" ? "#4ade80" : "#ff6b6b"
					clip: true
					Ico { anchors.centerIn: parent; d: Fl.icons.music; size: 14; color: "#14121c"; visible: !(root.music && root.music.art) }
					Image { anchors.fill: parent; source: root.music ? root.music.art : ""; fillMode: Image.PreserveAspectCrop; visible: status === Image.Ready }
				}
				Column {
					anchors { left: art.right; leftMargin: 10; right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
					Text { width: parent.width; elide: Text.ElideRight; text: root.music && root.music.song ? root.music.song : "Music"; color: Fl.text; font.pixelSize: 12; font.weight: Font.DemiBold }
					Text { width: parent.width; elide: Text.ElideRight; text: root.music && root.music.artist ? root.music.artist : (Fl.s("src") === "sp" ? "Spotify" : "YouTube Music"); color: Fl.muted; font.pixelSize: 11 }
				}
				MouseArea { id: nowHit; anchors.fill: parent; hoverEnabled: true; onClicked: Fl.set("music", !Fl.s("music")) }
				Tip { visible: nowHit.containsMouse; text: Fl.s("music") ? "Hide the music panel" : "Show the music panel" }
			}
			Btn {
				visible: root.music && root.music.song !== ""
				width: 30; height: 30; iconSize: 14; filled: true
				icon: root.music && root.music.playing ? "pause" : "play"
				tip: root.music && root.music.playing ? "Pause" : "Play"
				onClicked: root.music.toggle()
			}
			Btn { width: 30; height: 30; icon: "download"; iconSize: 16; tint: Fl.muted; tip: "Downloads (Ctrl+J)"; onClicked: Fl.openDownloads() }
			Btn { width: 30; height: 30; icon: "gear"; iconSize: 16; tint: Fl.muted; tip: "Settings (Ctrl+,)"; onClicked: Fl.openSettings() }
		}
	}

	// resize grip
	MouseArea {
		visible: !root.slim
		width: 8
		anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
		hoverEnabled: true
		cursorShape: Qt.SizeHorCursor
		property real startX
		property real startW
		onPressed: m => { startX = mapToGlobal(m.x, 0).x; startW = Fl.st.settings.sbW; }
		onPositionChanged: m => {
			if (!pressed) return;
			const raw = startW + mapToGlobal(m.x, 0).x - startX;
			if (raw < 150) { Fl.st.settings.sbW = startW; Fl.set("slim", true); return; }
			Fl.st.settings.sbW = Math.round(Math.max(220, Math.min(460, raw)));
			Fl.rev++;
		}
		onReleased: Fl.save()
		Rectangle { anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; bottom: parent.bottom; margins: 14 } width: 2; radius: 1; color: parent.containsMouse || parent.pressed ? Fl.accent : "transparent" }
	}

	// ---------------------------------------------------------------- slim strip
	Item {
		visible: root.slim
		anchors.fill: parent
		MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Fl.set("slim", false) }
		Flickable {
			anchors { fill: parent; topMargin: 10; bottomMargin: 40 }
			contentHeight: slimCol.height
			clip: true
			interactive: contentHeight > height
			Column {
				id: slimCol
				width: parent.width
				spacing: 4
				Repeater {
					model: { Fl.rev; return Fl.st.workspaces.map(w => w.id); }
					Btn {
						required property string modelData
						readonly property var w: Fl.wsById(modelData)
						readonly property bool current: { Fl.rev; return Fl.st.ws === modelData; }
						anchors.horizontalCenter: parent.horizontalCenter
						path: w ? Fl.wsIcons[w.icon] || Fl.wsIcons.star : ""
						tint: current ? w.color : Fl.dim
						color: current ? Qt.rgba(1, 1, 1, 0.08) : hovered ? Qt.rgba(1, 1, 1, 0.05) : "transparent"
						tip: w ? w.name : ""
						onClicked: Fl.switchWs(modelData)
					}
				}
				Rectangle { width: 28; height: 1; color: Fl.line; anchors.horizontalCenter: parent.horizontalCenter }
				Repeater {
					model: { Fl.rev; const w = Fl.ws(); return w.tabs.filter(t => t.pinned).concat(w.tabs.filter(t => !t.pinned)).map(t => t.id); }
					Rectangle {
						id: st
						required property string modelData
						readonly property var tab: Fl.view(modelData)
						readonly property var isl: { Fl.rev; return tab ? Fl.island(Fl.ws(), tab.island) : null; }
						readonly property bool active: { Fl.rev; return Fl.ws().active === modelData; }
						anchors.horizontalCenter: parent.horizontalCenter
						width: 38; height: 38; radius: 10
						color: active ? Qt.rgba(1, 1, 1, 0.1) : stHit.containsMouse ? Qt.rgba(1, 1, 1, 0.05) : "transparent"
						Rectangle { visible: st.isl !== null; x: 1; y: 10; width: 3; height: 18; radius: 1.5; color: st.isl ? st.isl.color : "transparent" }
						Favicon { anchors.centerIn: parent; size: 20; tab: st.tab }
						MouseArea {
							id: stHit
							anchors.fill: parent
							hoverEnabled: true
							acceptedButtons: Qt.LeftButton | Qt.MiddleButton
							onClicked: m => m.button === Qt.MiddleButton ? Fl.closeTab(st.modelData) : Fl.activate(st.modelData)
						}
						Tip { visible: stHit.containsMouse; text: st.tab ? st.tab.title : "" }
					}
				}
			}
		}
		Ico { anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 14 } d: Fl.icons.chevronRight; size: 16; color: Fl.muted }
		Rectangle { anchors { right: parent.right; top: parent.top; bottom: parent.bottom } width: 1; color: Fl.line }
	}

	// ---------------------------------------------------------------- menus
	component MItem: MenuItem {
		id: mi
		implicitHeight: 32
		contentItem: Text { text: mi.text; color: mi.enabled ? Fl.text : Fl.dim; font.pixelSize: 13; leftPadding: 4; verticalAlignment: Text.AlignVCenter }
		background: Rectangle { color: mi.highlighted ? Fl.raised : "transparent"; radius: 6 }
		arrow: Ico { visible: mi.subMenu; x: mi.width - width - 8; anchors.verticalCenter: parent.verticalCenter; d: Fl.icons.chevronRight; size: 12; color: Fl.muted }
	}
	component FMenu: Menu {
		padding: 5
		background: Rectangle { implicitWidth: 210; color: Fl.panel; radius: 10; border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.1) }
		delegate: MItem {}
	}

	FMenu {
		id: tabMenu
		property string target
		readonly property var t: { Fl.rev; return target ? Fl.tab(target) : null; }
		function show(id: string): void { target = id; popup(); }
		MItem { text: tabMenu.t && tabMenu.t.pinned ? "Unpin" : "Pin"; onTriggered: Fl.pinTab(tabMenu.target) }
		FMenu {
			id: toIsland
			title: "Move to island"
			Instantiator {
				model: root.islandIds
				delegate: MItem {
					required property string modelData
					text: { Fl.rev; return (Fl.island(Fl.ws(), modelData) || {}).name || ""; }
					onTriggered: Fl.toIsland(tabMenu.target, modelData)
				}
				onObjectAdded: (i, o) => toIsland.insertItem(i, o)
				onObjectRemoved: (i, o) => toIsland.removeItem(o)
			}
			MItem { text: "New island"; onTriggered: Fl.makeIsland([tabMenu.target]) }
		}
		MItem { text: "Take out of island"; visible: tabMenu.t && tabMenu.t.island !== ""; height: visible ? implicitHeight : 0; onTriggered: Fl.moveOut(tabMenu.target) }
		MItem { text: "Send to sidebar"; visible: tabMenu.t && tabMenu.t.kind === "web"; height: visible ? implicitHeight : 0; onTriggered: Fl.toSidebar(tabMenu.target) }
		MItem { text: "Duplicate"; onTriggered: Fl.duplicate(tabMenu.target) }
		MItem { text: "Close tab"; onTriggered: Fl.closeTab(tabMenu.target) }
	}
	FMenu {
		id: islandMenu
		property string target
		readonly property var isl: { Fl.rev; return target ? Fl.island(Fl.ws(), target) : null; }
		function show(id: string): void { target = id; popup(); }
		MItem { text: "Rename"; onTriggered: renameLater.start() }
		MItem { text: "Change colour"; onTriggered: Fl.cycleIsland(islandMenu.target) }
		MItem { text: islandMenu.isl && islandMenu.isl.pinned ? "Unpin island" : "Pin island"; onTriggered: Fl.islandSet(islandMenu.target, "pinned", !islandMenu.isl.pinned) }
		MItem { text: "Ungroup"; onTriggered: Fl.ungroup(islandMenu.target) }
		MItem { text: "Close island"; onTriggered: Fl.closeIsland(islandMenu.target) }
	}
	// after the menu has closed, start editing that island's name
	Timer {
		id: renameLater
		interval: 50
		onTriggered: root.editIsland(islandMenu.target)
	}
	property string editing
	function editIsland(id: string): void { editing = id; editing = ""; }
	onEditingChanged: if (editing) for (let i = 0; i < list.children.length; i++) {
		const c = list.children[i];
		if (c.modelData === editing && c.edit) { c.edit(); break; }
	}
	FMenu {
		id: wsMenu
		property string target
		MItem { text: "Edit"; onTriggered: root.editWorkspace(wsMenu.target) }
		MItem { text: "Delete workspace"; enabled: Fl.st.workspaces.length > 1; onTriggered: Fl.deleteWs(wsMenu.target) }
	}
	Connections {
		target: Fl
		function onIslandMade(id) { renameLater.stop(); root.editing = id; root.editing = ""; }
	}
}
