import QtQuick

// Free up space: copies of one file, pictures that look the same, big files never opened, old
// downloads never opened, and the recycle bin. Everything goes to the recycle bin first, so it
// can come back; the space returns when the bin is emptied (by itself after the days set here).
Flickable {
	id: root
	required property var app
	contentHeight: page.height + 40
	clip: true
	boundsBehavior: Flickable.StopAtBounds

	property var data: null
	property bool looking: true
	property var gone: ({}) // files moved to the bin from this page, hidden at once
	function look(): void {
		looking = true;
		app.backend.ask("space", {}, m => { root.data = m; root.looking = false; root.gone = {}; });
	}
	Component.onCompleted: look()
	function bin(fids: var): void {
		const g = Object.assign({}, gone);
		for (const f of fids) g[f] = true;
		gone = g;
		app.backend.ask("bin", { files: fids }, m => { root.app.say(`${m.count} ${m.count === 1 ? "file" : "files"} moved to the recycle bin`); root.app.reload(); });
	}
	readonly property real winnable: {
		if (!data) return 0;
		let n = 0;
		for (const c of data.copies.concat(data.alike)) n += c.files.filter(f => f.id !== c.keep && !gone[f.id]).reduce((a, f) => a + f.size, 0);
		for (const f of data.big.concat(data.downloads)) if (!gone[f.id]) n += f.size;
		return n;
	}

	// Folders nothing here is suggested from
	readonly property var skip: data?.skip ?? []
	function setSkip(paths: var, said: string): void {
		app.backend.ask("engine-set", { key: "spaceSkip", value: paths }, m => {
			if (m.error) { root.app.say(m.error); return; }
			skipPath.text = "";
			root.app.say(said);
			root.look();
		});
	}
	function leaveAlone(path: string): void { if (path.trim()) setSkip(skip.map(f => f.path).concat([path]), "Nothing in that folder will be suggested"); }

	component Card: Rectangle {
		default property alias content: inner.data
		property string title
		property string about
		width: page.width
		height: inner.height + 36
		radius: 16
		color: FilesLook.surface
		Column {
			id: inner
			x: 20
			y: 18
			width: parent.width - 40
			spacing: 10
			Text { text: parent.parent.title; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
			Text { visible: text !== ""; width: parent.width; wrapMode: Text.Wrap; text: parent.parent.about; color: Theme.textDim; font.pixelSize: 12 }
		}
	}
	// One file: picture, name, where, size, and what to do with it
	component FileLine: Rectangle {
		id: fl
		required property var f
		property bool keep: false
		property bool can: true
		width: parent.width
		height: 46
		radius: 10
		visible: !root.gone[f.id]
		color: Qt.alpha(Theme.text, flHit.containsMouse ? 0.06 : 0)
		FileThumb { x: 8; anchors.verticalCenter: parent.verticalCenter; width: 30; height: 30; thumb: fl.f.thumb; kind: fl.f.kind; ext: fl.f.ext }
		Column {
			x: 48
			width: parent.width - 48 - side.width - 16
			anchors.verticalCenter: parent.verticalCenter
			Text { width: parent.width; elide: Text.ElideMiddle; text: fl.f.name; color: Theme.text; font.pixelSize: 13 }
			Text { width: parent.width; elide: Text.ElideMiddle; text: FilesLook.tilde(fl.f.path.slice(0, fl.f.path.lastIndexOf("/"))) + " · " + FilesLook.when(fl.f.mtime); color: Theme.textDim; font.pixelSize: 11 }
		}
		MouseArea { id: flHit; anchors.fill: parent; hoverEnabled: true; onDoubleClicked: root.app.viewPath(fl.f.path) }
		Row {
			id: side
			anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
			spacing: 10
			Text { anchors.verticalCenter: parent.verticalCenter; text: FilesLook.size(fl.f.size); color: Theme.textDim; font.pixelSize: 12 }
			Rectangle {
				visible: fl.keep
				anchors.verticalCenter: parent.verticalCenter
				width: keepText.width + 20; height: 26; radius: 13
				color: Qt.alpha(Theme.good, 0.18)
				Text { id: keepText; anchors.centerIn: parent; text: "Kept"; color: Theme.text; font.pixelSize: 11 }
			}
			PillButton { visible: !fl.keep && fl.can; height: 28; text: "Recycle"; icon: "trash"; onClicked: root.bin([fl.f.id]) }
		}
	}

	Column {
		id: page
		x: 40
		y: 26
		width: Math.min(root.width - 80, 860)
		spacing: 18

		Text { text: "Free up space"; color: Theme.text; font { pixelSize: 22; weight: Font.Bold } }
		Text {
			width: parent.width
			wrapMode: Text.Wrap
			text: "Files here go to the recycle bin first, so they can still come back. The space returns when the bin is emptied."
			color: Theme.textDim
			font.pixelSize: 13
		}

		// How full the disk is
		Card {
			title: root.data ? `${FilesLook.size(root.data.free)} free of ${FilesLook.size(root.data.total)}` : "Looking…"
			about: root.looking ? "Finding copies and files you don't use…" : root.winnable > 0 ? `About ${FilesLook.size(root.winnable)} could be won back below.` : "Nothing to clear up just now."
			Rectangle {
				width: parent.width; height: 10; radius: 5
				color: FilesLook.raised
				Rectangle {
					width: root.data ? parent.width * (1 - root.data.free / root.data.total) : 0
					height: 10; radius: 5
					color: root.data && root.data.free / root.data.total < 0.1 ? Theme.danger : Theme.slider
				}
			}
			PillButton { height: 32; text: "Look again"; icon: "history"; onClicked: root.look() }
		}

		Card {
			title: "Folders to leave alone"
			about: "Nothing in these folders, or in the folders inside them, is suggested here. Good for game mods, where each instance needs its own copy."
			Repeater {
				model: root.skip
				Rectangle {
					required property var modelData
					width: parent.width
					height: 38
					radius: 10
					color: FilesLook.raised
					Icon { x: 12; anchors.verticalCenter: parent.verticalCenter; name: "folder"; size: 16; color: "#ffd58a" }
					Text { x: 38; width: parent.width - 130; anchors.verticalCenter: parent.verticalCenter; elide: Text.ElideMiddle; text: modelData.short; color: Theme.text; font.pixelSize: 13 }
					PillButton {
						anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
						height: 26
						text: "Remove"
						onClicked: root.setSkip(root.skip.map(f => f.path).filter(p => p !== modelData.path), "Its files can be suggested again")
					}
				}
			}
			Row {
				width: parent.width
				spacing: 8
				Field { id: skipPath; width: parent.width - addSkip.width - browseSkip.width - 16; height: 36; hint: "Paste a folder's path"; icon: "folder"; onAccepted: root.leaveAlone(text) }
				PillButton { id: addSkip; height: 36; text: "Add"; strong: true; enabled: skipPath.text.trim() !== ""; onClicked: root.leaveAlone(skipPath.text) }
				PillButton { id: browseSkip; height: 36; text: "Browse…"; onClicked: root.app.pickFolder("Which folder should be left alone?", "Leave it alone", "", f => root.leaveAlone(f)) }
			}
		}

		Card {
			visible: (root.data?.copies.length ?? 0) > 0
			title: "Copies of one file"
			about: "The same file kept more than once. The one you use most stays; the others can go."
			Repeater {
				model: root.data?.copies ?? []
				Column {
					id: group
					required property var modelData
					width: parent.width
					spacing: 2
					visible: modelData.files.some(f => f.id !== modelData.keep && !root.gone[f.id])
					Repeater { model: modelData.files; FileLine { required property var modelData; f: modelData; keep: modelData.id === group.modelData.keep } }
					PillButton {
						height: 30
						text: `Recycle the ${modelData.files.length - 1 === 1 ? "copy" : (modelData.files.length - 1) + " copies"} · ${FilesLook.size(modelData.wins)}`
						onClicked: root.bin(modelData.files.filter(f => f.id !== modelData.keep).map(f => f.id))
					}
					Item { width: 1; height: 8 }
				}
			}
		}

		Card {
			visible: (root.data?.alike.length ?? 0) > 0
			title: "Pictures that look the same"
			about: "One picture saved again at another size or in another format. The one you use most stays."
			Repeater {
				model: root.data?.alike ?? []
				Column {
					id: group
					required property var modelData
					width: parent.width
					spacing: 2
					visible: modelData.files.some(f => f.id !== modelData.keep && !root.gone[f.id])
					Repeater { model: modelData.files.slice(0, 8); FileLine { required property var modelData; f: modelData; keep: modelData.id === group.modelData.keep } }
					Text { visible: modelData.files.length > 8; text: `and ${modelData.files.length - 8} more`; color: Theme.textDim; font.pixelSize: 12; leftPadding: 10 }
					PillButton {
						height: 30
						text: `Recycle the other ${modelData.files.length - 1} · ${FilesLook.size(modelData.wins)}`
						onClicked: root.bin(modelData.files.filter(f => f.id !== modelData.keep).map(f => f.id))
					}
					Item { width: 1; height: 8 }
				}
			}
		}

		Card {
			visible: (root.data?.big.length ?? 0) > 0
			title: "Big files you've never opened"
			about: "Over 100 MB, more than a month old, and never opened on this computer."
			Repeater { model: root.data?.big ?? []; FileLine { required property var modelData; f: modelData } }
		}

		Card {
			visible: (root.data?.downloads.length ?? 0) > 0
			title: "Old downloads"
			about: "In Downloads for over three months and never opened."
			Repeater { model: root.data?.downloads ?? []; FileLine { required property var modelData; f: modelData } }
			PillButton {
				height: 30
				text: "Recycle them all"
				onClicked: root.bin((root.data?.downloads ?? []).filter(f => !root.gone[f.id]).map(f => f.id))
			}
		}

		Card {
			title: "Recycle bin"
			about: root.data ? `${root.data.bin.count} ${root.data.bin.count === 1 ? "file" : "files"} · ${FilesLook.size(root.data.bin.size)}` : ""
			Row {
				spacing: 8
				Text { anchors.verticalCenter: parent.verticalCenter; text: "Empty what has sat there for"; color: Theme.text; font.pixelSize: 13 }
				Repeater {
					model: [[7, "a week"], [30, "a month"], [90, "3 months"], [0, "never"]]
					Rectangle {
						required property var modelData
						readonly property bool on: (root.data?.bin.days ?? 30) === modelData[0]
						width: dayText.width + 24; height: 30; radius: 15
						color: Qt.alpha(on ? Theme.slider : Theme.text, on ? 0.3 : dayHit.containsMouse ? 0.12 : 0.06)
						Text { id: dayText; anchors.centerIn: parent; text: modelData[1]; color: Theme.text; font.pixelSize: 12 }
						MouseArea {
							id: dayHit
							anchors.fill: parent
							hoverEnabled: true
							cursorShape: Qt.PointingHandCursor
							onClicked: root.app.backend.ask("engine-set", { key: "binDays", value: modelData[0] }, () => root.look())
						}
					}
				}
			}
			Row {
				spacing: 8
				PillButton { height: 32; text: "Open the recycle bin"; icon: "trash"; onClicked: root.app.show("bin") }
			}
		}

		// How prominence fades
		Card {
			title: "Most used means lately"
			about: "Each time a file is opened it counts, and the count fades by half over this time, so files you used a lot long ago slowly sink below the ones you use now."
			Row {
				spacing: 8
				Repeater {
					model: [[30, "a month"], [60, "2 months"], [180, "6 months"], [0, "never fade"]]
					Rectangle {
						required property var modelData
						property int now: 60
						readonly property bool on: root.fade === modelData[0]
						width: fadeText.width + 24; height: 30; radius: 15
						color: Qt.alpha(on ? Theme.slider : Theme.text, on ? 0.3 : fadeHit.containsMouse ? 0.12 : 0.06)
						Text { id: fadeText; anchors.centerIn: parent; text: modelData[1]; color: Theme.text; font.pixelSize: 12 }
						MouseArea {
							id: fadeHit
							anchors.fill: parent
							hoverEnabled: true
							cursorShape: Qt.PointingHandCursor
							onClicked: { root.fade = modelData[0]; root.app.backend.ask("engine-set", { key: "fadeDays", value: modelData[0] }, () => root.app.reload()); }
						}
					}
				}
			}
		}
	}
	property int fade: 60
	Component.onDestruction: {}
	Timer { running: true; interval: 10; onTriggered: root.app.backend.ask("engine", {}, m => root.fade = m.settings?.fadeDays ?? 60) }
}
