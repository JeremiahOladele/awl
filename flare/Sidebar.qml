import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

// The side panel: workspaces, pinned tabs, islands and tabs, New tab, what's playing, and along its
// foot Flare's tools (performance, extensions, passwords, downloads, settings). Drag its right edge
// to resize it; drag it far enough left (or use the button in the title row) and it shrinks to a
// slit of site icons, with New tab under them. Click the slit's empty space to bring the full list back.
Rectangle {
	id: root
	color: Fl.side
	radius: 12
	signal newTab
	signal tool(string name) // a button along the foot
	property string openTool // the one whose panel is open
	property var sel: []
	property var music
	signal newWorkspace
	signal editWorkspace(string id)

	property bool narrow: false // the window is small (a split-screen spot): slim, whatever the setting
	property bool wideAnyway: false // asked for in a small window
	onNarrowChanged: wideAnyway = false
	readonly property bool slim: narrow ? !wideAnyway : Fl.s("slim")
	width: slim ? 60 : Math.max(192, Math.min(280, Fl.s("sbW")))
	function toggle(): void { if (narrow) wideAnyway = !wideAnyway; else Fl.set("slim", !Fl.s("slim")); }
	readonly property var tools: [
		{ id: "perf", icon: "gauge", tip: "Performance limits: " + Fl.levels[Fl.levelIndex].name + (Fl.gaming && Fl.s("level") !== Fl.levelIndex ? " (game mode)" : "") },
		{ id: "ext", icon: "puzzle", tip: "Extensions" },
		{ id: "passwords", icon: "key", tip: "Passwords" },
		{ id: "downloads", icon: "download", tip: "Downloads (Ctrl+J)" },
		{ id: "settings", icon: "gear", tip: "Settings (Ctrl+,)" }
	]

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
		anchors { fill: parent; leftMargin: 8; rightMargin: 8; topMargin: 10; bottomMargin: 8 }
		spacing: 8

		// workspaces: the one you're in by name, the others as dots of their colour
		Item {
			Layout.fillWidth: true
			implicitHeight: Math.max(26, dots.height)
			readonly property var cur: { Fl.rev; return Fl.ws(); }
			id: wsHead
			Ico { id: wsIco; x: 5; y: 5; d: Fl.wsIcons[wsHead.cur.icon] || Fl.wsIcons.star; size: 16; color: wsHead.cur.color }
			Text {
				anchors { left: wsIco.right; leftMargin: 9; right: dots.left; rightMargin: 6 }
				height: 26
				verticalAlignment: Text.AlignVCenter
				elide: Text.ElideRight
				text: wsHead.cur.name
				color: Fl.soft
				font.pixelSize: 13
				font.weight: Font.DemiBold
			}
			MouseArea {
				anchors { left: parent.left; right: dots.left; top: parent.top }
				height: 26
				acceptedButtons: Qt.LeftButton | Qt.RightButton
				onClicked: { wsMenu.target = Fl.st.ws; wsMenu.popup(); }
			}
			Flow {
				id: dots
				anchors.right: parent.right
				readonly property var others: { Fl.rev; return Fl.st.workspaces.filter(w => w.id !== Fl.st.ws).map(w => w.id); }
				width: Math.min(others.length, 4) * 20 + 24
				layoutDirection: Qt.LeftToRight
				Repeater {
					model: dots.others
					Item {
						id: dot
						required property string modelData
						readonly property var w: Fl.wsById(modelData)
						width: 20; height: 26
						Rectangle { anchors.centerIn: parent; width: dotHit.containsMouse ? 12 : 8; height: width; radius: width / 2; color: dot.w ? dot.w.color : Fl.dim; Behavior on width { NumberAnimation { duration: 110 } } }
						MouseArea {
							id: dotHit
							anchors.fill: parent
							hoverEnabled: true
							cursorShape: Qt.PointingHandCursor
							acceptedButtons: Qt.LeftButton | Qt.RightButton
							onClicked: m => { if (m.button === Qt.RightButton) { wsMenu.target = dot.modelData; wsMenu.popup(); } else Fl.switchWs(dot.modelData); }
						}
						Tip { visible: dotHit.containsMouse; text: dot.w ? dot.w.name : "" }
					}
				}
				Btn { width: 24; height: 26; radius: 7; icon: "plus"; iconSize: 12; tint: Fl.muted; tip: "New workspace"; onClicked: root.newWorkspace() }
			}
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
					height: 40
					radius: 10
					color: active ? Qt.rgba(1, 1, 1, 0.12) : tileHit.containsMouse ? Qt.rgba(1, 1, 1, 0.08) : Fl.panel
					border.width: 1
					border.color: active ? Fl.accent : Qt.rgba(1, 1, 1, 0.08)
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
		Rectangle { visible: root.pinnedIds.length > 0; Layout.fillWidth: true; implicitHeight: 1; color: Fl.line }
		Item {
		id: listRoom
		Layout.fillWidth: true
		Layout.fillHeight: true
		Flickable {
			id: listFlick
			width: parent.width
			height: Math.min(contentHeight, parent.height - 38)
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
			}
		}
		// New tab: under the last tab, and still in reach when the list is longer than the panel
		Rectangle {
			y: listFlick.height + 2
			width: parent.width
			height: 36
			radius: 9
			color: newHit.containsMouse ? Qt.rgba(1, 1, 1, 0.05) : "transparent"
			Ico { x: 10; anchors.verticalCenter: parent.verticalCenter; d: Fl.icons.plus; size: 16; color: Fl.muted }
			Text { x: 37; anchors.verticalCenter: parent.verticalCenter; text: "New tab"; color: Fl.muted; font.pixelSize: 13 }
			MouseArea { id: newHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.newTab() }
			Tip { visible: newHit.containsMouse; text: "New tab (Ctrl+T)" }
		}
		}

		// what's playing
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
		}
		// Flare's tools
		Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Fl.line }
		RowLayout {
			Layout.fillWidth: true
			spacing: 0
			Repeater {
				model: root.tools
				Item {
					required property var modelData
					Layout.fillWidth: true
					implicitHeight: 34
					Btn {
						anchors.centerIn: parent
						icon: parent.modelData.icon
						iconSize: 17
						plate: root.openTool === parent.modelData.id
						on: plate
						tint: plate ? Fl.text : Fl.muted
						tip: parent.modelData.tip
						onClicked: root.tool(parent.modelData.id)
					}
				}
			}
		}
	}

	// resize grip
	MouseArea {
		visible: !root.slim
		width: 8
		anchors { left: parent.right; top: parent.top; bottom: parent.bottom } // the gap beside the page
		hoverEnabled: true
		cursorShape: Qt.SizeHorCursor
		property real startX
		property real startW
		onPressed: m => { startX = mapToGlobal(m.x, 0).x; startW = Fl.st.settings.sbW; }
		onPositionChanged: m => {
			if (!pressed) return;
			const raw = startW + (mapToGlobal(m.x, 0).x - startX) / Fl.s("uiScale");
			if (raw < 140) { Fl.st.settings.sbW = startW; root.toggle(); return; }
			Fl.st.settings.sbW = Math.round(Math.max(192, Math.min(280, raw)));
			Fl.rev++;
		}
		onReleased: Fl.save()
		Rectangle { anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; bottom: parent.bottom; margins: 14 } width: 2; radius: 1; color: parent.containsMouse || parent.pressed ? Fl.accent : "transparent" }
	}

	// ---------------------------------------------------------------- slim strip
	Item {
		visible: root.slim
		anchors.fill: parent
		MouseArea { anchors.fill: parent; onClicked: root.toggle() }
		// short windows (a corner of the screen) keep only some of the tools
		readonly property var some: height > 520 ? root.tools : height > 380 ? root.tools.slice(3) : []
		Flickable {
			id: slimFlick
			y: 10
			width: parent.width
			height: Math.min(contentHeight, slimNew.lowest - y - 4)
			boundsBehavior: Flickable.StopAtBounds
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
						width: 44; height: 38; radius: 10
						color: active ? Qt.rgba(1, 1, 1, 0.1) : stHit.containsMouse ? Qt.rgba(1, 1, 1, 0.05) : "transparent"
						Rectangle { visible: st.isl !== null; x: 1; y: 10; width: 3; height: 18; radius: 1.5; color: st.isl ? st.isl.color : "transparent" }
						Favicon { anchors.centerIn: parent; size: 20; tab: st.tab }
						MouseArea {
							id: stHit
							anchors.fill: parent
							hoverEnabled: true
							acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
							onClicked: m => m.button === Qt.RightButton ? tabMenu.show(st.modelData) : m.button === Qt.MiddleButton ? Fl.closeTab(st.modelData) : Fl.activate(st.modelData)
						}
						Tip { visible: stHit.containsMouse; text: st.tab ? st.tab.title : "" }
					}
				}
			}
		}
		// New tab: under the last tab, or above the tools when there are many
		Btn {
			id: slimNew
			readonly property real lowest: slimTools.y - height - 6
			anchors.horizontalCenter: parent.horizontalCenter
			y: slimFlick.y + slimFlick.height + 4
			width: 44; height: 38; radius: 10
			icon: "plus"; iconSize: 17; tint: Fl.muted
			tip: "New tab (Ctrl+T)"
			onClicked: root.newTab()
		}
		Column {
			id: slimTools
			anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 8 }
			Rectangle { visible: parent.parent.some.length > 0; width: 28; height: 1; color: Fl.line; anchors.horizontalCenter: parent.horizontalCenter }
			Item { visible: parent.parent.some.length > 0; width: 1; height: 5 }
			Repeater {
				model: parent.parent.some
				Btn {
					required property var modelData
					icon: modelData.icon
					iconSize: 17
					plate: root.openTool === modelData.id
					on: plate
					tint: plate ? Fl.text : Fl.muted
					tip: modelData.tip
					onClicked: root.tool(modelData.id)
				}
			}
		}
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
		MItem { text: "Select"; visible: !root.slim; height: visible ? implicitHeight : 0; onTriggered: root.toggleSel(tabMenu.target) }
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
