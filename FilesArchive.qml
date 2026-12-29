import QtQuick

// An archive in the viewer: what is in it, and buttons to unpack it.
Item {
	id: root
	required property var app
	property var file: null
	readonly property string path: file?.path ?? ""
	property var inside: null
	onPathChanged: look()
	Component.onCompleted: look()
	function look(): void {
		inside = null;
		const p = path;
		if (p && app.isArchive(p)) app.backend.ask("archive", { path: p }, m => { if (root.path === p) root.inside = m; });
	}
	Column {
		id: head
		anchors { top: parent.top; topMargin: 18; horizontalCenter: parent.horizontalCenter }
		width: Math.min(640, parent.width - 32)
		spacing: 14
		Row {
			spacing: 16
			width: parent.width
			FileThumb { id: pic; width: 64; height: 64; kind: "archive"; ext: root.file?.ext ?? "" }
			Column {
				anchors.verticalCenter: parent.verticalCenter
				width: parent.width - 80
				spacing: 4
				Text { width: parent.width; elide: Text.ElideMiddle; text: root.file?.name ?? ""; color: Theme.text; font { pixelSize: 16; weight: Font.DemiBold } }
				Text {
					width: parent.width
					wrapMode: Text.Wrap
					text: {
						const i = root.inside;
						if (!i) return "Looking inside…";
						if (i.error) return i.error;
						if (i.locked && !i.count) return "It's locked with a password.";
						return `${i.count.toLocaleString(Qt.locale(), "f", 0)} ${i.count === 1 ? "file" : "files"}` + (i.size ? ` · ${FilesLook.size(i.size)} when extracted` : "") + (i.locked ? " · locked with a password" : "");
					}
					color: Theme.textDim
					font.pixelSize: 13
				}
			}
		}
		Flow {
			width: parent.width
			spacing: 8
			PillButton { height: 36; text: "Extract here"; icon: "box"; strong: true; enabled: !root.inside?.error; onClicked: root.app.extract([root.path], "", "") }
			PillButton { height: 36; text: "Extract to…"; icon: "folder"; enabled: !root.inside?.error; onClicked: root.app.extractTo([root.path]) }
			PillButton { height: 36; text: "Open in another app"; icon: "open"; onClicked: root.app.openInApp(root.file.id) }
		}
	}
	Rectangle {
		anchors { top: head.bottom; topMargin: 16; bottom: parent.bottom; bottomMargin: 10; horizontalCenter: parent.horizontalCenter }
		width: head.width
		visible: names.count > 0 && height > 60
		radius: 12
		color: FilesLook.surface
		clip: true
		ListView {
			id: names
			anchors { fill: parent; margins: 8 }
			clip: true
			boundsBehavior: Flickable.StopAtBounds
			model: root.inside?.names ?? []
			delegate: Text {
				required property string modelData
				width: names.width
				leftPadding: 8
				height: 26
				verticalAlignment: Text.AlignVCenter
				elide: Text.ElideMiddle
				textFormat: Text.PlainText
				text: modelData
				color: Theme.text
				font.pixelSize: 12
			}
			footer: Text {
				readonly property int more: (root.inside?.count ?? 0) - names.count
				visible: more > 0
				height: visible ? 28 : 0
				leftPadding: 8
				verticalAlignment: Text.AlignVCenter
				text: `and ${more.toLocaleString(Qt.locale(), "f", 0)} more`
				color: Theme.textDim
				font.pixelSize: 12
			}
		}
	}
}
