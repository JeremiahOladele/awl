import Quickshell
import Quickshell.Io
import QtQuick

// Find apps, look at one, and install, update or delete it. The work is done by scripts/store.py.
AwlWindow {
	canSplit: true
	id: root
	title: "Installer"

	readonly property var groups: [
		{ id: "", name: "All apps", icon: "grid" },
		{ id: "installed", name: "Installed", icon: "check" },
		{ id: "updates", name: "Updates", icon: "restart" },
		{ id: "chat", name: "Chat" },
		{ id: "music", name: "Music" },
		{ id: "video", name: "Video" },
		{ id: "games", name: "Games" },
		{ id: "web", name: "Web" },
		{ id: "art", name: "Pictures" },
		{ id: "office", name: "Office" },
		{ id: "code", name: "Coding" },
		{ id: "learn", name: "Learning" },
		{ id: "tools", name: "Tools" }
	]
	property var group: groups[0]
	property bool asGrid: true
	property int limit: 120

	// ---- The engine ----
	property var apps: []
	property int total: 0
	property bool ready: false
	property var details: null  // the app being looked at
	property real size: -1      // its download; -1 = not known yet, 0 = could not be found out
	property var job: null      // what is being installed, updated or deleted
	readonly property bool busy: job !== null && !job.ended
	property int asked: 0

	function tell(message: var): void { engine.write(JSON.stringify(message) + "\n"); }
	function find(): void {
		asked++;
		tell({ k: "find", text: field.text, group: group.id, limit, n: asked });
	}
	function look(id: string): void {
		size = -1;
		if (job?.ended) job = null;
		tell({ k: "show", id });
	}
	function back(): void {
		details = null;
		tell({ k: "back" });
		field.forceActiveFocus();
	}
	function again(): void { // a new search starts from the top
		limit = 120;
		grid.positionViewAtBeginning();
		list.positionViewAtBeginning();
		find();
	}

	Process {
		id: engine
		running: true
		stdinEnabled: true
		command: ["python3", Quickshell.shellPath("scripts/store.py")]
		onStarted: root.find()
		stdout: SplitParser {
			onRead: line => {
				const m = JSON.parse(line);
				if (m.t === "found") {
					if (m.n !== root.asked) return;
					root.total = m.total;
					root.apps = m.apps;
				} else if (m.t === "ready") {
					root.ready = true;
					const want = Quickshell.env("AWL_SHOW"); // opened from Settings on one app
					if (want) root.tell({ k: "pick", what: want });
				}
				else if (m.t === "details") root.details = m.app;
				else if (m.t === "size") { if (m.id === root.details?.id) root.size = m.size; }
				else if (m.t === "job") root.job = m;
			}
		}
	}
	Component.onCompleted: field.forceActiveFocus()

	// ---- Finding ----
	Item {
		id: browse
		anchors { fill: parent; topMargin: 14; leftMargin: 18; rightMargin: 18 }
		opacity: root.details ? 0 : 1
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(180) } }

		Row {
			id: bar
			spacing: 10
			z: 2
			Rectangle {
				width: 320
				height: 42
				radius: 21
				color: Qt.alpha(Theme.text, 0.09)
				border { width: 1; color: Qt.alpha(Theme.text, field.activeFocus ? 0.28 : 0.14) }
				Icon { id: lens; anchors { left: parent.left; leftMargin: 15; verticalCenter: parent.verticalCenter } name: "search"; size: 17; color: Theme.textDim }
				TextInput {
					id: field
					anchors { left: lens.right; leftMargin: 11; right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
					color: Theme.text
					selectionColor: Qt.alpha(Theme.slider, 0.6)
					font.pixelSize: 14
					clip: true
					selectByMouse: true
					onTextChanged: typing.restart()
					onAccepted: if (root.apps.length > 0) root.look(root.apps[0].id)
					Keys.onEscapePressed: menu.open ? menu.open = false : clear()
					Text { visible: field.text === ""; text: "Search for an app"; color: Theme.textDim; font: field.font }
					Timer { id: typing; interval: 70; onTriggered: root.again() }
				}
			}
			// Which kind of apps
			Rectangle {
				id: menu
				property bool open: false
				width: 168
				height: 42
				radius: 21
				color: Qt.alpha(Theme.text, over.containsMouse || open ? 0.16 : 0.09)
				border { width: 1; color: Qt.alpha(Theme.text, 0.14) }
				Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
				Text {
					anchors { left: parent.left; leftMargin: 18; right: arrow.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
					text: root.group.name
					elide: Text.ElideRight
					color: Theme.text
					font.pixelSize: 14
				}
				Icon {
					id: arrow
					anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
					name: "down"
					size: 15
					rotation: menu.open ? 180 : 0
					Behavior on rotation { NumberAnimation { duration: Theme.ms(200) } }
				}
				MouseArea {
					id: over
					anchors.fill: parent
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onClicked: menu.open = !menu.open
				}
				Rectangle {
					y: parent.height + 8
					width: 200
					height: menu.open ? choices.height + 12 : 0
					visible: height > 0
					clip: true
					radius: 18
					color: Qt.alpha(Theme.deep, 0.98)
					border { width: 1; color: Qt.alpha(Theme.text, 0.2) }
					Behavior on height { NumberAnimation { duration: Theme.ms(220); easing.type: Easing.OutCubic } }
					Column {
						id: choices
						x: 6
						y: 6
						width: parent.width - 12
						Repeater {
							model: root.groups
							Rectangle {
								id: choice
								required property var modelData
								width: choices.width
								height: 32
								radius: 12
								color: Qt.alpha(Theme.text, pick.containsMouse ? 0.14 : root.group.id === modelData.id ? 0.08 : 0)
								Text {
									anchors { left: parent.left; leftMargin: 12; verticalCenter: parent.verticalCenter }
									text: choice.modelData.name
									color: Theme.text
									font { pixelSize: 13; weight: root.group.id === choice.modelData.id ? Font.DemiBold : Font.Normal }
								}
								MouseArea {
									id: pick
									anchors.fill: parent
									hoverEnabled: true
									cursorShape: Qt.PointingHandCursor
									onClicked: {
										root.group = choice.modelData;
										menu.open = false;
										root.again();
									}
								}
							}
						}
					}
				}
			}
		}
		MouseArea { // a click elsewhere closes the list
			anchors.fill: parent
			z: 1
			enabled: menu.open
			onClicked: menu.open = false
		}

		Rectangle { // grid or list
			anchors { right: parent.right; top: parent.top }
			width: 84
			height: 42
			radius: 21
			color: Qt.alpha(Theme.text, 0.09)
			border { width: 1; color: Qt.alpha(Theme.text, 0.14) }
			Rectangle {
				x: root.asGrid ? 4 : 42
				y: 4
				width: 38
				height: 34
				radius: 17
				color: Qt.alpha(Theme.text, 0.18)
				Behavior on x { NumberAnimation { duration: Theme.ms(200); easing.type: Easing.OutCubic } }
			}
			component View: Item {
				property alias icon: drawn.name
				property bool gives
				y: 4
				width: 38
				height: 34
				Icon { id: drawn; anchors.centerIn: parent; size: 17; opacity: root.asGrid === parent.gives ? 1 : 0.55 }
				MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.asGrid = parent.gives }
			}
			View { x: 4; icon: "grid"; gives: true }
			View { x: 42; icon: "list"; gives: false }
		}

		Text {
			id: heading
			anchors { left: parent.left; leftMargin: 4; top: bar.bottom; topMargin: 16 }
			text: field.text ? `${root.total} ${root.total === 1 ? "result" : "results"}` : root.group.id === "" ? "Popular"
				: root.group.id === "installed" || root.group.id === "updates" ? root.group.name : "Popular in " + root.group.name
			color: Theme.text
			font { pixelSize: 15; weight: Font.DemiBold }
		}

		readonly property int columns: Math.max(1, Math.floor(width / 270))
		function more(view: Item): void {
			if (view.atYEnd && root.apps.length < root.total && root.apps.length >= root.limit) {
				root.limit += 120;
				root.find();
			}
		}
		GridView {
			id: grid
			anchors { left: parent.left; right: parent.right; rightMargin: -8; top: heading.bottom; topMargin: 10; bottom: parent.bottom }
			visible: root.asGrid
			clip: true
			boundsBehavior: Flickable.StopAtBounds
			cellWidth: Math.floor((width - 1) / browse.columns)
			cellHeight: 112
			bottomMargin: 12
			model: ScriptModel { values: root.asGrid ? root.apps : []; objectProp: "id" }
			onAtYEndChanged: browse.more(grid)
			delegate: StoreCard {
				width: grid.cellWidth - 8
				height: grid.cellHeight - 8
				job: root.job
				onClicked: root.look(modelData.id)
			}
		}
		ListView {
			id: list
			anchors.fill: grid
			anchors.rightMargin: 8
			visible: !root.asGrid
			clip: true
			boundsBehavior: Flickable.StopAtBounds
			spacing: 6
			bottomMargin: 12
			model: ScriptModel { values: root.asGrid ? [] : root.apps; objectProp: "id" }
			onAtYEndChanged: browse.more(list)
			delegate: StoreCard {
				row: true
				width: list.width
				height: 64
				job: root.job
				onClicked: root.look(modelData.id)
			}
		}
		PillButton {
			anchors { horizontalCenter: grid.horizontalCenter; top: nothing.bottom; topMargin: 14 }
			visible: nothing.visible && root.ready && field.text !== "" && root.group.id !== ""
			text: "Search all apps"
			onClicked: {
				root.group = root.groups[0];
				root.again();
			}
		}
		Text {
			id: nothing
			anchors.centerIn: grid
			visible: root.apps.length === 0
			text: !root.ready ? "Loading the catalog…" : root.group.id === "updates" && !field.text ? "Everything is up to date" : "No apps found"
			color: Theme.textDim
			font.pixelSize: 14
		}
	}

	StorePage {
		anchors { fill: parent; topMargin: 10; leftMargin: 18; rightMargin: 18 }
		app: root.details
		size: root.size
		job: root.job
		opacity: root.details ? 1 : 0
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(180) } }
		onBack: root.back()
		onAct: action => {
			root.job = null;
			root.tell({ k: "do", id: root.details.id, do: action });
		}
		onCancel: root.tell({ k: "cancel" })
	}
}
