import Quickshell
import QtQuick

// The list of files in the middle of Files Plus: rows with name, tags, prominence, when last
// opened and size, or a wall of pictures. While searching, each row says how it was found.
Item {
	id: root
	required property var app
	readonly property int across: Math.max(1, Math.floor(wall.width / wall.cellWidth))
	function show(i: int): void { (app.grid ? wall : list).positionViewAtIndex(i, ListView.Contain); }

	readonly property bool searching: app.query !== "" || app.filters.length > 0
	readonly property bool alike: app.view.startsWith("like:")
	readonly property var view: app.grid ? wall : list

	// ------------------------------------------------ dragging: a box chooses files; chosen files go out
	// A drag that starts on a chosen file carries every chosen file into another app (a browser's
	// upload, a chat, an email). A drag that starts anywhere else draws a box: every file it touches
	// is chosen (with Ctrl, added to those already chosen).
	property int pressFid: -1
	property int pressMods: 0
	property point pressAt
	property point pointer
	property bool moved: false
	property bool banding: false
	property var bandBase: ({})
	property point bandFrom
	property point bandTo
	function toContent(p: point): point { return Qt.point(p.x - view.x + view.contentX, p.y - view.y + view.contentY); }
	function press(fid: int, item: Item, mouse: var): void {
		pressFid = fid;
		pressMods = mouse.modifiers;
		pressAt = item.mapToItem(root, mouse.x, mouse.y);
		moved = false;
	}
	// The right button: a menu for the files (fid -1: for the folder shown)
	function menu(fid: int, item: Item, mouse: var): void {
		if (!full) return;
		const at = item.mapToItem(app, mouse.x, mouse.y);
		app.fileMenu(fid, at.x, at.y);
	}
	readonly property bool full: app.chips !== undefined // Files Plus itself (not the file picker)
	function drag(item: Item, mouse: var): void {
		if (!full) return;
		const p = item.mapToItem(root, mouse.x, mouse.y);
		pointer = p;
		if (!moved) {
			if (Math.hypot(p.x - pressAt.x, p.y - pressAt.y) < 8) return;
			moved = true;
			if (pressFid >= 0 && app.chosen[pressFid] && !(app.pickedBinned ?? false)) { goOut(); return; }
			banding = true;
			bandBase = (pressMods & Qt.ControlModifier) ? Object.assign({}, app.chosen) : {};
			bandFrom = toContent(pressAt);
		}
		if (banding) { bandTo = toContent(p); mark(); }
	}
	function release(fid: int, mods: int): void {
		if (!moved && fid >= 0) app.choose(fid, mods);
		else if (!moved && fid < 0 && !(mods & Qt.ControlModifier) && full) app.chooseNone();
		banding = false;
		moved = false;
		app.forceActiveFocus();
	}
	function mark(): void {
		const l = Math.min(bandFrom.x, bandTo.x), r = Math.max(bandFrom.x, bandTo.x);
		const t = Math.min(bandFrom.y, bandTo.y), b = Math.max(bandFrom.y, bandTo.y);
		const got = [];
		if (app.grid) {
			const c0 = Math.max(0, Math.floor(l / wall.cellWidth)), c1 = Math.min(across - 1, Math.floor(r / wall.cellWidth));
			for (let row = Math.max(0, Math.floor(t / wall.cellHeight)); row <= Math.floor(b / wall.cellHeight); row++)
				for (let col = c0; col <= c1; col++) { const i = row * across + col; if (i < app.rows.count) got.push(i); }
		} else {
			for (let y = t; y <= b + 4; y += 6) { const i = list.indexAt(40, Math.min(y, b)); if (i >= 0 && !got.includes(i)) got.push(i); }
		}
		const c = Object.assign({}, bandBase);
		for (const i of got) c[app.rows.get(i).fid] = true;
		app.chosen = c;
		const ids = Object.keys(c).map(Number);
		if (ids.length && !c[app.picked]) { app.picked = ids[0]; app.fetchDetails(ids[0]); }
		if (ids.length) app.anchorId = app.rows.get(got.length ? got[0] : 0).fid;
	}
	Timer { // the box reaches the top or bottom: the list scrolls with it
		interval: 30
		repeat: true
		running: root.banding
		onTriggered: {
			const v = root.view, top = v.y + 30, bottom = v.y + v.height - 30;
			const by = root.pointer.y < top ? -(top - root.pointer.y) / 2 : root.pointer.y > bottom ? (root.pointer.y - bottom) / 2 : 0;
			if (!by) return;
			v.contentY = Math.max(v.originY, Math.min(v.contentY + by, v.originY + v.contentHeight - v.height));
			root.bandTo = root.toContent(root.pointer);
			root.mark();
		}
	}
	// Dragging files out: they go as a fan of cards that follows the cursor over any app (the drag's
	// picture, made from `stack` below), and the screen goes a little darker until they're dropped
	// (the shell's DragDim.qml), so it's plain the drag is working.
	property var dragShot: null // kept, so its picture stays while dragging
	function goOut(): void {
		const fids = app.chosenIds.length ? app.chosenIds : [pressFid];
		const paths = app.pathsOf(fids);
		if (!paths.length) return;
		const first = [pressFid].concat(fids.filter(f => f !== pressFid)).slice(0, 3), cards = [];
		for (const f of first)
			for (let i = 0; i < app.rows.count; i++) {
				const r = app.rows.get(i);
				if (r.fid === f) { cards.push({ name: r.name, thumb: r.thumb || "", kind: r.kind || "" }); break; }
			}
		stack.cards = cards.reverse(); // the one pressed on top
		stack.count = paths.length;
		outbound.Drag.mimeData = { "text/uri-list": paths.map(app.uri).join("\r\n") + "\r\n", "text/plain": paths.join("\n") };
		const go = () => { root.dimScreen(true); outbound.Drag.active = true; };
		if (!stack.grabToImage(r => { root.dragShot = r; outbound.Drag.imageSource = r.url; go(); }, Qt.size(stack.width, stack.height))) go();
	}
	function dimScreen(on: bool): void { Quickshell.execDetached(["qs", "-p", Quickshell.shellPath("shell.qml"), "ipc", "call", "drag", "on", String(on)]); }
	Item {
		id: outbound
		width: 64; height: 64
		Drag.dragType: Drag.Automatic
		Drag.supportedActions: Qt.CopyAction
		Drag.hotSpot: Qt.point(stack.width / 2, stack.height * 0.55)
		Drag.onDragFinished: { outbound.Drag.active = false; root.moved = false; root.dimScreen(false); root.dragShot = null; }
	}
	// The fan of cards: up to three of the files dragged, the one pressed on top, and how many
	Item {
		id: stack
		property var cards: []
		property int count: 0
		x: -width - 40 // out of sight: only its picture is shown
		width: 150; height: 136
		Repeater {
			model: stack.cards
			Rectangle {
				required property var modelData
				required property int index
				readonly property real spread: stack.cards.length > 1 ? index - (stack.cards.length - 1) / 2 : 0
				width: 86; height: 104
				x: (stack.width - width) / 2 + spread * 18
				y: 16 + Math.abs(spread) * 5
				rotation: spread * 11
				radius: 12
				color: Qt.tint(Theme.base ?? "#1d1b26", Qt.alpha(Theme.text, 0.08))
				border { width: 1; color: Qt.alpha(Theme.text, 0.22) }
				antialiasing: true
				Image {
					id: pic
					anchors { fill: parent; margins: 5; bottomMargin: 24 }
					visible: modelData.thumb !== "" && status === Image.Ready
					source: modelData.thumb ? "file://" + modelData.thumb : ""
					fillMode: Image.PreserveAspectCrop
					sourceSize: Qt.size(160, 160)
				}
				Icon {
					visible: !pic.visible
					anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 24 }
					name: "file"
					size: 32
					color: Qt.alpha(Theme.text, 0.75)
				}
				Text {
					anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 6; bottomMargin: 5 }
					text: modelData.name
					elide: Text.ElideMiddle
					horizontalAlignment: Text.AlignHCenter
					color: Theme.text
					font.pixelSize: 10
				}
			}
		}
		Rectangle { // how many
			visible: stack.count > 1
			x: stack.width - width - 12; y: 6
			width: Math.max(28, countText.width + 14); height: 28; radius: 14
			color: Theme.slider
			Text { id: countText; anchors.centerIn: parent; text: stack.count; color: Theme.ink ?? "black"; font { pixelSize: 13; weight: Font.Bold } }
		}
	}
	// The box being drawn
	Rectangle {
		visible: root.banding
		z: 30
		x: Math.min(root.bandFrom.x, root.bandTo.x) + root.view.x - root.view.contentX
		y: Math.max(root.view.y, Math.min(root.bandFrom.y, root.bandTo.y) + root.view.y - root.view.contentY)
		width: Math.abs(root.bandTo.x - root.bandFrom.x)
		height: Math.min(root.view.y + root.view.height, Math.max(root.bandFrom.y, root.bandTo.y) + root.view.y - root.view.contentY) - y
		radius: 4
		color: Qt.alpha(Theme.slider, 0.14)
		border { width: 1; color: Qt.alpha(Theme.slider, 0.7) }
	}
	// Showing one folder's files ("show in folder"); the file picker says it its own way
	readonly property bool inFolder: app.view.startsWith("folder:") && (app.folderHeading ?? true)
	// Name takes what is left; on a narrow window the tags column shrinks and "Opened" goes.
	// Narrower still, prominence goes, then the tags.
	readonly property bool roomy: list.width > 820
	readonly property var columns: [0, roomy ? 230 : list.width > 420 ? 160 : 0, list.width > 600 ? 120 : 0, roomy ? 96 : 0, 70]
	readonly property real nameWidth: Math.max(140, list.width - 32 - 12 * columns.filter(c => c > 0).length - columns.reduce((a, b) => a + b))

	// What the search found, and how to narrow it
	Item {
		id: heading
		width: parent.width
		height: root.searching || root.inFolder || root.alike ? 52 : 0
		visible: root.searching || root.inFolder || root.alike
		clip: true
		Row {
		x: 20
		anchors.verticalCenter: parent.verticalCenter
		spacing: 8
		Text {
			id: found
			anchors.verticalCenter: parent.verticalCenter
			text: (root.inFolder ? `In ${root.crumbs.length ? root.crumbs[root.crumbs.length - 1].name : FilesLook.tilde(root.app.view.slice(7))}  ·  ` : "") + (root.alike ? `Pictures like ${root.app.likeName ?? ""}  ·  ` : "")
				+ (root.app.query && !(root.app.chips ?? []).length ? `“${root.app.query}”  ·  ` : "") + `${root.app.total} ${root.app.total === 1 ? "file" : "files"}`
			color: Theme.text
			font { pixelSize: 15; weight: Font.DemiBold }
		}
		// What the search understood: "PDFs", "Last week". × takes that part out of the search.
		Repeater {
			model: root.app.chips ?? []
			Rectangle {
				required property var modelData
				anchors.verticalCenter: parent.verticalCenter
				width: chipText.width + 38
				height: 28
				radius: 14
				color: Qt.alpha(Theme.slider, chipHit.containsMouse ? 0.3 : 0.18)
				Text { id: chipText; x: 12; anchors.verticalCenter: parent.verticalCenter; text: modelData.label; color: Theme.text; font.pixelSize: 12 }
				Icon { anchors { right: parent.right; rightMargin: 9; verticalCenter: parent.verticalCenter } name: "close"; size: 12; color: Theme.textDim }
				MouseArea {
					id: chipHit
					anchors.fill: parent
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onClicked: root.app.unsay(modelData.at, modelData.to)
				}
			}
		}
		Text {
			visible: (root.app.chips ?? []).length > 0 && root.app.query.length > 0
			anchors.verticalCenter: parent.verticalCenter
			text: { // the words still searched for, after what was understood
				const q = root.app.query; let out = "", at = 0;
				for (const c of (root.app.chips ?? [])) { out += q.slice(at, c.at); at = c.to; }
				out = (out + q.slice(at)).split(/[\s,]+/).filter(w => w && !["of", "from", "in", "on", "with", "the", "my", "a", "an", "all", "files", "file", "that", "and", "to", "for", "by", "show", "me", "find"].includes(w.toLowerCase())).join(" ");
				return out ? `+ “${out}”` : "";
			}
			color: Theme.text
			font.pixelSize: 13
		}
		Text {
			visible: Object.keys(root.app.typos ?? {}).length > 0
			anchors.verticalCenter: parent.verticalCenter
			text: "Also: " + Object.keys(root.app.typos ?? {}).map(w => `“${root.app.typos[w]}”`).join(", ")
			color: Theme.textDim
			font.pixelSize: 12
		}
		// Back to every file
		Rectangle {
			visible: (root.inFolder || root.alike) && !binNote.visible
			anchors.verticalCenter: parent.verticalCenter
			width: allText.width + 24
			height: 28
			radius: 14
			color: Qt.alpha(Theme.text, allHit.containsMouse ? 0.14 : 0.08)
			Text { id: allText; anchors.centerIn: parent; text: "All files"; color: Theme.text; font.pixelSize: 12 }
			MouseArea { id: allHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.app.show("all") }
		}
		// "2 more in the recycle bin · Show them" (Shift+Enter in the search box does the same)
		Rectangle {
			id: binNote
			visible: root.app.inBin > 0 || root.app.binToo
			anchors.verticalCenter: parent.verticalCenter
			width: binText.width + 40
			height: 28
			radius: 14
			color: Qt.alpha(FilesLook.bin, binHit.containsMouse ? 0.26 : 0.16)
			Icon { x: 9; anchors.verticalCenter: parent.verticalCenter; name: "trash"; size: 14; color: FilesLook.bin }
			Text {
				id: binText
				x: 29
				anchors.verticalCenter: parent.verticalCenter
				text: root.app.binToo ? "Showing the recycle bin too · Hide" : `${root.app.inBin} more in the recycle bin · Show  ⇧↵`
				color: Theme.text
				font.pixelSize: 12
			}
			MouseArea { id: binHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.app.binToo = !root.app.binToo }
		}
		}
		Row {
			visible: root.searching && root.app.query !== "" && root.width > 900
			anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
			Rectangle {
				width: kinds.width + 6
				height: 34
				radius: 11
				color: FilesLook.surface
				Row {
					id: kinds
					x: 3
					anchors.verticalCenter: parent.verticalCenter
					Repeater {
						model: [["all", "All"], ["name", "In the name"], ["words", "In the words"], ["picture", "In pictures"]]
						Rectangle {
							required property var modelData
							width: label.width + 22
							height: 28
							radius: 8
							color: Qt.alpha(Theme.text, root.app.found === modelData[0] ? 0.16 : 0)
							Text { id: label; anchors.centerIn: parent; text: modelData[1]; color: Theme.text; font.pixelSize: 12 }
							MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.app.found = modelData[0] }
						}
					}
				}
			}
		}
	}

	// In a folder: where it is (each part goes back up to it), and the folders inside to go into
	readonly property string here: inFolder ? app.view.slice(7).replace(/\/$/, "") : ""
	readonly property string home: Quickshell.env("HOME")
	readonly property var binFolders: app.view === "bin" ? app.subfolders ?? [] : [] // whole folders in the recycle bin
	readonly property var crumbs: { // [{ name, path }], from the drive or the home folder down
		if (!here) return [];
		const d = app.drive?.mount ?? "";
		const top = d && here.startsWith(d) ? d : here.startsWith(home) ? home : "";
		const out = top ? [{ name: d && top === d ? app.drive.name : "Home", path: top, drive: top === d }] : [];
		const rest = here.slice(top.length).split("/").filter(x => x);
		let at = top;
		for (const r of rest) { at += "/" + r; out.push({ name: r, path: at }); }
		return out;
	}
	// A click goes into a folder; with Ctrl or the middle button in a new window; the right button asks
	function folderClick(path: string, from: Item, mouse: var): void {
		if (!full) { if (mouse.button === Qt.LeftButton) app.show("folder:" + path); return; } // the file picker
		const bin = binFolders.find(f => f.path === path);
		if (mouse.button === Qt.RightButton || bin) {
			const at = from.mapToItem(app, mouse.x, mouse.y);
			if (bin) app.binnedFolderMenu(bin, at.x, at.y); else app.folderMenu(path, at.x, at.y);
		}
		else if (mouse.button === Qt.MiddleButton || mouse.modifiers & Qt.ControlModifier) app.newWindow(path);
		else app.show("folder:" + path);
	}
	Item {
		id: strip
		anchors.top: heading.bottom
		width: parent.width
		height: visible ? (root.binFolders.length ? 46 : root.app.subfolders?.length ? 82 : 40) : 0
		visible: (root.inFolder && root.crumbs.length > 0 || root.binFolders.length > 0) && !root.searching
		Item { // too long for the window: its end shows, where the folder itself is
			id: crumbBox
			x: 20
			width: (pathButton.visible ? pathButton.x : dotsButton.x) - x - 8
			height: root.binFolders.length ? 0 : 30
			clip: true
			Row {
				id: crumbRow
				x: Math.min(0, crumbBox.width - width)
				height: 30
				spacing: 2
				Repeater {
					model: root.crumbs
					Row {
						required property var modelData
						required property int index
						spacing: 2
						Text { visible: index > 0; anchors.verticalCenter: parent.verticalCenter; text: "›"; color: Theme.textDim; font.pixelSize: 14 }
						Rectangle {
							width: crumbLabel.width + (modelData.drive ? 38 : 16)
							height: 28
							radius: 9
							color: Qt.alpha(Theme.text, crumbHit.containsMouse && index < root.crumbs.length - 1 ? 0.1 : 0)
							Icon { visible: modelData.drive === true; x: 8; anchors.verticalCenter: parent.verticalCenter; name: "disk"; size: 15 }
							Text {
								id: crumbLabel
								x: modelData.drive ? 30 : 8
								anchors.verticalCenter: parent.verticalCenter
								text: modelData.name
								color: index === root.crumbs.length - 1 ? Theme.text : Theme.textDim
								font { pixelSize: 13; weight: index === root.crumbs.length - 1 ? Font.DemiBold : Font.Normal }
							}
							MouseArea {
								id: crumbHit
								anchors.fill: parent
								hoverEnabled: true
								cursorShape: Qt.PointingHandCursor
								acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
								onClicked: m => root.folderClick(modelData.path, parent, m)
							}
						}
					}
				}
			}
		}
		// The path of the folder shown, to paste anywhere (Ctrl+Shift+C copies the paths of the files chosen)
		Rectangle {
			id: pathButton
			visible: root.full && root.inFolder
			anchors { right: dotsButton.left; rightMargin: 6; verticalCenter: crumbBox.verticalCenter }
			width: pathRow.width + 20
			height: 28
			radius: 9
			color: Qt.alpha(Theme.text, pathHit.containsMouse ? 0.14 : 0.08)
			Row {
				id: pathRow
				anchors.centerIn: parent
				spacing: 6
				Icon { name: "copy"; size: 14; anchors.verticalCenter: parent.verticalCenter }
				Text { visible: strip.width > 460; text: "Copy path"; color: Theme.text; font.pixelSize: 12; anchors.verticalCenter: parent.verticalCenter }
			}
			MouseArea { id: pathHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.app.copyPath(root.here) }
			Tip { visible: pathHit.containsMouse; text: root.here }
		}
		// dot files and folders (.minecraft, .config, .bashrc): shown here only when this is on
		Rectangle {
			id: dotsButton
			visible: root.inFolder
			anchors { right: parent.right; rightMargin: 16; verticalCenter: crumbBox.verticalCenter }
			width: dotsRow.width + 20
			height: 28
			radius: 9
			color: Qt.alpha(Theme.text, root.app.dots ? 0.14 : dotsHit.containsMouse ? 0.08 : 0)
			Row {
				id: dotsRow
				anchors.centerIn: parent
				spacing: 6
				Icon { name: root.app.dots ? "eye" : "eye-off"; size: 14; color: root.app.dots ? Theme.text : Theme.textDim; anchors.verticalCenter: parent.verticalCenter }
				Text { visible: strip.width > 460; text: "Dot files"; color: root.app.dots ? Theme.text : Theme.textDim; font.pixelSize: 12; anchors.verticalCenter: parent.verticalCenter }
			}
			MouseArea { id: dotsHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.app.setDots(!root.app.dots) }
			Tip { visible: dotsHit.containsMouse; text: root.app.dots ? "Hide dot files and folders" : "Show dot files and folders, like .minecraft and .config" }
		}
		ListView {
			anchors { left: parent.left; leftMargin: 20; right: parent.right; rightMargin: 16; top: crumbBox.bottom; topMargin: 6 }
			height: 38
			orientation: ListView.Horizontal
			spacing: 8
			clip: true
			boundsBehavior: Flickable.StopAtBounds
			model: root.app.subfolders ?? []
			delegate: Rectangle {
				required property var modelData
				width: Math.min(170, nameSize.width) + folderCount.implicitWidth + 52
				TextMetrics { id: nameSize; text: modelData.name; font.pixelSize: 13 }
				height: 38
				radius: 12
				color: Qt.alpha(Theme.text, folderHit.containsMouse ? 0.13 : 0.07)
				Icon { id: folderIcon; x: 12; anchors.verticalCenter: parent.verticalCenter; name: "folder"; size: 16; color: modelData.dot ? Qt.alpha("#ffd58a", 0.5) : "#ffd58a" }
				Text {
					id: folderName
					anchors { left: folderIcon.right; leftMargin: 8; verticalCenter: parent.verticalCenter }
					width: Math.min(170, nameSize.width) + 2
					text: modelData.name
					elide: Text.ElideRight
					color: modelData.dot ? Theme.textDim : Theme.text
					font.pixelSize: 13
				}
				Text { id: folderCount; anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter } text: modelData.count || ""; color: Theme.textDim; font.pixelSize: 11 }
				MouseArea {
					id: folderHit
					anchors.fill: parent
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
					onClicked: m => root.folderClick(modelData.path, parent, m)
				}
			}
		}
	}

	// Column names
	Item {
		id: names
		anchors.top: strip.bottom
		width: parent.width
		height: root.app.grid ? 0 : 36
		visible: !root.app.grid
		Row {
			x: 26
			anchors.verticalCenter: parent.verticalCenter
			spacing: 12
			component Head: Text {
				property string key
				color: root.app.sort === key ? Theme.text : Theme.textDim
				font { pixelSize: 12; weight: root.app.sort === key ? Font.DemiBold : Font.Normal }
				elide: Text.ElideRight
				MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.app.sort = parent.key }
			}
			Head { width: root.nameWidth; text: "Name"; key: "name" }
			Head { visible: root.columns[1] > 0; width: root.columns[1]; text: "Tags"; key: "-" }
			Head { visible: root.columns[2] > 0; width: root.columns[2]; text: "Prominence" + (root.app.sort === "prominence" ? "  ↓" : ""); key: "prominence" }
			Head { visible: root.roomy; width: root.columns[3]; text: "Opened"; key: "opened" }
			Head { width: root.columns[4]; text: "Size"; key: "size"; horizontalAlignment: Text.AlignRight }
		}
		Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: FilesLook.line }
	}

	// the tag open, when its files are all on a drive that isn't plugged in
	readonly property var awayTag: {
		if (!root.app.view.startsWith("tag:")) return null;
		const t = (root.app.tagData.tags || []).find(t => t.id === +root.app.view.slice(4));
		return t && t.away > 0 ? t : null;
	}
	Text {
		anchors.centerIn: parent
		width: Math.min(parent.width - 40, 460)
		wrapMode: Text.Wrap
		visible: root.app.rows.count === 0 && root.app.backend.ready
		horizontalAlignment: Text.AlignHCenter
		text: root.searching || root.app.filters.length ? "Nothing found.\nThe smart engine may still be reading some files." :
			root.awayTag ? (root.awayTag.away === 1 ? "Its file is on " : "Its " + root.awayTag.away + " files are on ")
				+ (root.awayTag.awayOn.length ? root.awayTag.awayOn.join(" and ") : "a drive") + ", which isn't plugged in.\nPlug it in to see them." :
			root.app.view === "bin" ? (root.binFolders.length ? "Only folders in the recycle bin." : "The recycle bin is empty.") : root.app.view === "untagged" ? "Every file has a tag." : root.app.view === "recent" ? "No file has been opened yet." : "No files here yet."
		color: Theme.textDim
		font.pixelSize: 14
		lineHeight: 1.3
	}

	// One row
	component Line: Rectangle {
		id: line
		required property int index
		required property var model
		readonly property bool shown: root.app.found === "all" || model.found === root.app.found || !root.searching
		readonly property bool binned: model.binned > 0
		// In the recycle bin: its own tag first, the others grey
		readonly property var tags: FilesLook.withBin(JSON.parse(model.tagsJson), binned)
		readonly property bool current: model.fid === root.app.picked || !!root.app.chosen[model.fid]
		width: list.width
		height: shown ? (model.snippet ? 58 : 42) : 0
		visible: shown
		radius: 9
		color: Qt.alpha(Theme.text, current ? 0.12 : hit.containsMouse ? 0.05 : 0)
		border { width: current ? 1 : 0; color: Qt.alpha(Theme.slider, 0.8) }
		Row {
			x: 16
			y: 7
			spacing: 12
			opacity: line.binned ? 0.55 : 1
			Row {
				width: root.nameWidth
				spacing: 10
				FileThumb { width: 28; height: 28; thumb: line.model.thumb; kind: line.model.kind; ext: line.model.ext; runs: line.model.runs }
				Column {
					width: root.nameWidth - 38
					topPadding: line.model.snippet ? 0 : 6
					Text { width: parent.width; elide: Text.ElideMiddle; text: line.model.name; color: Theme.text; font.pixelSize: 13 }
					Text {
						visible: line.model.snippet !== ""
						width: parent.width
						elide: Text.ElideRight
						textFormat: Text.StyledText
						text: (line.model.found === "picture" ? "In the picture: " : "") + line.model.snippet.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/\[\[/g, `<b><font color="${Theme.slider}">`).replace(/\]\]/g, "</font></b>")
						color: Theme.textDim
						font.pixelSize: 12
					}
				}
			}
			Row {
				visible: root.columns[1] > 0
				width: root.columns[1]
				height: 28
				spacing: 5
				clip: true
				Repeater {
					model: line.tags.slice(0, 3)
					TagChip { required property var modelData; anchors.verticalCenter: parent.verticalCenter; name: modelData.name; tone: modelData.color; size: 20 }
				}
			}
			Row {
				visible: root.columns[2] > 0
				width: root.columns[2]
				height: 28
				spacing: 8
				Rectangle {
					anchors.verticalCenter: parent.verticalCenter
					width: 64; height: 5; radius: 2.5
					color: FilesLook.raised
					Rectangle { width: parent.width * Math.min(1, line.model.score / Math.max(1, root.app.most)); height: 5; radius: 2.5; color: Theme.slider }
				}
				Text { anchors.verticalCenter: parent.verticalCenter; text: line.model.score; color: Theme.text; font.pixelSize: 12 }
			}
			Text { visible: root.roomy; width: root.columns[3]; height: 28; verticalAlignment: Text.AlignVCenter; text: FilesLook.when(line.model.last); color: Theme.textDim; font.pixelSize: 12 }
			Text { width: root.columns[4]; height: 28; verticalAlignment: Text.AlignVCenter; horizontalAlignment: Text.AlignRight; text: FilesLook.size(line.model.size); color: Theme.textDim; font.pixelSize: 12 }
		}
		MouseArea {
			id: hit
			anchors.fill: parent
			hoverEnabled: true
			acceptedButtons: Qt.LeftButton | Qt.RightButton
			onPressed: mouse => { if (mouse.button === Qt.RightButton) root.menu(line.model.fid, hit, mouse); else root.press(line.model.fid, hit, mouse); }
			onPositionChanged: mouse => { if (pressedButtons & Qt.LeftButton) root.drag(hit, mouse); }
			onReleased: mouse => { if (mouse.button === Qt.LeftButton) root.release(line.model.fid, mouse.modifiers); }
			onDoubleClicked: mouse => { if (mouse.button === Qt.LeftButton) root.app.open(line.model.fid, false); }
		}
	}

	ListView {
		id: list
		visible: !root.app.grid
		anchors { fill: parent; topMargin: heading.height + strip.height + names.height + 4; leftMargin: 8; rightMargin: 8; bottomMargin: 32 }
		model: root.app.rows
		clip: true
		boundsBehavior: Flickable.StopAtBounds
		delegate: Line {}
		onAtYEndChanged: if (atYEnd) root.app.more()
		// Sorted by a date: Today, Yesterday, This week…
		section.property: "day"
		section.delegate: Item {
			required property string section
			width: list.width
			height: section ? 34 : 0
			Text { x: 16; anchors { bottom: parent.bottom; bottomMargin: 7 } text: parent.section; color: Theme.textDim; font { pixelSize: 11; weight: Font.DemiBold; letterSpacing: 0.8; capitalization: Font.AllUppercase } }
		}
		footer: Item { width: list.width; height: 40 }
		MouseArea { // below the last file
			z: -1
			parent: list.contentItem
			width: list.width
			height: Math.max(list.contentHeight, list.height)
			acceptedButtons: Qt.LeftButton | Qt.RightButton
			onPressed: mouse => { if (mouse.button === Qt.RightButton) root.menu(-1, this, mouse); else root.press(-1, this, mouse); }
			onPositionChanged: mouse => { if (pressedButtons & Qt.LeftButton) root.drag(this, mouse); }
			onReleased: mouse => { if (mouse.button === Qt.LeftButton) root.release(-1, mouse.modifiers); }
		}
	}

	GridView {
		id: wall
		visible: root.app.grid
		anchors { fill: parent; topMargin: heading.height + strip.height + 12; leftMargin: 14; rightMargin: 6; bottomMargin: 32 }
		model: root.app.rows
		clip: true
		cellWidth: 176
		cellHeight: 176
		boundsBehavior: Flickable.StopAtBounds
		onAtYEndChanged: if (atYEnd) root.app.more()
		footer: Item { width: wall.width; height: 40 }
		MouseArea {
			z: -1
			parent: wall.contentItem
			width: wall.width
			height: Math.max(wall.contentHeight, wall.height)
			acceptedButtons: Qt.LeftButton | Qt.RightButton
			onPressed: mouse => { if (mouse.button === Qt.RightButton) root.menu(-1, this, mouse); else root.press(-1, this, mouse); }
			onPositionChanged: mouse => { if (pressedButtons & Qt.LeftButton) root.drag(this, mouse); }
			onReleased: mouse => { if (mouse.button === Qt.LeftButton) root.release(-1, mouse.modifiers); }
		}
		delegate: Item {
			id: cell
			required property var model
			readonly property bool current: model.fid === root.app.picked || !!root.app.chosen[model.fid]
			width: 176
			height: 176
			Rectangle {
				anchors { fill: parent; margins: 5 }
				radius: 12
				color: Qt.alpha(Theme.text, cell.current ? 0.12 : pick.containsMouse ? 0.06 : 0)
				border { width: cell.current ? 1 : 0; color: Theme.slider }
				FileThumb {
					x: 8; y: 8
					width: parent.width - 16
					height: parent.height - 40
					thumb: cell.model.thumb
					kind: cell.model.kind
					ext: cell.model.ext
					runs: cell.model.runs
				}
				opacity: cell.model.binned > 0 ? 0.45 : 1
				Text {
					anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 9 }
					elide: Text.ElideMiddle
					horizontalAlignment: Text.AlignHCenter
					text: cell.model.name
					color: Theme.text
					font.pixelSize: 12
				}
				MouseArea {
					id: pick
					anchors.fill: parent
					hoverEnabled: true
					acceptedButtons: Qt.LeftButton | Qt.RightButton
					onPressed: mouse => { if (mouse.button === Qt.RightButton) root.menu(cell.model.fid, pick, mouse); else root.press(cell.model.fid, pick, mouse); }
					onPositionChanged: mouse => { if (pressedButtons & Qt.LeftButton) root.drag(pick, mouse); }
					onReleased: mouse => { if (mouse.button === Qt.LeftButton) root.release(cell.model.fid, mouse.modifiers); }
					onDoubleClicked: mouse => { if (mouse.button === Qt.LeftButton) root.app.open(cell.model.fid, false); }
				}
			}
		}
	}

	// How many there are
	Rectangle {
		anchors.bottom: parent.bottom
		width: parent.width
		height: 30
		color: Theme.light ? "#f6f4fa" : "#16141f"
		Rectangle { width: parent.width; height: 1; color: FilesLook.line }
		Text {
			x: 20
			anchors.verticalCenter: parent.verticalCenter
			text: root.app.total.toLocaleString() + (root.app.total === 1 ? " file" : " files")
				+ ((root.app.many ?? false) ? ` · ${root.app.chosenIds.length} chosen` : "")
				+ (root.app.view === "bin" ? " in the recycle bin · the last deleted first. They can't be opened until you recover them."
					: root.alike ? " · most alike first" : (root.app.sortedBy ?? root.app.sort) === "prominence" ? " · most used first" : "")
				+ (root.app.picked >= 0 && !(root.app.many ?? false) && root.app.view !== "bin" ? " · Space to peek" : "")
			color: Theme.textDim
			font.pixelSize: 12
		}
	}

	// ------------------------------------------------ the scroll bar: drag to go anywhere in the list
	// It stands for every file found, not just the ones loaded so far (they come 200 at a time as you
	// scroll). Dragging within what's loaded moves the list along; letting go further down loads up
	// to there in big pieces (FilesView.loadTo) and then shows that file.
	Item {
		id: rail
		readonly property var v: root.view
		readonly property int total: root.app.total
		readonly property real rowH: root.app.grid ? wall.cellHeight / root.across : (list.count ? Math.max(20, (list.contentHeight - 40) / list.count) : 34)
		readonly property real per: Math.max(1, v.height / rowH) // files on screen at once
		readonly property real track: height
		readonly property real knobH: Math.min(track, Math.max(40, track * per / Math.max(1, total)))
		readonly property real room: Math.max(1, track - knobH)
		readonly property int span: Math.max(1, Math.ceil(total - per))
		readonly property int shownAt: {
			v.contentY; v.height; list.count; wall.count;
			for (const dy of [8, 40, 80]) { const i = v.indexAt(12, v.contentY + dy); if (i >= 0) return i; }
			return v.contentY <= 0 ? 0 : -1;
		}
		property int lastTop: 0
		onShownAtChanged: if (shownAt >= 0) lastTop = shownAt
		property bool dragging: false
		property real dragY: 0
		property real grab: 0
		property int target: 0
		property int pending: -1   // waiting for files to load before going to this one
		readonly property real knobY: dragging ? dragY : Math.min(room, room * lastTop / span)

		visible: total > per + 1
		anchors { right: parent.right; rightMargin: 1 }
		y: v.y
		height: v.height
		width: 14
		z: 5

		function at(y: real): void {
			dragY = Math.max(0, Math.min(room, y - grab));
			target = Math.round(dragY / room * span);
			if (target < root.app.rows.count) v.positionViewAtIndex(target, ListView.Beginning);
		}
		function go(): void {
			if (target + per >= root.app.rows.count && root.app.rows.count < total) {
				pending = target;
				root.app.loadTo(target + Math.ceil(per) + 50); // enough to fill the screen there
			} else v.positionViewAtIndex(target, ListView.Beginning);
		}
		Connections {
			target: root.app
			function onReached(index: int): void {
				if (rail.pending < 0) return;
				rail.v.positionViewAtIndex(Math.min(rail.pending, root.app.rows.count - 1), ListView.Beginning);
				rail.pending = -1;
			}
		}

		Rectangle { // the groove, shown while pointing at it
			anchors { right: parent.right; rightMargin: 3; top: parent.top; bottom: parent.bottom }
			width: 8
			radius: 4
			color: Qt.alpha(Theme.text, railHit.containsMouse || rail.dragging ? 0.06 : 0)
			Behavior on color { ColorAnimation { duration: Theme.ms(150) } }
		}
		Rectangle { // the handle
			id: knob
			anchors { right: parent.right; rightMargin: 3 }
			y: rail.knobY
			width: railHit.containsMouse || rail.dragging ? 8 : 5
			height: rail.knobH
			radius: width / 2
			color: Qt.alpha(Theme.text, rail.dragging ? 0.55 : railHit.containsMouse ? 0.4 : 0.22)
			Behavior on width { NumberAnimation { duration: Theme.ms(120) } }
			Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
		}
		MouseArea {
			id: railHit
			anchors { fill: parent; leftMargin: -4 }
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			preventStealing: true
			onPressed: mouse => {
				// on the handle: it moves with the pointer from where it was held; elsewhere: it jumps there
				const onKnob = mouse.y >= knob.y && mouse.y <= knob.y + knob.height;
				rail.grab = onKnob ? mouse.y - knob.y : knob.height / 2;
				rail.dragging = true;
				rail.at(mouse.y);
			}
			onPositionChanged: mouse => { if (pressed) rail.at(mouse.y); }
			onReleased: { rail.go(); rail.dragging = false; }
			onCanceled: rail.dragging = false
		}
		Rectangle { // where you are: shown while dragging or loading
			visible: rail.dragging || rail.pending >= 0
			anchors { right: knob.left; rightMargin: 10 }
			y: Math.max(0, Math.min(rail.height - height, knob.y + knob.height / 2 - height / 2))
			width: tell.implicitWidth + 24
			height: 30
			radius: 15
			color: FilesLook.raised
			border { width: 1; color: Qt.alpha(Theme.text, 0.12) }
			Text {
				id: tell
				anchors.centerIn: parent
				readonly property var row: rail.target < root.app.rows.count ? root.app.rows.get(rail.target) : null
				text: (rail.pending >= 0 ? `Loading… ${root.app.rows.count.toLocaleString()} of ${(rail.pending + 1).toLocaleString()}`
					: `${(rail.target + 1).toLocaleString()} of ${rail.total.toLocaleString()}`)
					+ (rail.pending < 0 && row ? " · " + (row.day || row.name) : "")
				color: Theme.text
				font.pixelSize: 12
				elide: Text.ElideRight
			}
		}
	}
}
