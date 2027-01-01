import Quickshell
import Quickshell.Widgets
import Quickshell.Wayland
import QtQuick

// The start menu: grows up out of the middle of the bottom border. `glass` is the shape it adds.
// It lists apps and files (from Files Plus, most used first), or awl's own tools once ">" is typed.
// The wallpaper tool takes over the whole panel.
Item {
	id: root
	property bool open: false
	readonly property Item searchField: field // the tour points at it
	signal closed

	property real reach: open ? 1 : 0
	Behavior on reach { NumberAnimation { duration: Theme.ms(380); easing.type: root.open ? Easing.OutQuint : Easing.InOutCubic } }

	readonly property rect glass: reach <= 0 ? Qt.rect(0, 0, 0, 0)
		: Qt.rect(x, y, width, parent.height - y + Theme.rounding * 2)

	readonly property bool choosing: Ui.menuPage === "wallpaper"
	readonly property bool compressing: Ui.menuPage === "compress"
	readonly property bool converting: Ui.menuPage === "convert"
	readonly property bool looking: Ui.menuPage === "search"
	readonly property bool clipping: Ui.menuPage === "clipboard"
	readonly property bool summing: Ui.menuPage === "calc"
	readonly property bool paged: choosing || compressing || converting || looking || clipping || summing
	readonly property bool commanding: field.text.startsWith(">")

	readonly property var tools: [
		{ tool: true, name: "Calculator", about: "Work out sums, percentages and more", icon: "calculator", run: () => { Ui.menuPage = "calc"; } },
		{ tool: true, name: "Convert", about: "Units, currencies and file types", icon: "convert", run: () => { Ui.menuPage = "convert"; } },
		{ tool: true, name: "Clipboard", about: "What you copied, emoji and symbols (Super+V)", icon: "copy", run: () => { Ui.menuPage = "clipboard"; } },
		{ tool: true, name: "Compress", about: "Make files and folders smaller", icon: "compress", run: () => { Ui.menuPage = "compress"; } },
		{ tool: true, name: "Quick search", about: "Google's AI overview, top pages and pictures", icon: "globe", run: () => { Ui.menuPage = "search"; } },
		{ tool: true, name: "Wallpaper", about: "Change the background", icon: "picture", run: () => { Ui.menuPage = "wallpaper"; } },
		{ tool: true, name: "Config", about: "Size, glass and animations of awl", icon: "sliders", run: () => root.openConfig() }
	]
	function findTools(text: string): var {
		const want = text.slice(1).trim().toLowerCase();
		// The ones that work first
		const found = tools.filter(t => t.name.toLowerCase().includes(want));
		return found.filter(t => t.run).concat(found.filter(t => !t.run));
	}
	// Files Plus answers about files; it starts the first time the menu opens and stays.
	property bool everOpened: false
	Loader { id: filesLoader; active: root.everOpened; sourceComponent: FilesBackend {} }
	property var files: []
	onFilesChanged: Qt.callLater(() => { if (!list) return; list.currentIndex = 0; list.positionViewAtBeginning(); })
	property int asked: 0
	Timer {
		id: askFiles
		interval: 140
		onTriggered: {
			const q = field.text.trim(), b = filesLoader.item, n = ++root.asked;
			if (!q || root.commanding || !b || !b.ready || q.length < 2) { root.files = []; return; }
			b.ask("list", { query: q, limit: 6 }, m => { if (n === root.asked) root.files = (m.files ?? []).map(f => Object.assign({ file: true }, f)); });
		}
	}
	readonly property var results: {
		// A sum typed here is worked out at once: Enter copies the answer
		const total = Calc.quick(field.text.replace(/^>/, ""));
		const answer = total ? [{ tool: true, name: "= " + total.pretty, about: `${total.text} · Enter copies the answer`, icon: "calculator", more: "Open calculator",
			run: () => { Calc.keep(total.text, total.value); Calc.copy(total.value); root.closed(); },
			also: () => { Calc.start = total.text; Ui.menuPage = "calc"; } }] : [];
		if (commanding) return answer.concat(findTools(field.text));
		// saved workspaces by name: opening one brings back every app where it was
		const spaces = Workspaces.match(field.text).map(w => ({ tool: true, name: w.name, icon: "grid",
			about: "Workspace · " + w.windows + (w.windows === 1 ? " window: " : " windows: ") + w.apps.join(", "),
			run: () => { Workspaces.open(w.name, w.file); root.closed(); } }));
		const apps = spaces.concat(Apps.match(field.text));
		// Last of all, looking it up on the web (first when nothing else matches)
		const typed = field.text.trim();
		const sums = typed.length >= 4 && "calculator".startsWith(typed.toLowerCase()) ? tools.slice(0, 1) : [];
		const web = typed.length >= 2 ? [{ tool: true, web: true, name: `Search the web for “${typed}”`, about: "Google's AI overview, top pages and pictures", icon: "globe",
			run: () => { Search.find(typed); Ui.menuPage = "search"; } }] : [];
		// Settings that fit what was typed ("default apps" → Settings › Default apps), from Places.qml
		const places = Places.match(typed, 3).map(p => ({ tool: true, place: true, name: p.title, about: p.place, icon: p.icon,
			run: () => root.openPlace(p) }));
		// An app whose name has a word starting with what was typed comes first; then the settings, then the files
		const q = typed.toLowerCase();
		const strong = apps.some(a => (a.name ?? "").toLowerCase().split(/[\s-]+/).some(w => w.startsWith(q)));
		// (a date or a version could be read as a sum too: its answer goes after what was found)
		const first = total?.sure ? answer : [], last = (total && !total.sure ? answer : []).concat(web);
		if (!files.length) return first.concat(sums, strong ? apps.slice(0, 3).concat(places, apps.slice(3)) : places.concat(apps), last);
		return first.concat(sums, strong ? apps.slice(0, 3).concat(places, files) : places.concat(files, apps.slice(0, 3)), last);
	}
	function fileAbout(f: var): string {
		if (f.snippet && f.snippet !== "It looks like what you searched for") return f.snippet.replace(/\[\[|\]\]/g, "");
		const where = f.path.slice(0, f.path.lastIndexOf("/")).replace(Quickshell.env("HOME"), "~");
		return [where, FilesLook.size(f.size), f.last ? "opened " + FilesLook.when(f.last) : ""].filter(x => x).join(" · ");
	}
	// Enter opens a file in Files Plus's viewer; Shift+Enter shows it in Files Plus
	function openFile(f: var, show: bool): void {
		Quickshell.execDetached([Quickshell.shellPath("scripts/files-plus"), show ? "show" : "open", f.path]);
		closed();
	}
	// A place found by the search (Places.qml): the Settings page or Config tab, the one already open
	// turned to it, or the top-right panel's tab
	function openPlace(p: var): void {
		if (p.kind === "pocket") {
			const screen = Ui.menuScreen;
			closed();
			Ui.pocketTab = p.tab;
			Ui.pocketScreen = screen;
			return;
		}
		const settings = p.kind === "settings";
		const file = Quickshell.shellPath(settings ? "SettingsApp.qml" : "Config.qml");
		const open = ToplevelManager.toplevels.values.find(w => w.appId === (settings ? "awl-settings" : "awl-config"));
		if (open) {
			Quickshell.execDetached(["qs", "-p", file, "ipc", "call"].concat(settings ? ["settings", "go", p.page, p.card] : ["config", "go", p.tab]));
			Windows.focus(open, true);
		} else {
			Quickshell.execDetached({ command: ["qs", "-p", file], environment: settings ? { AWL_PAGE: p.page, AWL_FLASH: p.card } : { AWL_CONFIG_TAB: p.tab } });
		}
		closed();
	}
	function openConfig(): void {
		const open = ToplevelManager.toplevels.values.find(w => w.appId === "awl-config");
		if (open) Windows.focus(open, true);
		else Quickshell.execDetached(["qs", "-p", Quickshell.shellPath("Config.qml")]);
		closed();
	}

	width: Math.min(choosing ? 1240 : looking ? 940 : compressing || converting || summing ? 760 : clipping ? 660 : 620, parent.width - Theme.dock - 80)
	height: Math.min(choosing ? 256 : compressing ? 520 : converting ? 580 : summing ? 500 : looking ? 680 : clipping ? 620 : files.length ? 580 : 400, parent.height * (looking || clipping ? 0.84 : 0.76))
	component Resize: NumberAnimation { duration: Theme.ms(360); easing.type: Easing.OutCubic }
	Behavior on width { enabled: root.reach === 1; Resize {} }
	Behavior on height { enabled: root.reach === 1; Resize {} }
	x: Math.round((parent.width + Theme.sides.l - Theme.sides.r - width) / 2)
	y: parent.height - Theme.sides.b - height * reach
	visible: reach > 0

	onOpenChanged: if (open) {
		everOpened = true;
		Workspaces.refresh();
		rested = null;
		files = [];
		field.clear();
		list.currentIndex = 0;
		list.positionViewAtBeginning();
		if (!paged) field.forceActiveFocus();
	}

	// The cursor over a row highlights it. Opened from the bottom edge, whatever is under the cursor counts;
	// opened with a key, only once the cursor itself moves: a row that slides under a resting cursor (the
	// menu growing in, or changing height with the search) says it moved too, so its place on the screen is compared.
	property var rested: null // where the cursor was last seen, in the window
	function pointed(index: int, at: point): void {
		if (!Ui.menuByEdge) {
			const from = rested;
			if (from && Math.abs(at.x - from.x) + Math.abs(at.y - from.y) < 3) return;
			rested = at;
			if (!from) return;
		}
		list.currentIndex = index;
	}

	onPagedChanged: if (!paged && open) field.forceActiveFocus()

	function start(entry: var, shift: bool): void {
		if (!entry) return;
		if (entry.file === true) { openFile(entry, shift); return; }
		if (entry.tool) {
			entry.run?.();
			return;
		}
		Apps.launch(entry);
		closed();
	}

	// Darker than plain glass, so small text stays readable over bright windows
	Rectangle {
		anchors.fill: parent
		topLeftRadius: Theme.rounding
		topRightRadius: Theme.rounding
		color: Theme.shade
		opacity: root.reach
	}
	MouseArea { anchors.fill: parent }

	WallpaperPicker {
		anchors.fill: parent
		shown: root.open && root.choosing
		opacity: root.choosing ? 1 : 0
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(220) } }
		onClosed: root.closed()
		onLeaving: root.closed()
	}

	CompressPanel {
		anchors.fill: parent
		shown: root.open && root.compressing
		opacity: root.compressing ? 1 : 0
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(220) } }
		onClosed: root.closed()
	}

	ConvertPanel {
		anchors.fill: parent
		shown: root.open && root.converting
		opacity: root.converting ? 1 : 0
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(220) } }
		onClosed: root.closed()
	}

	CalcPanel {
		anchors.fill: parent
		shown: root.open && root.summing
		opacity: root.summing ? 1 : 0
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(220) } }
		onClosed: root.closed()
	}

	ClipboardPanel {
		anchors.fill: parent
		shown: root.open && root.clipping
		opacity: root.clipping ? 1 : 0
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(220) } }
		onClosed: root.closed()
	}

	SearchPanel {
		anchors.fill: parent
		shown: root.open && root.looking
		opacity: root.looking ? 1 : 0
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(220) } }
		onClosed: root.closed()
	}

	Item {
		id: searching
		anchors.fill: parent
		opacity: root.paged ? 0 : 1
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(160) } }

		Rectangle {
			id: search
			anchors { bottom: parent.bottom; left: parent.left; right: parent.right; margins: 16; bottomMargin: 8 }
			height: 44
			radius: height / 2
			color: Qt.alpha(Theme.text, 0.09)
			border { width: 1; color: Qt.alpha(Theme.text, 0.2) }
			Icon {
				id: glassIcon
				anchors { left: parent.left; leftMargin: 16; verticalCenter: parent.verticalCenter }
				name: root.commanding ? "sliders" : "search"
				size: 18
				color: Theme.textDim
			}
			TextInput {
				id: field
				anchors { left: glassIcon.right; leftMargin: 12; right: keysHint.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
				color: Theme.text
				font.pixelSize: 15
				clip: true
				selectByMouse: true
				// After the results have changed, not before
				onTextChanged: {
					askFiles.restart();
					Qt.callLater(() => {
						list.currentIndex = 0;
						list.positionViewAtBeginning();
					});
				}
				Keys.onEscapePressed: root.closed()
				Keys.onUpPressed: list.decrementCurrentIndex()
				Keys.onDownPressed: list.incrementCurrentIndex()
				Keys.onReturnPressed: event => root.start(list.model.values[list.currentIndex], !!(event.modifiers & Qt.ShiftModifier))
				Keys.onEnterPressed: event => root.start(list.model.values[list.currentIndex], !!(event.modifiers & Qt.ShiftModifier))
				Text {
					visible: field.text === ""
					text: "Search apps and files, or > for tools"
					color: Theme.textDim
					font: field.font
				}
			}
		}

		Text { // what Enter does on a file
			id: keysHint
			parent: search
			anchors { right: parent.right; rightMargin: 18; verticalCenter: parent.verticalCenter }
			visible: list.model.values[list.currentIndex]?.file === true
			width: visible ? implicitWidth : 0
			text: "↵ open  ·  ⇧↵ show in Files Plus"
			color: Theme.textDim
			font.pixelSize: 11
		}

		ListView {
			id: list
			anchors {
				top: parent.top; topMargin: 14; bottom: search.top; bottomMargin: 10
				left: parent.left; right: parent.right; leftMargin: 12; rightMargin: 12
			}
			clip: true
			spacing: 2
			boundsBehavior: Flickable.StopAtBounds
			highlightMoveDuration: Theme.ms(120)
			highlightResizeDuration: 0
			model: ScriptModel { values: root.results }

			highlightFollowsCurrentItem: false
			highlight: Rectangle {
				radius: 16
				color: Qt.alpha(Theme.text, 0.10)
				width: list.width
				height: 58
				y: (list.currentItem?.y ?? 0) + (list.currentItem?.head ?? 0)
				Behavior on y { NumberAnimation { duration: Theme.ms(120) } }
			}

			delegate: Item {
				id: row
				required property var modelData
				required property int index
				readonly property bool tool: modelData.tool === true
				readonly property bool isFile: modelData.file === true
				readonly property bool soon: tool && !modelData.run
				readonly property string image: tool || isFile ? "" : Apps.own[modelData.id] ? Apps.iconOf(modelData.id) : Apps.icon(modelData.icon)
				// Files come after apps, under their own heading
				readonly property int head: root.files.length && !tool && (index === 0 ? isFile : (list.model.values[index - 1]?.file === true) !== isFile) ? 30 : 0
				width: list.width
				height: 58 + head
				Text { visible: row.head > 0; x: 16; y: 10; text: row.isFile ? "FILES" : "APPS"; color: Theme.textDim; font { pixelSize: 11; weight: Font.DemiBold; letterSpacing: 0.8 } }

				MouseArea {
					anchors { fill: parent; topMargin: row.head }
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onPositionChanged: mouse => root.pointed(row.index, mapToItem(null, mouse.x, mouse.y))
					onClicked: mouse => root.start(row.modelData, !!(mouse.modifiers & Qt.ShiftModifier))
				}
				Item {
					id: picture
					anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter; verticalCenterOffset: row.head / 2 }
					width: 34
					height: 34
					Icon { anchors.centerIn: parent; visible: row.tool; name: row.tool ? row.modelData.icon : ""; size: 26; opacity: row.soon ? 0.45 : 1 }
					IconImage { anchors.fill: parent; source: row.image; visible: row.image !== "" }
					FileThumb { anchors.fill: parent; visible: row.isFile; thumb: row.isFile ? row.modelData.thumb : ""; kind: row.modelData.kind ?? "other"; ext: row.modelData.ext ?? "" }
					Text {
						anchors.centerIn: parent
						visible: !row.tool && !row.isFile && row.image === ""
						text: row.modelData.name.charAt(0).toUpperCase()
						color: Theme.text
						font { pixelSize: 20; weight: Font.DemiBold }
					}
				}
				Column {
					anchors { left: picture.right; leftMargin: 14; right: marks.left; rightMargin: 12; verticalCenter: parent.verticalCenter; verticalCenterOffset: row.head / 2 }
					spacing: 2
					Text {
						width: parent.width
						text: row.modelData.name
						textFormat: Text.PlainText
						elide: Text.ElideRight
						color: Theme.text
						font { pixelSize: 15; weight: Font.DemiBold }
					}
					Text {
						width: parent.width
						text: row.tool ? row.modelData.about : row.isFile ? root.fileAbout(row.modelData) : Apps.about(row.modelData)
						textFormat: Text.PlainText
						elide: Text.ElideRight
						color: Theme.textDim
						font.pixelSize: 12
					}
				}

				component Mark: Item {
					id: mark
					property alias icon: drawn.name
					property bool on: false
					signal clicked
					width: 42
					height: 42
					Icon {
						id: drawn
						anchors.centerIn: parent
						size: 26
						fill: mark.on ? color : "transparent"
						opacity: mark.on || over.containsMouse ? 1 : 0.4
						scale: over.pressed ? 0.85 : 1
						Behavior on opacity { NumberAnimation { duration: Theme.ms(120) } }
					}
					MouseArea {
						id: over
						anchors.fill: parent
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onClicked: mark.clicked()
					}
				}
				Mark { // show it in Files Plus
					visible: row.isFile
					anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter; verticalCenterOffset: row.head / 2 }
					icon: "folder"
					onClicked: root.openFile(row.modelData, true)
				}
				PillButton { // a sum's: on to the calculator with it
					visible: !!row.modelData.also
					anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
					height: 32
					text: row.modelData.more ?? ""
					onClicked: row.modelData.also()
				}
				Text {
					visible: row.soon
					anchors { right: parent.right; rightMargin: 20; verticalCenter: parent.verticalCenter }
					text: "Coming soon"
					color: Theme.textDim
					font.pixelSize: 12
				}
				Row {
					id: marks
					visible: !row.tool && !row.isFile
					anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
					Mark { icon: "pin"; on: Apps.pinned.includes(row.modelData.id); onClicked: Apps.togglePin(row.modelData.id) }
					Mark { icon: "star"; on: Apps.favorites.includes(row.modelData.id); onClicked: Apps.toggleFavorite(row.modelData.id) }
					// Your own icon for it: on when it has one, and then a click goes back to the app's own
					Mark { icon: "picture"; on: !!Apps.own[row.modelData.id]; onClicked: Apps.own[row.modelData.id] ? Apps.clearIcon(row.modelData.id) : Apps.pickIcon(row.modelData.id) }
					// A program put here from Files Plus (its file stays), or a site from Flare: out of the Start menu again
					Mark {
						visible: /^awl-(program|web)-/.test(String(row.modelData.id ?? ""))
						icon: "close"
						onClicked: Quickshell.execDetached(["python3", Quickshell.shellPath("scripts/programs.py"), "remove", row.modelData.id])
					}
				}
			}

			Rectangle { // scroll position
				parent: searching
				visible: list.visibleArea.heightRatio < 1
				x: parent.width - 8
				y: list.y + list.visibleArea.yPosition * list.height
				width: 3
				height: list.visibleArea.heightRatio * list.height
				radius: 1.5
				color: Qt.alpha(Theme.text, 0.25)
			}
		}
		Text {
			anchors.centerIn: list
			visible: list.count === 0
			text: root.commanding ? "No tools match" : "No apps or files match"
			color: Theme.textDim
			font.pixelSize: 14
		}
	}
}
