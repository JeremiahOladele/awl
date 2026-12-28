import Quickshell
import Quickshell.Io
import QtQuick
import Qt.labs.folderlistmodel

// Clipper's Projects tab: everything Clipper has made, the recordings and the screenshots apart,
// newest first, and a way to start something new. A click opens one in Clipper's review window (to
// play, copy, save elsewhere or throw away). Recordings show a picture from inside them, made once by
// clipper.py thumbs into ~/.cache/awl/clipper/thumbs. Editing (CapCut-like projects) comes later.
Item {
	id: root
	required property string pictures
	required property string videos
	signal startNew(kind: string) // "record", "picture", "camera" or "clip" (the last seconds)
	property bool replay: false // the last seconds are kept ready: a button to save them
	readonly property string thumbs: (Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache") + "/awl/clipper/thumbs"
	property int thumbRound: 0 // bumped when new pictures of recordings are ready
	function refresh(): void {
		for (const m of [videoFiles, pictureFiles]) { const f = m.folder; m.folder = ""; m.folder = f; }
		makeThumbs.running = true;
	}
	function url(path: string): string { return "file://" + path.split("/").map(encodeURIComponent).join("/"); }
	function open(path: string): void {
		Quickshell.execDetached({ command: ["qs", "-p", Quickshell.shellPath("ClipperReview.qml")], environment: { AWL_CLIP: path, PIPEWIRE_PROPS: '{ application.name = "Clipper" node.name = "awl-clipper" application.icon-name = "awl-clipper" }' } });
	}

	FolderListModel {
		id: videoFiles
		folder: root.url(root.videos)
		showDirs: false
		showHidden: false
		sortField: FolderListModel.Time
		nameFilters: ["*.mp4", "*.mkv", "*.webm", "*.mov"]
		caseSensitive: false
		onCountChanged: if (status === FolderListModel.Ready) makeThumbs.running = true
	}
	FolderListModel {
		id: pictureFiles
		folder: root.url(root.pictures)
		showDirs: false
		showHidden: false
		sortField: FolderListModel.Time
		nameFilters: ["*.png", "*.jpg", "*.jpeg", "*.webp"]
		caseSensitive: false
	}
	Process {
		id: makeThumbs
		command: ["python3", Quickshell.shellPath("scripts/clipper.py"), "thumbs", root.videos, root.thumbs]
		onExited: root.thumbRound++
	}
	Component.onCompleted: makeThumbs.running = true

	Flickable {
		id: page
		anchors.fill: parent
		contentHeight: col.height + 20
		clip: true
		boundsBehavior: Flickable.StopAtBounds
		Column {
			id: col
			width: parent.width - 14
			spacing: 18

			// ---- start something
			Rectangle {
				width: parent.width
				height: newCol.height + 32
				radius: 18
				color: AppLook.surface
				Column {
					id: newCol
					x: 18; y: 16
					width: parent.width - 36
					spacing: 12
					Row {
						spacing: 12
						Icon { name: "plus"; size: 22; anchors.verticalCenter: parent.verticalCenter }
						Text { text: "Start something new"; color: Theme.text; font { pixelSize: 16; weight: Font.DemiBold } anchors.verticalCenter: parent.verticalCenter }
					}
					Flow {
						width: parent.width
						spacing: 10
						PillButton { height: 40; strong: true; text: "Record the screen"; icon: "record"; onClicked: root.startNew("record") }
						PillButton { height: 40; text: "Take a screenshot"; icon: "picture"; onClicked: root.startNew("picture") }
						PillButton { height: 40; text: "Use the camera"; icon: "camera"; onClicked: root.startNew("camera") }
						PillButton { visible: root.replay; height: 40; text: "Save the last " + ClipSettings.get("replaySeconds") + " seconds"; icon: "history"; onClicked: root.startNew("clip") }
					}
				}
			}

			Shelf { title: "Recordings"; icon: "video"; files: videoFiles; videos: true; empty: "No recordings yet. Record the screen or the camera and they show up here." }
			Shelf { title: "Screenshots and photos"; icon: "picture"; files: pictureFiles; videos: false; empty: "No screenshots yet. Press Print from anywhere, or take one here." }
		}
	}
	FilesScrollBar { flick: page; visible: room > 1; anchors { right: parent.right; top: parent.top; bottom: parent.bottom } }

	// One kind of file: a heading, the newest ones, and all of them on asking
	component Shelf: Column {
		id: shelf
		property string title
		property string icon
		property string empty
		property var files
		property bool videos
		property bool all: false
		readonly property int across: Math.max(1, Math.floor(width / 220))
		readonly property real cell: Math.floor(width / across)
		readonly property int few: across * 2
		width: parent.width
		spacing: 8
		Item {
			width: parent.width
			height: 34
			Row {
				anchors.verticalCenter: parent.verticalCenter
				spacing: 10
				Icon { name: shelf.icon; size: 20; anchors.verticalCenter: parent.verticalCenter }
				Text { text: shelf.title; color: Theme.text; font { pixelSize: 17; weight: Font.DemiBold } anchors.verticalCenter: parent.verticalCenter }
				Text { text: shelf.files.count; color: Theme.textDim; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter }
			}
			PillButton {
				visible: shelf.files.count > shelf.few
				anchors { right: parent.right; verticalCenter: parent.verticalCenter }
				height: 32
				text: shelf.all ? "Show fewer" : "Show all " + shelf.files.count
				onClicked: shelf.all = !shelf.all
			}
		}
		Text {
			visible: shelf.files.count === 0 && shelf.files.status === FolderListModel.Ready
			width: parent.width
			wrapMode: Text.Wrap
			text: shelf.empty
			color: Theme.textDim
			font.pixelSize: 13
		}
		Flow {
			width: parent.width
			Repeater {
				model: shelf.all ? shelf.files.count : Math.min(shelf.files.count, shelf.few)
				Item {
					id: tile
					required property int index
					readonly property string path: shelf.files.get(index, "filePath") ?? ""
					readonly property string name: shelf.files.get(index, "fileName") ?? ""
					width: shelf.cell
					height: Math.round(shelf.cell * 0.72)
					Rectangle {
						anchors { fill: parent; margins: 6 }
						radius: 14
						color: hover.containsMouse ? AppLook.raised : AppLook.surface
						clip: true
						Image {
							id: pic
							anchors { fill: parent; margins: 5; bottomMargin: 30 }
							source: tile.path === "" ? "" : !shelf.videos ? root.url(tile.path)
								: root.thumbRound > 0 ? root.url(root.thumbs + "/" + tile.name + ".jpg") + "?" + root.thumbRound : "" // once they're made
							sourceSize.width: 360
							asynchronous: true
							fillMode: Image.PreserveAspectCrop
							cache: false
							Icon { visible: shelf.videos && pic.status !== Image.Ready; anchors.centerIn: parent; name: "video"; size: 34; color: Theme.textDim }
						}
						Rectangle {
							visible: shelf.videos
							anchors { centerIn: pic }
							width: 40; height: 40; radius: 20
							color: Qt.alpha("#000000", 0.45)
							Icon { anchors.centerIn: parent; name: "play"; size: 20; color: "white" }
						}
						Text {
							anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 9 }
							text: tile.name.replace(/\.[^.]+$/, "")
							elide: Text.ElideMiddle
							color: Theme.text
							font.pixelSize: 12
						}
						MouseArea { id: hover; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.open(tile.path) }
					}
				}
			}
		}
	}
}
