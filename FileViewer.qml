import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Pdf
import QtMultimedia

// Files Plus's own viewer: pictures, video, music, PDFs, documents, code and text open here
// instead of in another app. Everything is view only. ← and → go to the next file in the list.
Item {
	id: root
	required property var app
	property var file
	readonly property string how: FilesLook.viewer(file)
	property int shownId: -1
	onFileChanged: if (file && file.id !== shownId) { shownId = file.id; shown.active = false; Qt.callLater(() => shown.active = true); }
	readonly property string url: file ? "file://" + file.path.split("/").map(encodeURIComponent).join("/") : ""

	// Top: back, name, place in the list
	Item {
		id: head
		width: parent.width
		height: 46
		Row {
			x: 14
			anchors.verticalCenter: parent.verticalCenter
			spacing: 10
			Rectangle {
				width: 30; height: 30; radius: 15
				anchors.verticalCenter: parent.verticalCenter
				color: Qt.alpha(Theme.text, backHit.containsMouse ? 0.12 : 0)
				Icon { anchors.centerIn: parent; name: "left"; size: 17 }
				MouseArea { id: backHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { if (root.app.peeking) root.app.peeking = false; else root.app.page = "files"; } }
			}
			Text { anchors.verticalCenter: parent.verticalCenter; text: root.file?.name ?? ""; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
			Text {
				anchors.verticalCenter: parent.verticalCenter
				text: {
					for (let i = 0; i < root.app.rows.count; i++) if (root.app.rows.get(i).fid === root.file?.id) return `${i + 1} of ${root.app.total} · ← → for the next file`;
					return "";
				}
				color: Theme.textDim
				font.pixelSize: 12
			}
		}
	}

	Item {
		id: stage
		anchors { top: head.bottom; left: parent.left; right: parent.right; bottom: strip.top; margins: 14; topMargin: 0 }
		Loader {
			id: shown
			anchors.fill: parent
			sourceComponent: ({ image: picture, video: film, audio: music, pdf: pdf, markdown: words, text: words, document: paper })[root.how] ?? nothing
		}
	}

	// The files around this one, to jump to
	ListView {
		id: strip
		anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 14; bottomMargin: 12 }
		height: 66
		orientation: ListView.Horizontal
		spacing: 10
		clip: true
		model: root.app.rows
		currentIndex: {
			for (let i = 0; i < root.app.rows.count; i++) if (root.app.rows.get(i).fid === root.file?.id) return i;
			return -1;
		}
		highlightRangeMode: ListView.ApplyRange
		preferredHighlightBegin: width / 2 - 52
		preferredHighlightEnd: width / 2 + 52
		highlightMoveDuration: Theme.ms(250)
		delegate: Rectangle {
			required property var model
			required property int index
			width: 104
			height: 62
			radius: 10
			color: "transparent"
			border { width: model.fid === root.file?.id ? 2 : 0; color: Theme.slider }
			FileThumb { anchors { fill: parent; margins: 3 } thumb: parent.model.thumb; kind: parent.model.kind; ext: parent.model.ext; runs: parent.model.runs }
			MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.app.open(parent.model.fid) }
		}
	}

	// ------------------------------------------------------------------ one view per kind of file
	Component {
		id: picture
		Flickable {
			id: flick
			clip: true
			contentWidth: Math.max(width, image.width * image.zoom)
			contentHeight: Math.max(height, image.height * image.zoom)
			boundsBehavior: Flickable.StopAtBounds
			Image {
				id: image
				property real zoom: 1
				width: flick.width
				height: flick.height
				x: (flick.contentWidth - width * zoom) / 2
				y: (flick.contentHeight - height * zoom) / 2
				scale: zoom
				transformOrigin: Item.TopLeft
				source: root.url
				fillMode: Image.PreserveAspectFit
				asynchronous: true
				smooth: true
				mipmap: true
				sourceSize.width: zoom > 1.5 ? 0 : 2400
			}
			Text { anchors.centerIn: parent; visible: image.status === Image.Error; text: "This picture couldn't be shown."; color: Theme.textDim }
			WheelHandler { // 15% a notch; a touchpad's small steps zoom by their share of one
				acceptedModifiers: Qt.ControlModifier
				acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
				onWheel: event => image.zoom = Math.max(1, Math.min(8, image.zoom * Math.pow(1.15, event.angleDelta.y / 120)))
			}
			TapHandler { onDoubleTapped: image.zoom = image.zoom > 1 ? 1 : 2.5 }
			Text {
				anchors { right: parent.right; bottom: parent.bottom; margins: 8 }
				text: image.zoom > 1 ? Math.round(image.zoom * 100) + "%" : "Ctrl + scroll or double-click to zoom"
				color: Theme.textDim
				font.pixelSize: 11
			}
		}
	}

	component Seek: Item { // a line to show and set where playback is
		id: seek
		property real at: 0  // 0 to 1
		signal moved(real to)
		height: 16
		Rectangle {
			anchors.verticalCenter: parent.verticalCenter
			width: parent.width; height: 6; radius: 3
			color: FilesLook.raised
			Rectangle { width: parent.width * seek.at; height: 6; radius: 3; color: Theme.slider }
		}
		Rectangle { x: seek.width * seek.at - 8; anchors.verticalCenter: parent.verticalCenter; width: 16; height: 16; radius: 8; color: Theme.text; visible: drag.containsMouse || drag.pressed }
		MouseArea {
			id: drag
			anchors.fill: parent
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			onPressed: mouse => seek.moved(Math.max(0, Math.min(1, mouse.x / width)))
			onPositionChanged: mouse => { if (pressed) seek.moved(Math.max(0, Math.min(1, mouse.x / width))); }
		}
	}
	component Round: Rectangle {
		id: round
		property string icon
		property bool strong: false
		signal clicked
		width: strong ? 44 : 34
		height: width
		radius: width / 2
		color: strong ? Theme.text : Qt.alpha(Theme.text, hit.containsMouse ? 0.12 : 0)
		Icon { anchors.centerIn: parent; name: round.icon; size: round.strong ? 18 : 17; color: round.strong ? Theme.inverse : Theme.text }
		MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: round.clicked() }
	}
	component Controls: Row { // play, time, speed, volume
		id: controls
		property bool showSpeed: true
		readonly property var player: root.app.player
		spacing: 12
		Round { strong: true; icon: controls.player.playbackState === MediaPlayer.PlayingState ? "pause" : "play"; anchors.verticalCenter: parent.verticalCenter
			onClicked: controls.player.playbackState === MediaPlayer.PlayingState ? controls.player.pause() : controls.player.play() }
		Text { anchors.verticalCenter: parent.verticalCenter; text: FilesLook.time(controls.player.position / 1000) + " / " + FilesLook.time(controls.player.duration / 1000); color: Theme.text; font { pixelSize: 13; features: { "tnum": 1 } } }
		Rectangle {
			visible: controls.showSpeed
			anchors.verticalCenter: parent.verticalCenter
			width: 46; height: 30; radius: 8
			color: Qt.alpha(Theme.text, speedHit.containsMouse ? 0.12 : 0.06)
			Text { anchors.centerIn: parent; text: controls.player.playbackRate + "×"; color: Theme.text; font.pixelSize: 12 }
			MouseArea { id: speedHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
				onClicked: controls.player.playbackRate = ({ 1: 1.25, 1.25: 1.5, 1.5: 2, 2: 0.75, 0.75: 1 })[controls.player.playbackRate] ?? 1 }
		}
		Icon { anchors.verticalCenter: parent.verticalCenter; name: root.app.speaker.volume > 0 ? "speaker" : "mute"; size: 17 }
		Seek { width: 90; anchors.verticalCenter: parent.verticalCenter; at: root.app.speaker.volume; onMoved: to => root.app.speaker.volume = to }
	}

	Component {
		id: film
		Rectangle {
			color: "black"
			radius: 14
			clip: true
			Component.onCompleted: if (root.how === "video") { root.app.playing = null; root.app.player.source = root.url; root.app.player.videoOutput = screen; root.app.player.play(); }
			Component.onDestruction: { if (!root.app.playing) root.app.player.stop(); root.app.player.videoOutput = null; }
			VideoOutput { id: screen; anchors.fill: parent }
			TapHandler { onTapped: root.app.player.playbackState === MediaPlayer.PlayingState ? root.app.player.pause() : root.app.player.play() }
			Text { anchors.centerIn: parent; visible: root.app.player.error !== MediaPlayer.NoError; text: "This video couldn't be played: " + root.app.player.errorString; color: "white" }
			Rectangle {
				anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 14 }
				height: 92
				radius: 14
				color: Qt.alpha(Theme.light ? "#f6f4fa" : "#16141f", 0.92)
				Seek {
					x: 16; y: 14
					width: parent.width - 32
					at: root.app.player.duration ? root.app.player.position / root.app.player.duration : 0
					onMoved: to => root.app.player.position = to * root.app.player.duration
				}
				Controls { x: 16; y: 40 }
			}
		}
	}

	Component {
		id: music
		Item {
			Component.onCompleted: {
				if (root.how === "audio" && root.app.playing?.id !== root.file.id) {
					root.app.player.videoOutput = null;
					root.app.player.source = root.url;
					root.app.playing = { id: root.file.id, name: root.file.name, ext: root.file.ext };
					root.app.player.play();
				}
			}
			Column {
				anchors.centerIn: parent
				width: Math.min(parent.width - 40, 460)
				spacing: 18
				Rectangle {
					anchors.horizontalCenter: parent.horizontalCenter
					width: 220; height: 220; radius: 22
					color: Qt.alpha(FilesLook.kind("audio").color, 0.22)
					Icon { anchors.centerIn: parent; name: "music"; size: 90; stroke: 1.2; color: FilesLook.kind("audio").color }
				}
				Column {
					width: parent.width
					spacing: 4
					Text { width: parent.width; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideMiddle; text: root.file?.name ?? ""; color: Theme.text; font { pixelSize: 18; weight: Font.DemiBold } }
					Text { width: parent.width; horizontalAlignment: Text.AlignHCenter; text: root.file?.seen ?? ""; color: Theme.textDim; font.pixelSize: 13 }
				}
				Seek {
					width: parent.width
					at: root.app.player.duration ? root.app.player.position / root.app.player.duration : 0
					onMoved: to => root.app.player.position = to * root.app.player.duration
				}
				Row {
					anchors.horizontalCenter: parent.horizontalCenter
					spacing: 14
					Round { icon: "prev"; anchors.verticalCenter: parent.verticalCenter; onClicked: root.app.step(-1) }
					Controls { showSpeed: false }
					Round { icon: "next"; anchors.verticalCenter: parent.verticalCenter; onClicked: root.app.step(1) }
				}
				Text { width: parent.width; horizontalAlignment: Text.AlignHCenter; text: "Keeps playing while you look at other files."; color: Theme.textDim; font.pixelSize: 12 }
			}
		}
	}

	Component {
		id: pdf
		Rectangle {
			color: FilesLook.surface
			radius: 12
			clip: true
			PdfDocument { id: doc; source: root.url }
			PdfMultiPageView { id: pages; anchors { fill: parent; margins: 4 } document: doc }
			Text {
				anchors { right: parent.right; top: parent.top; margins: 10 }
				text: "Page " + (pages.currentPage + 1) + " of " + doc.pageCount
				color: Theme.textDim
				font.pixelSize: 12
			}
		}
	}

	// Code, text and Markdown, read straight from the file
	Component {
		id: words
		Rectangle {
			id: sheet
			color: Theme.light ? "#ffffff" : "#110f18"
			radius: 12
			clip: true
			readonly property bool markdown: root.how === "markdown"
			property string content: ""
			FileView {
				path: root.file?.path ?? ""
				blockLoading: true
				onLoaded: sheet.content = (function () { const t = text(); return t.length > 400000 ? t.slice(0, 400000) + "\n\n… (the rest is left out here)" : t; })()
				onLoadFailed: sheet.content = "This file couldn't be read."
			}
			Flickable {
				anchors { fill: parent; margins: 6 }
				contentWidth: sheet.markdown ? width : Math.max(width, gutter.width + body.contentWidth + 30)
				contentHeight: (sheet.markdown ? md.height : body.contentHeight) + 30
				clip: true
				boundsBehavior: Flickable.StopAtBounds
				Text {
					id: gutter
					visible: !sheet.markdown
					y: 12
					width: 50
					horizontalAlignment: Text.AlignRight
					text: Array.from({ length: Math.min(20000, sheet.content.split("\n").length) }, (_, i) => i + 1).join("\n")
					color: Qt.alpha(Theme.text, 0.35)
					font { family: "monospace"; pixelSize: 12 }
				}
				TextEdit {
					id: body
					visible: !sheet.markdown
					x: gutter.width + 16
					y: 12
					readOnly: true
					selectByMouse: true
					text: sheet.content
					color: Theme.text
					selectionColor: Qt.alpha(Theme.slider, 0.5)
					font { family: "monospace"; pixelSize: 12 }
					textFormat: TextEdit.PlainText
				}
				Text {
					id: md
					visible: sheet.markdown
					x: 28
					y: 20
					width: parent.width - 56
					text: sheet.content
					textFormat: Text.MarkdownText
					wrapMode: Text.Wrap
					color: Theme.text
					font.pixelSize: 14
					lineHeight: 1.3
					onLinkActivated: link => Qt.openUrlExternally(link)
				}
			}
			Rectangle {
				anchors { right: parent.right; top: parent.top; margins: 10 }
				width: copyAll.width + 20; height: 28; radius: 8
				color: Qt.alpha(Theme.text, copyHit.containsMouse ? 0.16 : 0.08)
				Text { id: copyAll; anchors.centerIn: parent; text: "Copy all"; color: Theme.text; font.pixelSize: 12 }
				MouseArea { id: copyHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { Quickshell.clipboardText = sheet.content; root.app.say("Copied"); } }
			}
		}
	}

	// Word, OpenDocument, spreadsheets, slides: their words on a page
	Component {
		id: paper
		Rectangle {
			id: desk
			color: FilesLook.surface
			radius: 12
			clip: true
			property string content: "Reading…"
			Component.onCompleted: if (root.file) root.app.backend.ask("text", { file: root.file.id }, m => desk.content = m.text || "There are no words in this file.")
			Flickable {
				anchors.fill: parent
				contentHeight: page.height + 40
				clip: true
				boundsBehavior: Flickable.StopAtBounds
				Rectangle {
					id: page
					x: (parent.width - width) / 2
					y: 20
					width: Math.min(parent.width - 40, 720)
					height: text.height + 90
					color: "#f7f5ef"
					radius: 4
					Text {
						id: text
						x: 48; y: 44
						width: parent.width - 96
						text: desk.content
						wrapMode: Text.Wrap
						color: "#26232e"
						font { family: "serif"; pixelSize: 14 }
						lineHeight: 1.4
					}
				}
			}
			Text {
				anchors { right: parent.right; bottom: parent.bottom; margins: 10 }
				text: "Only the words are shown here. Open it in another app to see the layout or edit it."
				color: Theme.textDim
				font.pixelSize: 11
			}
		}
	}

	Component {
		id: nothing
		Item {
			FilesArchive { anchors.fill: parent; app: root.app; file: root.file; visible: root.app.isArchive(root.file?.path ?? "") }
			Column {
				visible: !root.app.isArchive(root.file?.path ?? "")
				anchors.centerIn: parent
				spacing: 16
				FileThumb { anchors.horizontalCenter: parent.horizontalCenter; width: 160; height: 160; thumb: root.file?.thumb ?? ""; kind: root.file?.kind ?? "other"; ext: root.file?.ext ?? ""; fit: true }
				Text {
					anchors.horizontalCenter: parent.horizontalCenter
					width: Math.min(implicitWidth, 420)
					wrapMode: Text.Wrap
					horizontalAlignment: Text.AlignHCenter
					text: root.file?.program ? root.file.program.why || "This is a program." : root.app.noApp ? "Files Plus can't show this kind of file, and no app on this computer says it opens it." : "Files Plus can't show this kind of file."
					color: Theme.textDim
					font.pixelSize: 14
				}
				Row {
					visible: root.app.runs(root.file)
					anchors.horizontalCenter: parent.horizontalCenter
					spacing: 8
					PillButton { visible: !root.file?.program?.added; text: "Add to the Start menu"; icon: "plus"; onClicked: root.app.runner.add(root.file.id, root.file.program) }
					PillButton { text: "Run"; icon: "play"; strong: true; onClicked: root.app.openInApp(root.file.id, false) }
				}
				PillButton { visible: !root.app.noApp && !root.file?.program; anchors.horizontalCenter: parent.horizontalCenter; text: "Open in its usual app"; icon: "open"; strong: true; onClicked: root.app.outside(root.file.path) }
			}
		}
	}
}
