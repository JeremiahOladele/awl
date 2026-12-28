import Quickshell
import Quickshell.Io
import QtQuick

// The left side of Files Plus: all files, recent, untagged, then every tag (tags inside tags fold
// open), groups, and the pages for tags, rules and the smart engine. A player sits at the bottom
// while music plays.
Item {
	id: root
	required property var app
	clip: true

	readonly property var tree: { // top tags, each followed by its own tags when open
		const tags = app.tagData.tags;
		const out = [];
		const add = (t, depth) => {
			const kids = tags.filter(k => k.parent === t.id);
			out.push({ tag: t, depth: depth, kids: kids.length });
			if (app.expanded[t.id]) for (const k of kids) add(k, depth + 1);
		};
		for (const t of tags) if (!t.parent) add(t, 0);
		return out;
	}
	property var engine: ({})
	// drives plugged in (scripts/drives.py): shown here to open, with eject beside each
	property var plugged: []
	property string ejecting: ""
	Process {
		running: true
		command: ["python3", Quickshell.shellPath("scripts/drives.py"), "watch"]
		stdout: SplitParser { onRead: line => { try { root.plugged = JSON.parse(line).drives ?? root.plugged; } catch (e) {} } }
	}
	Process {
		id: driveJob
		property string then: "" // after mounting: the folder to show
		stdout: SplitParser {
			onRead: line => {
				let m;
				try { m = JSON.parse(line); } catch (e) { return; }
				if (m.ok && m.mount) root.app.show("folder:" + m.mount);
				else if (m.ok && root.app.view.startsWith("folder:" + root.ejecting)) root.app.show("all");
				root.ejecting = "";
			}
		}
	}
	function openDrive(d: var): void {
		if (d.mount) { root.app.show("folder:" + d.mount); return; }
		if (driveJob.running) return;
		driveJob.command = ["python3", Quickshell.shellPath("scripts/drives.py"), "mount", d.device];
		driveJob.running = true;
	}
	function ejectDrive(d: var): void {
		if (driveJob.running) return;
		root.ejecting = d.mount;
		driveJob.command = ["python3", Quickshell.shellPath("scripts/drives.py"), "eject", d.disk];
		driveJob.running = true;
	}
	Timer {
		id: engineTick
		interval: 3000
		running: root.app.backend.ready
		repeat: true
		triggeredOnStart: true
		// Not again while the last ask is unanswered: on a big index the answer can take longer than
		// the timer, and asks piling up would keep every other request (pause, rules…) waiting.
		property real askedAt: 0
		onTriggered: {
			if (engineTick.askedAt && Date.now() - engineTick.askedAt < 30000) return;
			engineTick.askedAt = Date.now();
			root.app.backend.ask("engine", {}, m => { engineTick.askedAt = 0; root.engine = m; });
		}
	}

	component Entry: Rectangle {
		id: entry
		property string text
		property string icon
		property string count
		property bool current: false
		property color dot: "transparent"
		property bool dashed: false
		property int depth: 0
		property int kids: 0
		property bool open: false
		property string extra
		property color extraColor: Theme.textDim
		signal clicked
		signal folded
		width: list.width
		height: 34
		radius: 10
		color: Qt.alpha(Theme.text, current ? 0.13 : hit.containsMouse ? 0.07 : 0)
		Rectangle { visible: entry.current; x: 3; anchors.verticalCenter: parent.verticalCenter; width: 3; height: 16; radius: 1.5; color: Theme.slider }
		Icon {
			id: fold
			visible: entry.kids > 0
			x: 4 + entry.depth * 18
			anchors.verticalCenter: parent.verticalCenter
			name: entry.open ? "down" : "right"
			size: 13
			color: Theme.textDim
			MouseArea { anchors { fill: parent; margins: -6 } cursorShape: Qt.PointingHandCursor; onClicked: entry.folded() }
		}
		Icon { id: mark; visible: entry.icon !== ""; x: 12; anchors.verticalCenter: parent.verticalCenter; name: entry.icon; size: 16; color: entry.current ? Theme.text : Theme.textDim }
		Rectangle {
			id: blob
			visible: entry.icon === ""
			x: 22 + entry.depth * 18
			anchors.verticalCenter: parent.verticalCenter
			width: 10
			height: 10
			radius: 5
			color: entry.dashed ? "transparent" : entry.dot
			border { width: entry.dashed ? 2 : 0; color: entry.dot }
		}
		Text {
			anchors { left: entry.icon ? mark.right : blob.right; leftMargin: 10; right: num.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
			text: entry.text
			elide: Text.ElideRight
			color: entry.depth ? Qt.alpha(Theme.text, 0.86) : Theme.text
			font { pixelSize: 13; weight: entry.current ? Font.DemiBold : Font.Normal }
		}
		Text {
			id: num
			anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
			text: entry.extra || entry.count
			color: entry.extra ? entry.extraColor : Theme.textDim
			font.pixelSize: 11
		}
		MouseArea { id: hit; anchors { fill: parent; leftMargin: entry.kids ? fold.x + fold.width + 4 : 0 } hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: entry.clicked() }
	}
	component Heading: Item {
		property alias text: words.text
		property bool adds: false
		signal add
		width: list.width
		height: 34
		Text { id: words; x: 12; anchors { bottom: parent.bottom; bottomMargin: 7 } color: Theme.textDim; font { pixelSize: 11; weight: Font.DemiBold; letterSpacing: 0.8 } }
		Icon {
			visible: parent.adds
			anchors { right: parent.right; rightMargin: 10; verticalCenter: words.verticalCenter }
			name: "plus"
			size: 15
			color: Theme.textDim
			MouseArea { anchors { fill: parent; margins: -6 } cursorShape: Qt.PointingHandCursor; onClicked: parent.parent.add() }
		}
	}

	Flickable {
		anchors { fill: parent; topMargin: 10; bottomMargin: foot.height + 8 }
		contentHeight: list.height
		clip: true
		boundsBehavior: Flickable.StopAtBounds
		Column {
			id: list
			x: 10
			width: root.width - 20
			spacing: 2
			Entry { text: "All files"; icon: "home"; count: root.app.tagData.all.toLocaleString(); current: root.app.view === "all" && root.app.page === "files"; onClicked: root.app.show("all") }
			Entry { text: "Home folder"; icon: "folder"; current: root.app.view.startsWith("folder:" + Quickshell.env("HOME")) && !root.app.view.startsWith("folder:" + Quickshell.env("HOME") + "/Vaults/") && root.app.page === "files"; onClicked: root.app.show("folder:" + Quickshell.env("HOME")) }
			Entry { text: "Recently opened"; icon: "history"; count: root.app.tagData.recent; current: root.app.view === "recent" && root.app.page === "files"; onClicked: root.app.show("recent") }
			Entry { text: "Untagged"; icon: "tag"; count: root.app.tagData.untagged; current: root.app.view === "untagged" && root.app.page === "files"; onClicked: root.app.show("untagged") }
			Entry { text: "Recycle bin"; icon: "trash"; count: root.app.tagData.bin ?? 0; current: root.app.view === "bin" && root.app.page === "files"; onClicked: root.app.show("bin") }
			Entry { visible: (root.app.tagData.hidden ?? 0) > 0 || root.app.view === "hidden"; text: "Hidden"; icon: "eye-off"; count: root.app.tagData.hidden ?? 0; current: root.app.view === "hidden" && root.app.page === "files"; onClicked: root.app.show("hidden") }
			// Vaults: a locked one opens with its key drive, fingerprint or code; an open one locks from its mark
			Heading { text: "VAULTS"; adds: true; onAdd: root.app.vaults.lockFiles([], null) }
			Repeater {
				model: root.app.vaults.list
				Entry {
					id: vaultEntry
					required property var modelData
					text: modelData.name
					icon: modelData.open ? "unlock" : "lock"
					extra: modelData.open ? "Lock" : ""
					current: modelData.open && root.app.view === "folder:" + modelData.folder && root.app.page === "files"
					onClicked: root.app.vaults.unlock(modelData, vaultEntry, null)
					HoverHandler { id: vaultHover }
					MouseArea { // delete it (asks first)
						visible: vaultHover.hovered || containsMouse
						anchors { right: parent.right; rightMargin: modelData.open ? 38 : 4; top: parent.top; bottom: parent.bottom }
						width: 28
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onClicked: root.app.vaults.askDelete(modelData, vaultEntry)
						Rectangle {
							anchors.centerIn: parent
							width: 24; height: 24; radius: 7
							color: parent.containsMouse ? Qt.alpha(Theme.danger, 0.18) : Qt.alpha(Theme.text, 0.06)
							Icon { anchors.centerIn: parent; name: "trash"; size: 14; color: parent.parent.containsMouse ? Theme.danger : Theme.textDim }
						}
						Tip { visible: parent.containsMouse; text: "Delete this vault" }
					}
					MouseArea { // lock it again
						visible: modelData.open
						anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
						width: 34
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onClicked: root.app.vaults.lock(modelData, root.app.vaults.stuck === modelData.id)
						Tip { visible: parent.containsMouse; text: root.app.vaults.stuck === modelData.id ? "Lock anyway" : "Lock it" }
					}
				}
			}
			Text {
				visible: root.app.vaults.list.length === 0
				x: 12
				width: parent.width - 24
				wrapMode: Text.Wrap
				text: "Lock files with a key drive, your fingerprint or a code: choose them, then Lock."
				color: Theme.textDim
				font.pixelSize: 11
				bottomPadding: 6
			}
			Heading { visible: root.plugged.length > 0; height: visible ? 34 : 0; text: "DRIVES" }
			Repeater {
				model: root.plugged
				Entry {
					required property var modelData
					text: modelData.name
					icon: "disk"
					extra: root.ejecting && root.ejecting === modelData.mount ? "Ejecting…" : modelData.mount ? "⏏" : ""
					current: modelData.mount !== "" && root.app.view === "folder:" + modelData.mount && root.app.page === "files"
					onClicked: root.openDrive(modelData)
					MouseArea { // the eject mark
						visible: modelData.mount !== "" && !root.ejecting
						anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
						width: 34
						cursorShape: Qt.PointingHandCursor
						onClicked: root.ejectDrive(modelData)
						Tip { visible: parent.containsMouse; text: "Eject: safe to pull out" }
						hoverEnabled: true
					}
				}
			}
			Heading { text: "TAGS"; adds: true; onAdd: { root.app.page = "tags"; root.app.newTag = true; } }
			Repeater {
				model: root.tree
				Entry {
					required property var modelData
					text: modelData.tag.name
					count: modelData.tag.count
					dot: modelData.tag.color
					dashed: modelData.tag.smart
					depth: modelData.depth
					kids: modelData.kids
					open: !!root.app.expanded[modelData.tag.id]
					current: root.app.view === "tag:" + modelData.tag.id && root.app.page === "files"
					onClicked: root.app.show("tag:" + modelData.tag.id)
					onFolded: {
						const e = Object.assign({}, root.app.expanded);
						e[modelData.tag.id] = !e[modelData.tag.id];
						root.app.expanded = e;
					}
				}
			}
			Heading { visible: root.app.tagData.groups.length > 0; text: "GROUPS" }
			Repeater {
				model: root.app.tagData.groups
				Entry {
					required property var modelData
					text: modelData.name
					icon: "link"
					count: modelData.count
					current: root.app.view === "group:" + modelData.id && root.app.page === "files"
					onClicked: root.app.show("group:" + modelData.id)
				}
			}
			Item { width: 1; height: 10 }
			Entry { text: "Free up space"; icon: "disk"; current: root.app.page === "space"; onClicked: root.app.page = "space" }
			Entry { text: "Tags"; icon: "tag"; current: root.app.page === "tags"; onClicked: root.app.page = "tags" }
			Entry { text: "Tagging rules"; icon: "sliders"; current: root.app.page === "rules"; onClicked: root.app.page = "rules" }
			Entry {
				text: "Smart engine"
				icon: "spark"
				current: root.app.page === "smart"
				readonly property var e: root.engine
				extra: !e.state ? "" : e.state === "off" ? "Off" : e.state === "waiting" ? "Waiting" : e.all && e.read < e.all ? "Reading " + Math.floor(100 * e.read / e.all) + "%" : "Up to date"
				extraColor: e.state === "waiting" || e.state === "off" ? Theme.warning : Theme.good
				onClicked: root.app.page = "smart"
			}
			// Migration mode (files.py): offered when a great many files are waiting to be read, as after
			// moving a whole drive's worth in; reads several at once until they're done, then ends by itself.
			Rectangle {
				id: migration
				readonly property var e: root.engine
				readonly property bool on: !!(e.settings && e.settings.migration)
				readonly property int still: e.all && e.read !== undefined ? e.all - e.read : 0
				property bool notNow: false
				visible: on || (still > 50000 && !notNow && e.state !== "off")
				width: parent.width
				height: visible ? inside.implicitHeight + 24 : 0
				radius: 14
				color: Qt.alpha(on ? Theme.good : Theme.slider, 0.12)
				border { width: 1; color: Qt.alpha(on ? Theme.good : Theme.slider, 0.3) }
				function turn(value: bool): void {
					root.app.backend.ask("engine-set", { key: "migration", value: value }, () => {
						engineTick.askedAt = 0;
						root.app.backend.ask("engine", {}, m => root.engine = m);
					});
				}
				Column {
					id: inside
					anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
					spacing: 6
					Text {
						text: migration.on ? "Migration mode" : "Lots of new files"
						color: Theme.text
						font { pixelSize: 13; weight: Font.DemiBold }
					}
					Text {
						width: parent.width
						wrapMode: Text.Wrap
						text: migration.on
							? `Reading ${migration.e.readers ?? "several"} files at once, even while something is full screen. ${migration.still.toLocaleString()} still to go; it goes back to normal by itself when they're done.`
							: `${migration.still.toLocaleString()} files are still to be read. Migration mode reads several at once, using the whole computer, so they're tagged and easy to find much sooner.`
						color: Theme.textDim
						font.pixelSize: 11
					}
					Row {
						spacing: 8
						Rectangle {
							width: goText.implicitWidth + 22; height: 26; radius: 13
							color: Qt.alpha(migration.on ? Theme.text : Theme.slider, goHit.containsMouse ? 0.3 : 0.2)
							Text { id: goText; anchors.centerIn: parent; text: migration.on ? "Stop" : "Start migration mode"; color: Theme.text; font { pixelSize: 11; weight: Font.DemiBold } }
							MouseArea { id: goHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: migration.turn(!migration.on) }
						}
						Rectangle {
							visible: !migration.on
							width: laterText.implicitWidth + 22; height: 26; radius: 13
							color: Qt.alpha(Theme.text, laterHit.containsMouse ? 0.12 : 0.06)
							Text { id: laterText; anchors.centerIn: parent; text: "Not now"; color: Theme.textDim; font.pixelSize: 11 }
							MouseArea { id: laterHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: migration.notNow = true }
						}
					}
				}
			}
		}
	}

	// The music playing, so it can be paused from anywhere
	Rectangle {
		id: foot
		anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 10 }
		height: root.app.playing ? 58 : 0
		visible: height > 0
		radius: 14
		color: FilesLook.surface
		FileThumb { id: art; x: 8; anchors.verticalCenter: parent.verticalCenter; width: 40; height: 40; kind: "audio"; ext: root.app.playing?.ext ?? "" }
		Column {
			anchors { left: art.right; leftMargin: 10; right: playButton.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
			Text { width: parent.width; elide: Text.ElideRight; text: root.app.playing?.name ?? ""; color: Theme.text; font.pixelSize: 12 }
			Text { text: FilesLook.time(root.app.player.position / 1000) + " / " + FilesLook.time(root.app.player.duration / 1000); color: Theme.textDim; font.pixelSize: 11 }
		}
		Rectangle {
			id: playButton
			anchors { right: closeButton.left; rightMargin: 2; verticalCenter: parent.verticalCenter }
			width: 30; height: 30; radius: 15
			color: Qt.alpha(Theme.text, playHit.containsMouse ? 0.12 : 0)
			Icon { anchors.centerIn: parent; name: root.app.player.playbackState === 1 ? "pause" : "play"; size: 16 }
			MouseArea { id: playHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.app.player.playbackState === 1 ? root.app.player.pause() : root.app.player.play() }
		}
		Rectangle {
			id: closeButton
			anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
			width: 30; height: 30; radius: 15
			color: Qt.alpha(Theme.text, stopHit.containsMouse ? 0.12 : 0)
			Icon { anchors.centerIn: parent; name: "close"; size: 14 }
			MouseArea { id: stopHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { root.app.player.stop(); root.app.playing = null; } }
		}
	}
}
