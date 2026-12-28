import Quickshell
import QtQuick

// The smart engine's page: how far it has read, how much of the computer it may use, when it
// waits, what it looks for, and which folders Files Plus keeps.
Flickable {
	id: root
	required property var app
	property var e: ({})
	readonly property var s: e.settings ?? {}
	contentHeight: column.height + 50
	clip: true
	boundsBehavior: Flickable.StopAtBounds
	function load(): void { app.backend.ask("engine", {}, m => root.e = m); }
	function set(key: string, value: var): void { app.backend.ask("engine-set", { key: key, value: value }, m => { if (m.error) root.app.say(m.error); root.load(); }); }
	Timer { interval: 1500; running: true; repeat: true; triggeredOnStart: true; onTriggered: root.load() }

	component Card: Rectangle {
		default property alias inside: cardColumn.data
		property string title
		property string about
		width: column.width
		height: cardColumn.height + 40
		radius: 18
		color: FilesLook.surface
		Column {
			id: cardColumn
			x: 22; y: 20
			width: parent.width - 44
			spacing: 14
			Column {
				width: parent.width
				spacing: 3
				Text { text: title; color: Theme.text; font { pixelSize: 16; weight: Font.Bold } }
				Text { visible: about !== ""; width: parent.width; wrapMode: Text.Wrap; text: about; color: Theme.textDim; font.pixelSize: 12 }
			}
		}
	}
	component Switch: Item {
		property string text
		property string about
		property bool on
		property bool usable: true
		signal toggled(bool on)
		width: parent.width
		height: Math.max(30, words.height)
		Column {
			id: words
			width: parent.width - 70
			anchors.verticalCenter: parent.verticalCenter
			spacing: 2
			Text { width: parent.width; wrapMode: Text.Wrap; text: parent.parent.text; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
			Text { visible: parent.parent.about !== ""; width: parent.width; wrapMode: Text.Wrap; text: parent.parent.about; color: Theme.textDim; font.pixelSize: 12 }
		}
		Toggle { anchors { right: parent.right; verticalCenter: parent.verticalCenter } on: parent.on; enabled: parent.usable; onToggled: on => parent.toggled(on) }
	}

	Column {
		id: column
		x: Math.max(24, (root.width - width) / 2)
		y: 22
		width: Math.min(820, root.width - 48)
		spacing: 16

		Column {
			spacing: 3
			Text { text: "Smart engine"; color: Theme.text; font { pixelSize: 20; weight: Font.Bold } }
			Text { text: "Reads what is inside your files, so search finds them by what they hold, not only by name."; color: Theme.textDim; font.pixelSize: 13 }
		}

		// How far it is
		Rectangle {
			width: parent.width
			height: 100
			radius: 18
			color: FilesLook.surface
			readonly property real part: root.e.all ? root.e.read / root.e.all : 0
			Item {
				id: ring
				x: 22
				anchors.verticalCenter: parent.verticalCenter
				width: 64; height: 64
				readonly property real part: parent.part
				Rectangle { anchors.fill: parent; radius: 32; color: "transparent"; border { width: 6; color: FilesLook.raised } }
				Ring { anchors.fill: parent; value: ring.part; thickness: 6; color: Theme.good }
				Text { anchors.centerIn: parent; text: Math.floor(ring.part * 100) + "%"; color: Theme.text; font { pixelSize: 14; weight: Font.Bold } }
			}
			Column {
				anchors { left: ring.right; leftMargin: 20; right: pause.left; rightMargin: 16; verticalCenter: parent.verticalCenter }
				spacing: 4
				Text {
					text: {
						const e = root.e;
						if (!e.state || e.state === "off") return "Not running";
						if (e.state === "looking" || e.state === "starting") return "Looking through your folders";
						if (e.state === "waiting") return ({ paused: "Paused", unplugged: "Waiting for the charger", fullscreen: "Waiting: something is full screen" })[e.why] ?? "Waiting";
						// "ready" can come with a few files still waiting: ones that arrived while it
						// rested, read on its next look a few seconds later
						if (e.state === "reading" || (e.all && e.read < e.all)) return "Reading your files";
						return "Up to date";
					}
					color: Theme.text
					font { pixelSize: 16; weight: Font.Bold }
				}
				Text {
					width: parent.width
					elide: Text.ElideMiddle
					text: root.e.state === "looking"
						? (root.e.found ? root.e.found.toLocaleString() + " files found so far · " : "Starting · ") + (root.e.read ?? 0).toLocaleString() + " read already, reading carries on after"
						: (root.e.read ?? 0).toLocaleString() + " of " + (root.e.all ?? 0).toLocaleString() + " files read" + (root.e.now ? " · now: " + root.e.now : "")
					color: Theme.textDim
					font.pixelSize: 12
				}
			}
			PillButton {
				id: pause
				anchors { right: parent.right; rightMargin: 20; verticalCenter: parent.verticalCenter }
				height: 38
				text: root.s.paused ? "Go on" : "Pause"
				icon: root.s.paused ? "play" : "pause"
				onClicked: root.set("paused", !root.s.paused)
			}
		}

		Card {
			title: "How much of the computer it may use"
			about: "More means it finishes sooner, but takes more power while it works."
			readonly property int level: root.s.level ?? 1
			Row {
				width: parent.width
				spacing: 6
				Repeater {
					model: root.e.levels ?? []
					Rectangle {
						required property var modelData
						required property int index
						readonly property bool on: index === (root.s.level ?? 1)
						width: (parent.width - 24) / 5
						height: 40
						radius: 12
						color: on ? Theme.slider : Qt.alpha(Theme.text, hit.containsMouse ? 0.1 : 0.06)
						Text { anchors.centerIn: parent; text: modelData.name; color: on ? Theme.ink : Theme.text; font { pixelSize: 13; weight: on ? Font.DemiBold : Font.Normal } }
						MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.set("level", index) }
					}
				}
			}
			Row {
				width: parent.width
				spacing: 10
				readonly property var lvl: (root.e.levels ?? [])[root.s.level ?? 1] ?? {}
				component Fact: Rectangle {
					property string head
					property string body
					width: (parent.width - 20) / 3
					height: 56
					radius: 12
					color: FilesLook.surface
					Column { x: 12; anchors.verticalCenter: parent.verticalCenter; spacing: 3
						Text { text: parent.parent.head; color: Theme.textDim; font.pixelSize: 11 }
						Text { text: parent.parent.body; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } } }
				}
				Fact { head: "Processor"; body: parent.lvl.cpu ?? "" }
				Fact { head: "Memory"; body: parent.lvl.memory ?? "" }
				Fact { head: "Words in pictures"; body: parent.lvl.ocr ? "read" : "skipped" }
			}
			Switch { text: "Only while the computer is plugged in"; on: root.s.plugged ?? true; onToggled: on => root.set("plugged", on) }
			Switch { text: "Wait while a game or video is full screen"; on: root.s.fullscreen ?? true; onToggled: on => root.set("fullscreen", on) }
		}

		Card {
			title: "What it looks for"
			Switch { text: "Words inside files"; about: "Text in documents, PDFs, Word and OpenDocument files, slides, spreadsheets, code and notes."; on: root.s.text ?? true; onToggled: on => root.set("text", on) }
			Switch {
				text: "Words in pictures"
				about: root.e.ocrReady === false ? "Needs the English reading data for tesseract (the tesseract-data-eng package)." : "Text in screenshots, photos of pages, receipts and signs."
				on: (root.s.ocr ?? true) && root.e.ocrReady !== false
				usable: root.e.ocrReady !== false
				onToggled: on => root.set("ocr", on)
			}
			// How hard it looks for words in pictures: a slider with five stops
			Item {
				id: sense
				visible: (root.s.ocr ?? true) && root.e.ocrReady !== false
				width: parent.width
				height: senseColumn.height + 8
				readonly property var steps: root.e.sensitivity ?? []
				property int held: -1 // the stop while dragging
				readonly property int at: held >= 0 ? held : (root.s.reading ?? 2)
				Column {
					id: senseColumn
					width: parent.width
					spacing: 10
					Row {
						spacing: 8
						Text { text: "How hard it looks in pictures"; color: Theme.text; font.pixelSize: 13 }
						Text { text: sense.steps[sense.at]?.name ?? ""; color: Theme.slider; font { pixelSize: 13; weight: Font.DemiBold } }
					}
					Item {
						id: track
						width: parent.width
						height: 26
						readonly property real gap: (width - 20) / Math.max(1, sense.steps.length - 1)
						Rectangle { x: 10; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 20; height: 6; radius: 3; color: FilesLook.raised }
						Rectangle { x: 10; anchors.verticalCenter: parent.verticalCenter; width: sense.at * track.gap; height: 6; radius: 3; color: Theme.slider }
						Repeater {
							model: sense.steps.length
							Rectangle {
								required property int index
								x: 10 + index * track.gap - 4
								anchors.verticalCenter: parent.verticalCenter
								width: 8; height: 8; radius: 4
								color: index <= sense.at ? Theme.slider : Qt.alpha(Theme.text, 0.25)
							}
						}
						Rectangle {
							x: 10 + sense.at * track.gap - 11
							Behavior on x { enabled: sense.held < 0; NumberAnimation { duration: Theme.ms(160); easing.type: Easing.OutCubic } }
							anchors.verticalCenter: parent.verticalCenter
							width: 22; height: 22; radius: 11
							color: Theme.text
							border { width: 3; color: Theme.slider }
						}
						// only the knob moves it, dragged; a click elsewhere on it does nothing
						MouseArea {
							anchors.fill: parent
							hoverEnabled: true
							function onKnob(x: real): bool { return Math.abs(x - (10 + sense.at * track.gap)) <= 14; }
							cursorShape: pressed || (containsMouse && onKnob(mouseX)) ? Qt.PointingHandCursor : Qt.ArrowCursor
							function stop(x: real): int { return Math.max(0, Math.min(sense.steps.length - 1, Math.round((x - 10) / track.gap))); }
							property real grip: 0
							onPressed: mouse => {
								if (!onKnob(mouse.x)) { mouse.accepted = false; return; }
								grip = mouse.x - (10 + sense.at * track.gap);
								sense.held = sense.at;
							}
							onPositionChanged: mouse => { if (pressed) sense.held = stop(mouse.x - grip); }
							onReleased: { const v = sense.held; sense.held = -1; if (v !== (root.s.reading ?? 2)) root.set("reading", v); }
						}
					}
					Row {
						width: parent.width
						Text { width: parent.width / 2; text: "Fewer wrong matches"; color: Theme.textDim; font.pixelSize: 11 }
						Text { width: parent.width / 2; horizontalAlignment: Text.AlignRight; text: "Finds more"; color: Theme.textDim; font.pixelSize: 11 }
					}
					Text {
						width: parent.width
						wrapMode: Text.Wrap
						text: (sense.steps[sense.at]?.about ?? "") + (sense.held < 0 ? "" : "  Letting go reads your pictures again.")
						color: Theme.textDim
						font.pixelSize: 12
					}
				}
			}
			PillButton {
				visible: root.e.ocrReady === false
				text: "Install the reading data"
				icon: "download"
				// It is a data package, not an app, so the Store has no page for it: the terminal installs it.
				onClicked: Quickshell.execDetached({ command: ["qs", "-p", Quickshell.shellPath("Terminal.qml")], environment: { AWL_RUN: "sudo pacman -S --needed tesseract-data-eng" } })
			}
			Switch {
				text: "Smart names for saved files"
				about: "When an app saves a file under a name that's already taken (like image.png), it's saved under a stand-in name instead of asking to replace. Pictures then get named after what they show, like “cat sofa.png”. A name you type yourself is never changed."
				on: root.s.smartNames ?? false
				onToggled: on => root.set("smartNames", on)
			}
			Switch { text: "Tag new folders"; about: "A folder made right inside Documents, Pictures or another watched folder (often by an app) gets a tag of its own under Folders."; on: root.s.folderTags ?? true; onToggled: on => root.set("folderTags", on) }
			Switch { text: "Suggest tags, links and groups"; about: "When many files look like they belong together, it asks you first. It never changes your files."; on: root.s.suggest ?? true; onToggled: on => root.set("suggest", on) }
			Switch {
				text: "What is in pictures (things, places, animals)"
				about: root.e.seeReady ? `Search finds pictures by what they show, and each gets a few words, like “cat” or “beach”. ${root.e.seen ?? 0} of ${root.e.pictures ?? 0} pictures looked at.`
					: "Needs a picture model that runs on this computer (about 155 MB) and two packages for it. Nothing is sent anywhere."
				on: (root.s.see ?? true) && !!root.e.seeReady
				usable: !!root.e.seeReady
				onToggled: on => root.set("see", on)
			}
			PillButton {
				visible: root.e.seeReady === false
				text: "Add picture recognition"
				icon: "download"
				// The packages need your password, so the terminal does it, then fetches the model with its progress.
				onClicked: {
					const need = root.e.seeMissing ?? [];
					const pkgs = need.filter(n => n.startsWith("python-"));
					const fetch = "python3 " + Quickshell.shellPath("scripts/see.py") + " get";
					Quickshell.execDetached({ command: ["qs", "-p", Quickshell.shellPath("Terminal.qml")],
						environment: { AWL_RUN: (pkgs.length ? "sudo pacman -S --needed " + pkgs.join(" ") + " && " : "") + fetch } });
				}
			}
		}

		Card {
			id: places
			title: "Folders Files Plus keeps"
			about: "Every file in these folders, and the folders inside them, is in the list. Hidden folders and things like node_modules are left out."
			readonly property var list: root.e.folders ?? []
			Repeater {
				model: places.list
				Item {
					required property var modelData
					width: places.width - 44
					height: 34
					Icon { id: fi; anchors.verticalCenter: parent.verticalCenter; name: "folder"; size: 17; color: Theme.textDim }
					Text { anchors { left: fi.right; leftMargin: 10; verticalCenter: parent.verticalCenter } text: modelData.short; color: Theme.text; font.pixelSize: 13 }
					Rectangle {
						anchors { right: parent.right; verticalCenter: parent.verticalCenter }
						width: 30; height: 30; radius: 15
						color: Qt.alpha(Theme.text, dropHit.containsMouse ? 0.12 : 0)
						Icon { anchors.centerIn: parent; name: "close"; size: 14; color: Theme.textDim }
						MouseArea { id: dropHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
							onClicked: root.set("folders", places.list.map(f => f.path).filter(p => p !== modelData.path)) }
					}
				}
			}
			Row {
				spacing: 8
				Field { id: newFolder; width: places.width - 44 - 130; height: 40; hint: "~/Projects"; icon: "folder"; onAccepted: root.addFolder() }
				PillButton { text: "Add folder"; icon: "plus"; enabled: newFolder.text.trim() !== ""; onClicked: root.addFolder() }
			}
		}

		Row {
			spacing: 12
			Icon { name: "lock"; size: 18; color: Theme.good }
			Text { text: "Everything stays on this computer. Nothing it reads is sent anywhere."; color: Theme.text; font.pixelSize: 13 }
		}
	}
	function addFolder(): void {
		const want = newFolder.text.trim();
		if (!want) return;
		root.set("folders", (root.e.folders ?? []).map(f => f.path).concat([want]));
		newFolder.text = "";
	}
}
