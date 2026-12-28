import Quickshell
import Quickshell.Io
import QtQuick
import Qt.labs.folderlistmodel

// The Files Plus file picker: what apps show when they ask for a file to upload or open ("open"), a
// place and name to save one ("save"), a folder ("folder"), or a folder for several files ("files").
// Opening finds files the Files Plus way: search, tags, most used first. Saving picks a name, a
// place (watched folders and the ones used most) and tags the file gets once the app has written it.
// "Classic picker" switches to plain folders instead: the folders on the disk as they are, from your
// home or the whole computer, with no tags or ordering by use (ClassicPane below). It's how to get to a
// folder Files Plus doesn't read, like a Minecraft instance in ~/.local/share.
AwlWindow {
	id: root
	solid: true
	focus: true

	readonly property var req: { try { return JSON.parse(Quickshell.env("AWL_PICK") || "{}"); } catch (e) { return {}; } }
	readonly property string mode: req.mode || "open"
	readonly property bool saving: mode === "save"
	readonly property bool folderOnly: mode === "folder" || mode === "files"
	readonly property bool many: !!req.multiple && mode === "open"
	readonly property string appName: req.app || ""
	readonly property string heading: req.title || ({ open: many ? "Pick files" : "Pick a file", save: "Save as", folder: "Pick a folder", files: "Save files" })[mode]
	readonly property string acceptText: (req.accept || "").replace(/_/g, "") || ({ open: "Open", save: "Save", folder: "Pick this folder", files: "Save here" })[mode]

	// What FileTable and FilesSearch look at
	property string view: saving || folderOnly ? "folder:" + place : "all"
	property var filters: []
	// Saving or picking a folder: the table shows where it is, the folders inside to go into, and the
	// dot files switch (for .minecraft, .local and the like)
	readonly property bool folderHeading: saving || folderOnly
	property var subfolders: []
	property bool dots: false
	function show(v: string): void { if (v.startsWith("folder:")) place = v.slice(7); else if (!saving && !folderOnly) view = v; }
	function setDots(on: bool): void {
		backend.ask("engine-set", { key: "showDots", value: on }, () => {
			root.dots = on;
			if (!on && root.place.includes("/.")) root.place = Quickshell.env("HOME"); else root.reload();
		});
	}
	property string sort: "prominence"
	property bool grid: false
	property string found: "all"
	readonly property string query: search.text.trim()
	property int picked: -1
	property int total: 0
	property int most: 1
	property int inBin: 0
	property bool binToo: false
	property var tagData: ({ tags: [], all: 0, recent: 0 })
	ListModel { id: rows }
	readonly property alias rows: rows
	readonly property alias popupLayer: layer
	readonly property var tagsInOrder: {
		const all = tagData.tags, out = [];
		const add = t => { out.push(t); for (const k of all) if (k.parent === t.id) add(k); };
		for (const t of all) if (!t.parent) add(t);
		return out;
	}

	// Picked so far: id -> path
	property var chosen: ({})
	readonly property var chosenIds: Object.keys(chosen).map(Number)
	property int filterIndex: req.filter ?? 0
	readonly property var exts: req.filters?.[filterIndex]?.exts ?? []

	// Saving
	property var places: []
	property string place: ""
	property var saveTags: []
	property bool replacing: false // asked once: a file there already has the name
	readonly property string target: place && nameField.text.trim() ? place + "/" + nameField.text.trim() : ""
	onTargetChanged: replacing = false

	FilesBackend {
		id: backend
		onReadyChanged: if (ready) root.start()
		onChanged: root.reload()
	}
	readonly property alias backend: backend

	// The engine answers one at a time, and the tags take longest with many files: the folders and the
	// list come first, the tags after (their listing is asked for later in the same go, see onPlaceChanged)
	function start(): void {
		const tags = () => backend.ask("tags", {}, m => root.tagData = m);
		if (saving || folderOnly) {
			backend.ask("places", { current: req.folder || "" }, m => {
				root.places = m.places ?? [];
				root.place = req.folder || root.guessPlace(req.name || "") || (root.places[0]?.path ?? m.home);
				Qt.callLater(tags);
			});
		} else {
			reload();
			tags();
		}
	}
	// Pictures go to Pictures, songs to Music, videos to Videos; anything else to Downloads.
	function guessPlace(name: string): string {
		const ext = name.split(".").pop().toLowerCase();
		const want = ["png", "jpg", "jpeg", "webp", "gif", "svg", "heic", "avif"].includes(ext) ? "Pictures"
			: ["mp3", "flac", "ogg", "opus", "wav", "m4a"].includes(ext) ? "Music"
			: ["mp4", "mkv", "webm", "mov", "avi"].includes(ext) ? "Videos" : "Downloads";
		return places.find(p => p.why === "watched" && p.name === want)?.path ?? "";
	}
	onPlaceChanged: Qt.callLater(reload)

	function listArgs(offset: int, limit: int): var {
		const tags = filters.map(f => f.id);
		let v = view;
		if (v.startsWith("tag:")) { tags.push(+v.slice(4)); v = "all"; }
		return { query: query, tags: tags, view: v, sort: sort, offset: offset, limit: limit, exts: exts };
	}
	// Each listing is numbered: a slow one (a big folder) that answers after the next was asked for is
	// dropped, so it can't show its files under the folder picked since.
	property int asked: 0
	function reload(): void {
		if (!backend.ready || ((saving || folderOnly) && !place)) return;
		const n = ++asked;
		backend.ask("list", listArgs(0, Math.max(200, rows.count)), m => {
			if (n !== root.asked) return;
			root.subfolders = m.subfolders ?? [];
			root.dots = m.dots ?? root.dots;
			root.total = m.total ?? 0;
			root.most = m.most ?? 1;
			root.fill(m.files ?? [], 0);
		});
	}
	property bool fetching: false
	function more(): void {
		if (rows.count >= total || fetching) return;
		fetching = true;
		const n = asked;
		backend.ask("list", listArgs(rows.count, 200), m => { root.fetching = false; if (n === root.asked) root.fill(m.files ?? [], rows.count); });
	}
	function fill(list: var, from: int): void {
		for (let i = 0; i < list.length; i++) {
			const f = list[i];
			const row = { fid: f.id, name: f.name, ext: f.ext, kind: f.kind, size: f.size, mtime: f.mtime, score: f.score, last: f.last,
				thumb: f.thumb, path: f.path, tagsJson: JSON.stringify(f.tags), found: f.found ?? "", snippet: f.snippet ?? "", binned: 0, origin: "" };
			if (from + i < rows.count) {
				const old = rows.get(from + i);
				if (old.fid !== row.fid || old.tagsJson !== row.tagsJson || old.score !== row.score || old.thumb !== row.thumb || old.name !== row.name || old.snippet !== row.snippet)
					rows.set(from + i, row);
			} else rows.append(row);
		}
		if (from === 0 && rows.count > list.length) rows.remove(list.length, rows.count - list.length);
	}
	function pathOf(fid: int): string {
		for (let i = 0; i < rows.count; i++) if (rows.get(i).fid === fid) return rows.get(i).path;
		return "";
	}

	// One click picks a file; Ctrl or Shift adds more when the app takes several.
	function select(fid: int): void { choose(fid, 0); }
	function choose(fid: int, mods: int): void {
		if (saving) { // a file there: save over it, with its name
			for (let i = 0; i < rows.count; i++) if (rows.get(i).fid === fid) nameField.text = rows.get(i).name;
			return;
		}
		if (folderOnly) return;
		picked = fid;
		const next = many && (mods & (Qt.ControlModifier | Qt.ShiftModifier)) ? Object.assign({}, chosen) : {};
		if (next[fid] && many && (mods & Qt.ControlModifier)) delete next[fid]; else next[fid] = pathOf(fid);
		chosen = next;
	}
	function open(fid: int): void { // a double click: that one, at once
		if (saving) { select(fid); accept(); return; }
		if (folderOnly) return;
		if (!chosen[fid]) choose(fid, 0);
		accept();
	}
	onFilterIndexChanged: reload()
	onFiltersChanged: reload()
	onQueryChanged: searching.restart()
	onSortChanged: reload()
	Timer { id: searching; interval: 220; onTriggered: root.reload() }

	readonly property bool ready: classicMode ? (saving ? nameField.text.trim() !== "" : folderOnly ? classicDir !== "" : classicChosen.length > 0)
		: saving ? target !== "" : folderOnly ? place !== "" : chosenIds.length > 0
	function accept(): void {
		if (!ready) return;
		if (classicMode && folderOnly) { finish({ response: 0, paths: [classicDir] }); return; }
		if (classicMode && !saving) { finish({ response: 0, paths: classicChosen, filter: filterIndex }); return; }
		if (classicMode && saving && place !== classicDir) { place = classicDir; Qt.callLater(accept); return; } // then as usual
		if (saving) {
			if (!replacing) {
				backend.ask("exists", { path: target }, m => {
					if (m.folder) { root.say("That is a folder's name"); return; }
					// smart names: the name the app gave (image.png) is taken, so it saves under a stand-in
					// (image-k3f9.png) that Files Plus renames after what the picture shows. A name you
					// typed yourself is never changed: that asks to replace, as before.
					if (m.exists && m.smartNames && m.standIn && root.nameField_text() === (root.req.name ?? "").trim()) {
						nameField.text = m.standIn;
						root.smart = true;
						root.save();
						return;
					}
					if (m.exists) { root.replacing = true; return; }
					root.save();
				});
			} else save();
			return;
		}
		if (folderOnly) { finish({ response: 0, paths: [place] }); return; }
		finish({ response: 0, paths: chosenIds.map(id => chosen[id]), filter: filterIndex });
	}
	property bool smart: false // saved under a stand-in name (smart names)
	function save(): void {
		backend.ask("expect", { path: target, tags: saveTags.map(t => t.id), smart: smart }, () => root.finish({ response: 0, paths: [root.target], filter: root.filterIndex }));
	}
	function cancel(): void { finish({ response: 1 }); }
	// ---- Classic: plain folders
	property bool classicMode: false
	property string classicDir: ""
	property var classicChosen: [] // open: the files picked there (paths)
	property bool classicHidden: false
	function classic(): void {
		if (classicMode) { classicMode = false; return; }
		classicDir = place || (req.folder ? String(req.folder).replace(/^file:\/\//, "") : "") || Quickshell.env("HOME");
		classicChosen = [];
		classicMode = true;
	}
	// The picker comes in front of what asked for it (Hyprland lets no window do that itself)
	Timer {
		interval: 250
		running: true
		onTriggered: Quickshell.execDetached(["hyprctl", "eval", `for _, window in ipairs(hl.get_windows()) do
			if window.pid == ${Quickshell.processId} then hl.dispatch(hl.dsp.focus({ window = "address:" .. window.address })) break end
		end`])
	}
	property bool finished: false
	function finish(answer: var): void {
		if (finished) return;
		finished = true;
		if (req.out) answerFile.setText(JSON.stringify(answer));
		Qt.quit();
	}
	FileView { id: answerFile; path: root.req.out ?? ""; blockWrites: true; atomicWrites: false }
	onDone: cancel()

	property string message: ""
	function say(text: string): void { message = text; quiet.restart(); }
	Timer { id: quiet; interval: 2600; onTriggered: root.message = "" }

	Keys.onPressed: event => {
		if (event.key === Qt.Key_Escape) { cancel(); event.accepted = true; }
		else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) { accept(); event.accepted = true; }
		else if (event.key === Qt.Key_F && (event.modifiers & Qt.ControlModifier) && !saving && !folderOnly) { search.focusIt(); event.accepted = true; }
	}

	component Flat: Rectangle {
		id: flat
		property string text
		property string icon
		property color tone: Theme.text
		property bool on: false
		signal clicked
		implicitWidth: flatRow.width + 24
		height: 34
		radius: 9
		opacity: enabled ? 1 : 0.4
		color: Qt.alpha(Theme.text, on ? 0.14 : flatHit.pressed ? 0.16 : flatHit.containsMouse ? 0.08 : 0)
		Row {
			id: flatRow
			anchors.centerIn: parent
			spacing: 7
			Icon { visible: flat.icon !== ""; name: flat.icon; size: 16; color: flat.tone; anchors.verticalCenter: parent.verticalCenter }
			Text { text: flat.text; color: flat.tone; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter }
		}
		MouseArea { id: flatHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: flat.clicked() }
	}
	component Label: Text { color: Theme.textDim; font { pixelSize: 11; weight: Font.DemiBold; letterSpacing: 0.8 } }

	// ---------------------------------------------------------------- top row
	Item {
		id: top
		width: parent.width
		height: 62
		Row {
			x: 22
			anchors.verticalCenter: parent.verticalCenter
			spacing: 10
			Icon { name: root.saving ? "download" : root.folderOnly ? "folder" : "upload"; size: 22; color: Theme.slider; anchors.verticalCenter: parent.verticalCenter }
			Column {
				anchors.verticalCenter: parent.verticalCenter
				Text { text: root.heading; color: Theme.text; font { pixelSize: 16; weight: Font.Bold } }
				Text { visible: root.appName !== ""; text: "Asked for by " + root.appName; color: Theme.textDim; font.pixelSize: 12 }
			}
		}
		FilesSearch {
			id: search
			app: root
			visible: !root.saving && !root.folderOnly
			x: 260
			width: parent.width - x - 96
			anchors.verticalCenter: parent.verticalCenter
		}
		Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: FilesLook.line }
	}

	// ---------------------------------------------------------------- left side
	Item {
		id: side
		anchors { top: top.bottom; bottom: bottom.top }
		width: root.saving || root.folderOnly ? 300 : 236

		component Entry: Rectangle {
			id: entry
			property string text
			property string sub
			property string icon
			property color dot: "transparent"
			property var count
			property int indent: 0
			property bool current: false
			signal clicked
			x: 10
			width: parent.width - 20
			height: sub ? 50 : 38
			radius: 9
			color: Qt.alpha(Theme.text, current ? 0.12 : entryHit.containsMouse ? 0.06 : 0)
			Rectangle { visible: entry.current; x: 0; anchors.verticalCenter: parent.verticalCenter; width: 3; height: 16; radius: 1.5; color: Theme.slider }
			Icon { visible: entry.icon !== ""; x: 14 + entry.indent; anchors.verticalCenter: parent.verticalCenter; name: entry.icon; size: 16; color: Theme.textDim }
			Rectangle { visible: entry.icon === ""; x: 18 + entry.indent; anchors.verticalCenter: parent.verticalCenter; width: 9; height: 9; radius: 4.5; color: entry.dot }
			Column {
				x: 40 + entry.indent
				width: parent.width - x - 44
				anchors.verticalCenter: parent.verticalCenter
				Text { width: parent.width; text: entry.text; elide: Text.ElideRight; color: Theme.text; font.pixelSize: 13 }
				Text { visible: entry.sub !== ""; width: parent.width; text: entry.sub; elide: Text.ElideMiddle; color: Theme.textDim; font.pixelSize: 11 }
			}
			Text { anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter } text: entry.count ?? ""; color: Theme.textDim; font.pixelSize: 12 }
			MouseArea { id: entryHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: entry.clicked() }
		}

		Flickable {
			anchors { fill: parent; topMargin: 10; bottomMargin: other.visible ? other.height + 16 : 0 }
			contentHeight: sideColumn.height + 20
			clip: true
			boundsBehavior: Flickable.StopAtBounds
			Column {
				id: sideColumn
				width: side.width
				spacing: 2
				// Opening: all, recent, and the tags
				Entry { visible: !root.saving && !root.folderOnly; text: "All files"; icon: "home"; count: root.tagData.all; current: root.view === "all"; onClicked: root.view = "all" }
				Entry { visible: !root.saving && !root.folderOnly; text: "Recently opened"; icon: "history"; count: root.tagData.recent; current: root.view === "recent"; onClicked: root.view = "recent" }
				Label { visible: !root.saving && !root.folderOnly; x: 24; topPadding: 14; bottomPadding: 6; text: "TAGS" }
				Repeater {
					model: root.saving || root.folderOnly ? [] : root.tagsInOrder
					Entry {
						required property var modelData
						// Tags inside another show while that one (or one of its own) is picked
						visible: !modelData.parent || root.view === "tag:" + modelData.parent || root.view === "tag:" + modelData.id
							|| root.tagsInOrder.some(t => t.parent === modelData.parent && root.view === "tag:" + t.id)
						text: modelData.name
						dot: modelData.color
						indent: modelData.parent ? 16 : 0
						count: modelData.count
						current: root.view === "tag:" + modelData.id
						onClicked: root.view = "tag:" + modelData.id
					}
				}
				// Saving and folders: the places
				Label { visible: root.saving || root.folderOnly; x: 24; topPadding: 4; bottomPadding: 6; text: root.saving ? "SAVE IN" : "FOLDERS" }
				Repeater {
					model: root.saving || root.folderOnly ? root.places : []
					Entry {
						required property var modelData
						required property int index
						visible: modelData.why !== "used a lot" || index < 16
						text: modelData.name
						sub: modelData.short + (modelData.why === "where the app asked" ? " · the app's pick" : "")
						icon: "folder"
						count: modelData.count
						current: root.place === modelData.path
						onClicked: root.place = modelData.path
					}
				}
			}
		}
		// Somewhere else: a folder typed in
		Rectangle {
			id: other
			visible: root.saving || root.folderOnly
			anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 12 }
			height: 40
			radius: 12
			color: FilesLook.surface
			border { width: 1; color: Qt.alpha(otherInput.activeFocus ? Theme.slider : Theme.text, otherInput.activeFocus ? 0.9 : 0.12) }
			Icon { id: otherIcon; x: 12; anchors.verticalCenter: parent.verticalCenter; name: "folder"; size: 15; color: Theme.textDim }
			TextInput {
				id: otherInput
				anchors { left: otherIcon.right; leftMargin: 8; right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
				color: Theme.text
				font.pixelSize: 13
				clip: true
				selectByMouse: true
				Text { visible: !parent.text; text: "Another folder: ~/…"; color: Theme.textDim; font: parent.font }
				onAccepted: {
					const want = text.trim().replace(/^~(?=\/|$)/, Quickshell.env("HOME")).replace(/\/$/, "");
					root.backend.ask("exists", { path: want }, m => {
						if (!m.folder) { root.say("There is no folder " + text.trim()); return; }
						root.place = want;
						otherInput.text = "";
						root.forceActiveFocus();
					});
				}
				Keys.onEscapePressed: { text = ""; root.forceActiveFocus(); }
			}
		}
	}
	Rectangle { anchors { top: side.top; bottom: side.bottom; left: side.right } width: 1; color: FilesLook.line }

	// ---------------------------------------------------------------- the middle
	Item {
		id: middle
		anchors { left: side.right; leftMargin: 1; right: parent.right; top: top.bottom; bottom: bottom.top }

		// Saving: the name and the tags it gets
		Column {
			id: saveBox
			visible: root.saving
			x: 24
			y: 20
			width: parent.width - 48
			spacing: 14
			Column {
				width: parent.width
				spacing: 8
				Label { text: "NAME" }
				Rectangle {
					width: parent.width
					height: 46
					radius: 14
					color: FilesLook.surface
					border { width: 1; color: Qt.alpha(nameField.activeFocus ? Theme.slider : Theme.text, nameField.activeFocus ? 0.9 : 0.12) }
					TextInput {
						id: nameField
						anchors { left: parent.left; leftMargin: 16; right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
						text: root.req.name ?? ""
						color: Theme.text
						font.pixelSize: 15
						clip: true
						selectByMouse: true
						Component.onCompleted: if (root.saving) {
							forceActiveFocus();
							const dot = text.lastIndexOf(".");
							select(0, dot > 0 ? dot : text.length); // the name without its ending
						}
						onAccepted: root.accept()
						Keys.onEscapePressed: root.cancel()
					}
				}
			}
			Column {
				width: parent.width
				spacing: 8
				Label { text: "TAGS IT GETS" }
				Flow {
					width: parent.width
					spacing: 6
					Repeater {
						model: root.saveTags
						TagChip {
							required property var modelData
							name: modelData.name
							tone: modelData.color
							removable: true
							size: 26
							onRemoved: root.saveTags = root.saveTags.filter(t => t.id !== modelData.id)
						}
					}
					Rectangle {
						id: addButton
						width: addText.width + 22
						height: 26
						radius: 13
						color: "transparent"
						border { width: 1; color: Qt.alpha(Theme.text, addHit.containsMouse ? 0.4 : 0.2) }
						Text { id: addText; anchors.centerIn: parent; text: "+ Add tag"; color: Theme.textDim; font.pixelSize: 12 }
						MouseArea { id: addHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: tagMenu.show(addButton) }
					}
					Text { height: 26; verticalAlignment: Text.AlignVCenter; text: "Its tagging rules add the rest by themselves."; color: Theme.textDim; font.pixelSize: 12 }
				}
			}
			Label { topPadding: 6; text: "ALREADY IN " + (root.places.find(p => p.path === root.place)?.name ?? root.place.split("/").pop()).toUpperCase() + " · CLICK ONE TO SAVE OVER IT" }
		}
		Text {
			visible: root.folderOnly
			x: 24
			y: 18
			width: parent.width - 48
			wrapMode: Text.Wrap
			text: (root.mode === "files" ? "The files are saved in the folder you pick. " : "") + "These are the files in " + FilesLook.tilde(root.place) + ", most used first."
			color: Theme.textDim
			font.pixelSize: 13
		}
		FileTable {
			id: table
			app: root
			anchors { left: parent.left; right: parent.right; bottom: parent.bottom; top: parent.top; topMargin: root.saving ? saveBox.height + 28 : root.folderOnly ? 48 : 0 }
		}
	}

	// ---------------------------------------------------------------- bottom row
	Item {
		id: bottom
		anchors.bottom: parent.bottom
		width: parent.width
		height: 66
		Rectangle { width: parent.width; height: 1; color: FilesLook.line }
		Row {
			x: 16
			anchors.verticalCenter: parent.verticalCenter
			spacing: 6
			Flat {
				id: filterButton
				visible: (root.req.filters?.length ?? 0) > 1 && !root.folderOnly
				text: root.req.filters?.[root.filterIndex]?.name ?? ""
				icon: "filter"
				on: true
				onClicked: filterMenu.show(filterButton)
			}
			Text {
				anchors.verticalCenter: parent.verticalCenter
				width: Math.min(implicitWidth, bottom.width - 640)
				elide: Text.ElideMiddle
				text: root.classicMode ? (root.saving ? "Saves as " + FilesLook.tilde(root.classicDir + "/" + root.nameField_text()) : root.folderOnly ? FilesLook.tilde(root.classicDir)
						: root.classicChosen.length > 1 ? root.classicChosen.length + " files picked" : root.classicChosen.length === 1 ? FilesLook.tilde(root.classicChosen[0]) : "Pick a file")
					: root.replacing ? "There is already a " + root.nameField_text() + " there. Save again to replace it."
					: root.saving ? (root.target ? "Saves as " + FilesLook.tilde(root.target) : "Give it a name")
					: root.folderOnly ? FilesLook.tilde(root.place)
					: root.chosenIds.length > 1 ? root.chosenIds.length + " files picked"
					: root.chosenIds.length === 1 ? FilesLook.tilde(root.chosen[root.chosenIds[0]]) : (root.many ? "Pick one or more (Ctrl+click adds)" : "Pick a file")
				color: root.replacing ? Theme.danger : Theme.textDim
				font.pixelSize: 13
			}
		}
		Row {
			anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
			spacing: 8
			Flat { text: root.classicMode ? "Files Plus picker" : "Classic picker"; icon: root.classicMode ? "search" : "folder"; anchors.verticalCenter: parent.verticalCenter; onClicked: root.classic() }
			PillButton { height: 38; text: "Cancel"; onClicked: root.cancel() }
			PillButton { height: 38; text: root.replacing ? "Replace" : root.acceptText; strong: true; enabled: root.ready; opacity: enabled ? 1 : 0.45; onClicked: root.accept() }
		}
	}
	function nameField_text(): string { return nameField.text.trim(); }

	// Short notes
	Rectangle {
		anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: root.message ? 84 : -50 }
		Behavior on anchors.bottomMargin { NumberAnimation { duration: Theme.ms(220); easing.type: Easing.OutCubic } }
		width: note.width + 36
		height: 40
		radius: 20
		color: Theme.text
		z: 40
		Text { id: note; anchors.centerIn: parent; text: root.message; color: Theme.inverse; font { pixelSize: 13; weight: Font.DemiBold } }
	}

	FilesPopup {
		id: filterMenu
		boxWidth: 260
		above: true
		Column {
			x: 6
			y: 6
			width: 248
			Repeater {
				model: root.req.filters ?? []
				Rectangle {
					required property var modelData
					required property int index
					width: 248
					height: 36
					radius: 9
					color: Qt.alpha(Theme.text, filterHit.containsMouse ? 0.1 : 0)
					Text { x: 12; width: 200; elide: Text.ElideRight; anchors.verticalCenter: parent.verticalCenter; text: modelData.name; color: Theme.text; font.pixelSize: 13 }
					Icon { visible: root.filterIndex === index; anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter } name: "check"; size: 15 }
					MouseArea { id: filterHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { root.filterIndex = index; filterMenu.hide(); } }
				}
			}
		}
	}
	FilesPopup {
		id: tagMenu
		boxWidth: 280
		Flickable {
			x: 6
			y: 6
			width: 268
			height: Math.min(tagList.height, 320)
			contentHeight: tagList.height
			clip: true
			Column {
				id: tagList
				width: parent.width
				Repeater {
					model: root.tagsInOrder
					Rectangle {
						required property var modelData
						readonly property bool on: root.saveTags.some(t => t.id === modelData.id)
						width: 268
						height: 34
						radius: 9
						color: Qt.alpha(Theme.text, tagHit.containsMouse ? 0.1 : 0)
						Rectangle { x: modelData.parent ? 28 : 12; anchors.verticalCenter: parent.verticalCenter; width: 9; height: 9; radius: 4.5; color: modelData.color }
						Text { x: modelData.parent ? 46 : 30; anchors.verticalCenter: parent.verticalCenter; text: modelData.name; color: Theme.text; font.pixelSize: 13 }
						Icon { visible: parent.on; anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter } name: "check"; size: 15 }
						MouseArea {
							id: tagHit
							anchors.fill: parent
							hoverEnabled: true
							cursorShape: Qt.PointingHandCursor
							onClicked: root.saveTags = parent.on ? root.saveTags.filter(t => t.id !== modelData.id) : root.saveTags.concat([{ id: modelData.id, name: modelData.name, color: modelData.color }])
						}
					}
				}
			}
		}
	}
	Item { id: layer; anchors.fill: parent; z: 60 }

	// ---------------------------------------------------------------- Classic: plain folders
	Rectangle {
		id: classicPane
		visible: root.classicMode
		anchors { top: top.bottom; bottom: bottom.top; left: parent.left; right: parent.right; topMargin: 1 }
		z: 30
		color: FilesLook.background ?? Theme.base ?? "#17151f"
		MouseArea { anchors.fill: parent } // nothing under it

		// The usual places, then the whole computer and the drives
		readonly property string home: Quickshell.env("HOME")
		readonly property var places: [
			{ name: "Home", path: home, icon: "home" },
			{ name: "Desktop", path: home + "/Desktop", icon: "folder" },
			{ name: "Documents", path: home + "/Documents", icon: "folder" },
			{ name: "Downloads", path: home + "/Downloads", icon: "download" },
			{ name: "Music", path: home + "/Music", icon: "folder" },
			{ name: "Pictures", path: home + "/Pictures", icon: "folder" },
			{ name: "Videos", path: home + "/Videos", icon: "folder" },
			{ name: "The whole computer", path: "/", icon: "disk" }
		]
		FolderListModel {
			id: drives
			folder: "file:///run/media/" + (Quickshell.env("USER") || "")
			showFiles: false
			showDotAndDotDot: false
		}
		Flickable {
			id: classicSide
			anchors { top: parent.top; bottom: parent.bottom; left: parent.left; topMargin: 10 }
			width: 236
			contentHeight: placeCol.height + 20
			clip: true
			boundsBehavior: Flickable.StopAtBounds
			Column {
				id: placeCol
				width: parent.width
				spacing: 2
				Label { x: 24; bottomPadding: 6; text: "PLACES" }
				Repeater {
					model: classicPane.places
					ClassicPlace { required property var modelData; text: modelData.name; icon: modelData.icon; path: modelData.path }
				}
				Label { visible: drives.count > 0; x: 24; topPadding: 12; bottomPadding: 6; text: "DRIVES" }
				Repeater {
					model: drives
					ClassicPlace { required property string fileName; required property string filePath; text: fileName; icon: "disk"; path: filePath }
				}
			}
		}
		Rectangle { anchors { top: parent.top; bottom: parent.bottom; left: classicSide.right } width: 1; color: FilesLook.line }

		Item {
			id: classicMain
			anchors { top: parent.top; bottom: parent.bottom; left: classicSide.right; right: parent.right; leftMargin: 1 }
			// Up, where it is (type a folder there to go to it), and dot folders
			Row {
				id: pathRow
				x: 16; y: 12
				spacing: 8
				Rectangle {
					width: 36; height: 36; radius: 10
					opacity: root.classicDir !== "/" ? 1 : 0.35
					color: Qt.alpha(Theme.text, upHit.containsMouse ? 0.12 : 0.06)
					Icon { anchors.centerIn: parent; name: "up"; size: 16 }
					MouseArea { id: upHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: classicPane.go(root.classicDir.replace(/\/[^\/]*$/, "") || "/") }
				}
				Rectangle {
					width: classicMain.width - 32 - 36 - hiddenButton.width - 16
					height: 36
					radius: 10
					color: FilesLook.surface
					border { width: 1; color: Qt.alpha(pathInput.activeFocus ? Theme.slider : Theme.text, pathInput.activeFocus ? 0.9 : 0.12) }
					TextInput {
						id: pathInput
						anchors { left: parent.left; leftMargin: 12; right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
						text: activeFocus ? text : FilesLook.tilde(root.classicDir)
						onActiveFocusChanged: if (activeFocus) { text = FilesLook.tilde(root.classicDir); selectAll(); }
						color: Theme.text
						font.pixelSize: 13
						clip: true
						selectByMouse: true
						onAccepted: {
							const want = text.trim().replace(/^~(?=\/|$)/, classicPane.home).replace(/(.)\/$/, "$1");
							root.backend.ask("exists", { path: want }, m => {
								if (!m.folder) { root.say("There is no folder " + text.trim()); return; }
								classicPane.go(want);
								root.forceActiveFocus();
							});
						}
						Keys.onEscapePressed: root.forceActiveFocus()
					}
				}
				Flat {
					id: hiddenButton
					text: "Hidden folders"
					icon: root.classicHidden ? "eye" : "eye-off"
					on: root.classicHidden
					onClicked: root.classicHidden = !root.classicHidden
				}
			}
			// Saving: the name
			Rectangle {
				id: classicName
				visible: root.saving
				anchors { left: parent.left; right: parent.right; top: pathRow.bottom; margins: 16; topMargin: 10 }
				height: visible ? 40 : 0
				radius: 10
				color: FilesLook.surface
				border { width: 1; color: Qt.alpha(Theme.text, 0.12) }
				Text { id: nameLabel; x: 12; anchors.verticalCenter: parent.verticalCenter; text: "Name"; color: Theme.textDim; font.pixelSize: 12 }
				TextInput {
					anchors { left: nameLabel.right; leftMargin: 10; right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
					text: nameField.text
					onTextEdited: nameField.text = text
					color: Theme.text
					font.pixelSize: 13
					clip: true
					selectByMouse: true
					onAccepted: root.accept()
				}
			}
			FolderListModel {
				id: listing
				folder: root.classicMode ? "file://" + root.classicDir : ""
				showDirsFirst: true
				showDotAndDotDot: false
				showHidden: root.classicHidden
				sortCaseSensitive: false
				nameFilters: root.folderOnly || !root.exts.length ? [] : root.exts.map(e => "*." + e)
			}
			// The list: folders first; a click on one goes in. Files: picked with a click (double: at once)
			ListView {
				id: classicList
				anchors { left: parent.left; right: parent.right; top: classicName.visible ? classicName.bottom : pathRow.bottom; bottom: parent.bottom; topMargin: 10; bottomMargin: 8; leftMargin: 8; rightMargin: 8 }
				clip: true
				boundsBehavior: Flickable.StopAtBounds
				model: listing
				delegate: Rectangle {
					id: entryRow
					required property string fileName
					required property string filePath
					required property bool fileIsDir
					required property var fileSize
					required property var fileModified
					readonly property bool chosen: root.classicChosen.includes(filePath)
					readonly property bool usable: fileIsDir || !root.folderOnly
					width: classicList.width
					height: 38
					radius: 9
					opacity: usable ? 1 : 0.4
					color: Qt.alpha(Theme.text, chosen ? 0.14 : rowHit.containsMouse && usable ? 0.06 : 0)
					Icon { id: rowIcon; x: 12; anchors.verticalCenter: parent.verticalCenter; name: entryRow.fileIsDir ? "folder" : "file"; size: 16; color: entryRow.fileIsDir ? "#ffd58a" : Theme.textDim }
					Text {
						anchors { left: rowIcon.right; leftMargin: 10; right: info.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
						text: entryRow.fileName
						elide: Text.ElideMiddle
						color: Theme.text
						font.pixelSize: 13
					}
					Text {
						id: info
						anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
						text: (entryRow.fileIsDir ? "" : FilesLook.size(entryRow.fileSize) + "  ·  ") + Qt.formatDate(entryRow.fileModified, "d MMM yyyy")
						color: Theme.textDim
						font.pixelSize: 12
					}
					MouseArea {
						id: rowHit
						anchors.fill: parent
						hoverEnabled: true
						cursorShape: entryRow.usable ? Qt.PointingHandCursor : Qt.ArrowCursor
						onClicked: mouse => {
							if (entryRow.fileIsDir) { classicPane.go(entryRow.filePath); return; }
							if (root.folderOnly) return;
							if (root.saving) { nameField.text = entryRow.fileName; return; }
							const add = root.many && (mouse.modifiers & (Qt.ControlModifier | Qt.ShiftModifier));
							const was = root.classicChosen;
							root.classicChosen = add ? (was.includes(entryRow.filePath) ? was.filter(p => p !== entryRow.filePath) : was.concat([entryRow.filePath])) : [entryRow.filePath];
						}
						onDoubleClicked: if (!entryRow.fileIsDir && !root.folderOnly) { if (!root.saving) root.classicChosen = [entryRow.filePath]; root.accept(); }
					}
				}
				Text {
					anchors.centerIn: parent
					visible: listing.status === FolderListModel.Ready && listing.count === 0
					text: root.classicHidden ? "Nothing in here" : "Nothing in here (Hidden folders shows the ones starting with a dot)"
					color: Theme.textDim
					font.pixelSize: 13
				}
			}
		}
		function go(path: string): void {
			root.classicDir = path || "/";
			if (!root.saving) root.classicChosen = [];
			classicList.positionViewAtBeginning();
		}
	}
	component ClassicPlace: Rectangle {
		id: cp
		property string text
		property string icon
		property string path
		readonly property bool current: root.classicDir === path
		x: 10
		width: parent.width - 20
		height: 36
		radius: 9
		color: Qt.alpha(Theme.text, current ? 0.12 : cpHit.containsMouse ? 0.06 : 0)
		Rectangle { visible: cp.current; anchors.verticalCenter: parent.verticalCenter; width: 3; height: 16; radius: 1.5; color: Theme.slider }
		Icon { x: 14; anchors.verticalCenter: parent.verticalCenter; name: cp.icon; size: 16; color: Theme.textDim }
		Text { x: 40; width: parent.width - 48; anchors.verticalCenter: parent.verticalCenter; text: cp.text; elide: Text.ElideRight; color: Theme.text; font.pixelSize: 13 }
		MouseArea { id: cpHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: classicPane.go(cp.path) }
	}
}
