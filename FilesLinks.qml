import QtQuick
import QtQuick.Shapes

// The links of one file: what it belongs with, wherever those files are kept. The file sits in
// the middle, its links around it (solid: made by you, dashed: found by the smart engine). Found
// links can be kept or removed; new ones are made by picking files.
Item {
	id: root
	required property var app
	readonly property var file: app.file
	readonly property var links: (file?.links ?? []).filter(l => l.state !== "removed")
	property var suggestions: []
	function load(): void { if (file) app.backend.ask("links", { file: file.id }, m => root.suggestions = m.suggestions ?? []); }
	onFileChanged: load()
	Component.onCompleted: load()
	function link(other: int, note: string): void {
		app.backend.ask("link", { a: file.id, b: other, note: note }, m => { if (m.error) root.app.say(m.error); else { root.app.say("Linked"); root.app.reload(); } });
	}
	function setState(other: int, state: string): void { app.backend.ask("link-state", { a: file.id, b: other, state: state }, () => root.app.reload()); }

	Text {
		visible: !root.file
		anchors.centerIn: parent
		text: "Pick a file first to see its links."
		color: Theme.textDim
		font.pixelSize: 14
	}

	Item {
		id: head
		visible: root.file !== null
		width: web.width
		height: 58
		Rectangle {
			id: back
			x: 14
			anchors.verticalCenter: parent.verticalCenter
			width: 30; height: 30; radius: 15
			color: Qt.alpha(Theme.text, backHit.containsMouse ? 0.12 : 0)
			Icon { anchors.centerIn: parent; name: "left"; size: 17 }
			MouseArea { id: backHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.app.page = "files" }
		}
		Text { anchors { left: back.right; leftMargin: 10; verticalCenter: parent.verticalCenter } text: "Links of " + (root.file?.name ?? ""); color: Theme.text; font { pixelSize: 17; weight: Font.Bold } }
		PillButton { id: addLink; anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter } height: 36; text: "Link files"; icon: "plus"; strong: true; onClicked: { picker.show(addLink); find.text = ""; find.take(); } }
	}

	// The web
	Item {
		id: web
		visible: root.file !== null
		anchors { top: head.bottom; left: parent.left; right: side.left; bottom: parent.bottom }
		readonly property var shown: root.links.slice(0, 10)
		readonly property point middle: Qt.point(width / 2, height / 2 - 14)
		readonly property real reach: Math.min(width / 2 - 120, height / 2 - 70)
		function spot(i: int): point {
			const n = shown.length;
			const a = -Math.PI / 2 + (n === 1 ? 0 : i * 2 * Math.PI / n) + (n === 2 ? Math.PI / 2 : 0);
			return Qt.point(middle.x + Math.cos(a) * reach * 1.25, middle.y + Math.sin(a) * reach);
		}
		Repeater {
			model: web.shown
			Shape {
				required property var modelData
				required property int index
				anchors.fill: parent
				preferredRendererType: Shape.CurveRenderer
				ShapePath {
					strokeColor: modelData.source === "smart" ? FilesLook.smart : Theme.slider
					strokeWidth: 2
					strokeStyle: modelData.source === "smart" ? ShapePath.DashLine : ShapePath.SolidLine
					dashPattern: [4, 4]
					fillColor: "transparent"
					startX: web.middle.x; startY: web.middle.y
					PathLine { x: web.spot(index).x; y: web.spot(index).y }
				}
			}
		}
		Rectangle { // the file itself
			x: web.middle.x - width / 2
			y: web.middle.y - height / 2
			width: 210
			height: 160
			radius: 16
			color: Theme.light ? "#ffffff" : "#221f2e"
			border { width: 2; color: Theme.slider }
			FileThumb { x: 8; y: 8; width: parent.width - 16; height: 100; thumb: root.file?.thumb ?? ""; kind: root.file?.kind ?? "other"; ext: root.file?.ext ?? "" }
			Column {
				x: 12; y: 114
				width: parent.width - 24
				Text { width: parent.width; elide: Text.ElideMiddle; text: root.file?.name ?? ""; color: Theme.text; font { pixelSize: 13; weight: Font.Bold } }
				Text { text: FilesLook.kind(root.file?.kind ?? "").name + " · prominence " + (root.file?.score ?? 0); color: Theme.textDim; font.pixelSize: 11 }
			}
		}
		Repeater {
			model: web.shown
			Rectangle {
				required property var modelData
				required property int index
				readonly property point at: web.spot(index)
				x: at.x - width / 2
				y: at.y - height / 2
				width: 210
				height: 54
				radius: 12
				color: Theme.light ? "#ffffff" : "#1d1a28"
				border { width: 1; color: modelData.source === "smart" ? FilesLook.smart : FilesLook.raised }
				FileThumb { id: nt; x: 10; anchors.verticalCenter: parent.verticalCenter; width: 32; height: 32; thumb: modelData.thumb; kind: modelData.kind; ext: modelData.ext }
				Column {
					anchors { left: nt.right; leftMargin: 10; right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
					Text { width: parent.width; elide: Text.ElideMiddle; text: modelData.name; color: Theme.text; font { pixelSize: 12; weight: Font.DemiBold } }
					Text { width: parent.width; elide: Text.ElideRight; text: modelData.note || (modelData.source === "smart" ? "found by the smart engine" : "linked by you"); color: modelData.source === "smart" ? FilesLook.smart : Theme.textDim; font.pixelSize: 11 }
				}
				MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onDoubleClicked: root.app.select(modelData.id); onClicked: root.app.select(modelData.id) }
			}
		}
		Text {
			visible: web.shown.length === 0
			x: web.middle.x - width / 2
			y: web.middle.y + 100
			text: "No links yet. Link this file to the files it is used with."
			color: Theme.textDim
			font.pixelSize: 13
		}
		Row {
			anchors { left: parent.left; bottom: parent.bottom; margins: 18 }
			spacing: 18
			Row { spacing: 8; Rectangle { width: 24; height: 2; color: Theme.slider; anchors.verticalCenter: parent.verticalCenter } Text { text: "Linked by you"; color: Theme.textDim; font.pixelSize: 12 } }
			Row { spacing: 8; Rectangle { width: 24; height: 2; color: FilesLook.smart; anchors.verticalCenter: parent.verticalCenter } Text { text: "Found by the smart engine"; color: Theme.textDim; font.pixelSize: 12 } }
			Text { text: "Click a file to see its own links"; color: Theme.textDim; font.pixelSize: 12 }
		}
	}

	// The list
	Rectangle {
		id: side
		visible: root.file !== null
		anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
		width: 340
		color: "transparent"
		Rectangle { width: 1; height: parent.height; color: FilesLook.line }
		Flickable {
			anchors.fill: parent
			contentHeight: list.height + 40
			clip: true
			boundsBehavior: Flickable.StopAtBounds
			Column {
				id: list
				x: 18; y: 20
				width: parent.width - 36
				spacing: 8
				component Label: Text { color: Theme.textDim; font { pixelSize: 11; weight: Font.DemiBold; letterSpacing: 0.8 } }
				Label { text: "LINKED BY YOU · " + root.links.filter(l => l.source !== "smart").length }
				Repeater {
					model: root.links.filter(l => l.source !== "smart")
					Row {
						required property var modelData
						width: list.width
						spacing: 8
						FileThumb { width: 30; height: 30; thumb: modelData.thumb; kind: modelData.kind; ext: modelData.ext; anchors.verticalCenter: parent.verticalCenter }
						Column {
							width: parent.width - 30 - 46
							anchors.verticalCenter: parent.verticalCenter
							Text { width: parent.width; elide: Text.ElideMiddle; text: modelData.name; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
							Text { visible: modelData.note !== ""; width: parent.width; elide: Text.ElideRight; text: "“" + modelData.note + "”"; color: Theme.textDim; font.pixelSize: 12 }
						}
						Rectangle {
							width: 30; height: 30; radius: 15
							anchors.verticalCenter: parent.verticalCenter
							color: Qt.alpha(Theme.text, unHit.containsMouse ? 0.12 : 0.05)
							Icon { anchors.centerIn: parent; name: "close"; size: 12; stroke: 2.4; color: Theme.danger }
							MouseArea { id: unHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.setState(modelData.id, "removed") }
						}
					}
				}
				Item { width: 1; height: 8 }
				Label { text: "FOUND BY THE SMART ENGINE · " + root.links.filter(l => l.source === "smart").length }
				Repeater {
					model: root.links.filter(l => l.source === "smart")
					Row {
						required property var modelData
						width: list.width
						spacing: 8
						FileThumb { width: 30; height: 30; thumb: modelData.thumb; kind: modelData.kind; ext: modelData.ext; anchors.verticalCenter: parent.verticalCenter }
						Column {
							width: parent.width - 30 - 84
							anchors.verticalCenter: parent.verticalCenter
							Text { width: parent.width; elide: Text.ElideMiddle; text: modelData.name; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
							Text { width: parent.width; elide: Text.ElideRight; text: modelData.note + (modelData.state === "kept" ? " · kept" : ""); color: FilesLook.smart; font.pixelSize: 12 }
						}
						Rectangle {
							visible: modelData.state !== "kept"
							width: 30; height: 30; radius: 15
							anchors.verticalCenter: parent.verticalCenter
							color: Qt.alpha(Theme.text, keepHit.containsMouse ? 0.12 : 0.05)
							Icon { anchors.centerIn: parent; name: "check"; size: 14; stroke: 2.4; color: Theme.good }
							MouseArea { id: keepHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.setState(modelData.id, "kept") }
						}
						Rectangle {
							width: 30; height: 30; radius: 15
							anchors.verticalCenter: parent.verticalCenter
							color: Qt.alpha(Theme.text, dropHit.containsMouse ? 0.12 : 0.05)
							Icon { anchors.centerIn: parent; name: "close"; size: 12; stroke: 2.4; color: Theme.danger }
							MouseArea { id: dropHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.setState(modelData.id, "removed") }
						}
					}
				}
				Item { width: 1; height: 8 }
				Label { visible: (root.file?.groups ?? []).length > 0; text: "GROUPS" }
				Repeater {
					model: root.file?.groups ?? []
					Text {
						required property var modelData
						width: list.width
						wrapMode: Text.Wrap
						textFormat: Text.StyledText
						text: "<b>" + modelData.name + "</b> · " + modelData.count + " files, all linked to each other"
						color: Theme.text
						font.pixelSize: 12
						MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.app.show("group:" + modelData.id) }
					}
				}
				Item { width: 1; height: 8 }
				Repeater {
					model: root.suggestions
					FilesSuggestion { required property var modelData; app: root.app; item: modelData; yes: "Make the group"; onAnswered: root.load() }
				}
			}
		}
	}

	// Picking files to link
	FilesPopup {
		id: picker
		parent: root.app.popupLayer
		boxWidth: 380
		property var found: []
		Column {
			x: 8; y: 8
			width: 364
			spacing: 8
			Field {
				id: find
				width: parent.width
				height: 38
				icon: "search"
				hint: "Find a file to link"
				onTextChanged: finder.restart()
			}
			Field { id: note; width: parent.width; height: 38; hint: "What it is to this file (optional), like “background of level 1”" }
			Repeater {
				model: picker.found
				Rectangle {
					required property var modelData
					width: 364
					height: 40
					radius: 9
					color: Qt.alpha(Theme.text, pickHit.containsMouse ? 0.1 : 0)
					FileThumb { id: pt; x: 6; anchors.verticalCenter: parent.verticalCenter; width: 28; height: 28; thumb: modelData.thumb; kind: modelData.kind; ext: modelData.ext }
					Column {
						anchors { left: pt.right; leftMargin: 9; right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
						Text { width: parent.width; elide: Text.ElideMiddle; text: modelData.name; color: Theme.text; font.pixelSize: 13 }
						Text { width: parent.width; elide: Text.ElideMiddle; text: FilesLook.tilde(modelData.path); color: Theme.textDim; font.pixelSize: 11 }
					}
					MouseArea { id: pickHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { root.link(modelData.id, note.text.trim()); note.text = ""; picker.hide(); } }
				}
			}
		}
		Timer {
			id: finder
			interval: 200
			onTriggered: root.app.backend.ask("list", { query: find.text.trim(), limit: 7 }, m => picker.found = (m.files ?? []).filter(f => f.id !== root.file?.id && !root.links.some(l => l.id === f.id)))
		}
	}
}
