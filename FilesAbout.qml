import QtQuick

// A folder's properties: where it is, how much is in it (everything counted, dot files too) and when it changed.
FilesPopup {
	id: root
	required property var app
	boxWidth: 340
	property string folder: ""
	property var info: null
	function about(path: string, from: Item): void {
		folder = path;
		info = null;
		show(from);
		app.backend.ask("folder-about", { folder: path }, m => { if (root.folder === path) root.info = m; });
	}
	readonly property var lines: {
		const i = info;
		if (!i) return [["Where", FilesLook.tilde(folder)], ["Size", "Counting…"]];
		if (i.error) return [["", i.error]];
		const least = i.more ? "At least " : "";
		const n = (x, one) => `${x.toLocaleString(Qt.locale(), "f", 0)} ${one}${x === 1 ? "" : "s"}`;
		return [["Where", FilesLook.tilde(folder)], ["Size", least + FilesLook.size(i.size)],
			["In it", least + n(i.files, "file") + ", " + n(i.folders, "folder")],
			["Changed", new Date(i.changed * 1000).toLocaleString(Qt.locale(), "d MMM yyyy, hh:mm")]];
	}
	Column {
		x: 18
		y: 16
		width: root.boxWidth - 36
		spacing: 10
		bottomPadding: 14
		Row {
			spacing: 10
			Icon { name: "folder"; size: 20; color: "#ffd58a" }
			Text { width: root.boxWidth - 66; elide: Text.ElideMiddle; text: root.folder.split("/").pop() || "/"; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
		}
		Repeater {
			model: root.lines
			Row {
				required property var modelData
				spacing: 10
				Text { width: 64; text: modelData[0]; color: Theme.textDim; font.pixelSize: 12 }
				Text { width: root.boxWidth - 110; wrapMode: Text.WrapAnywhere; text: modelData[1]; color: Theme.text; font.pixelSize: 12 }
			}
		}
		PillButton { anchors.right: parent.right; height: 32; text: "Done"; onClicked: root.hide() }
	}
}
