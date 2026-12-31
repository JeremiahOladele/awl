import QtQuick
import QtQuick.Controls.Basic
import Flare.Native

// Flare's settings, as a page of its own (Ctrl+comma, or the gear at the bottom of the sidebar).
// Downloads: saved on their own into one folder, or (auto-save off) Flare asks where each one goes
// with awl's picker (Flare.qml askWhere). Also the ad blocker and dark pages, which have their own
// buttons in the address bar too.
Rectangle {
	id: root
	property var apps: [] // the web apps installed: { id, name, url, icon }
	signal openApp(string id)
	signal adsSwitched // the page scripts change with it (Flare.qml updateScripts)
	radius: 8
	color: Fl.panel2
	border.width: 1
	border.color: Fl.line

	// The folder downloads go to: picked with awl's picker, which answers in a file
	property string pickOut: ""
	function pickFolder(): void {
		pickOut = Native.env("XDG_RUNTIME_DIR") + "/flare-pick-folder-" + Date.now() + ".json";
		const req = { mode: "folder", title: "Save downloads in which folder?", accept: "Use this folder", app: "Flare",
			folder: Fl.saveFolder(), out: pickOut, filters: [], multiple: false };
		Native.run(["env", "AWL_PICK=" + JSON.stringify(req)].concat(Fl.picker()));
		picking.start();
	}
	Timer {
		id: picking
		interval: 400
		repeat: true
		property int ticks: 0
		onTriggered: {
			if (++ticks > 3000) { stop(); ticks = 0; return; } // 20 minutes: the picker was closed some other way
			if (!Native.exists(root.pickOut)) return;
			stop(); ticks = 0;
			let a = null;
			try { a = JSON.parse(Native.read(root.pickOut)); } catch (e) {}
			Native.run(["rm", "-f", "--", root.pickOut]);
			if (a && a.response === 0 && a.paths && a.paths.length) Fl.set("saveDir", a.paths[0]);
		}
	}

	component Section: Text { color: Fl.muted; font.pixelSize: 12; font.weight: Font.DemiBold; font.letterSpacing: 1; font.capitalization: Font.AllUppercase; topPadding: 8 }
	component Line: Rectangle {
		id: line
		property string title
		property string about
		property string picture
		default property alias controls: side.data
		width: parent.width
		height: Math.max(64, words.height + 24)
		radius: 12
		color: Fl.panel
		Image { id: pic; visible: line.picture !== ""; x: 14; anchors.verticalCenter: parent.verticalCenter; width: 36; height: 36; source: line.picture; sourceSize: Qt.size(96, 96) }
		Column {
			id: words
			anchors { left: parent.left; leftMargin: line.picture !== "" ? 64 : 16; right: side.left; rightMargin: 16; verticalCenter: parent.verticalCenter }
			spacing: 4
			Text { width: parent.width; text: line.title; color: Fl.text; font.pixelSize: 14; font.weight: Font.DemiBold; wrapMode: Text.Wrap }
			Text { width: parent.width; visible: text !== ""; text: line.about; color: Fl.muted; font.pixelSize: 12; wrapMode: Text.Wrap }
		}
		Row {
			id: side
			anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
			spacing: 8
		}
	}

	Flickable {
		anchors { fill: parent; margins: 28; leftMargin: 32; rightMargin: 32 }
		contentHeight: col.height
		clip: true
		ScrollBar.vertical: ScrollBar { width: 6 }
		Column {
			id: col
			width: Math.min(parent.width, 720)
			spacing: 10
			Text { text: "Settings"; color: Fl.text; font.pixelSize: 28; font.weight: Font.Bold; bottomPadding: 8 }

			Section { text: "Downloads" }
			Line {
				title: "Save downloads on their own"
				about: Fl.s("autoSave") ? "Each download goes straight into the folder below." : "Off: Flare asks where to save each download."
				Toggle { on: Fl.s("autoSave"); onToggled: Fl.set("autoSave", !Fl.s("autoSave")) }
			}
			Line {
				title: Fl.s("autoSave") ? "Save them in" : "Start the picker in"
				about: { Fl.rev; return Fl.saveFolder().replace(Native.home, "~"); }
				Pill { text: "Change"; onClicked: root.pickFolder() }
				Pill { visible: Fl.s("saveDir") !== ""; text: "Back to Downloads"; onClicked: Fl.set("saveDir", "") }
			}
			Line {
				title: "Everything downloaded"
				about: "The list, with ones still coming in (Ctrl+J)."
				Pill { text: "Open downloads"; onClicked: Fl.openDownloads() }
			}

			Section { text: "Web apps" }
			Line {
				visible: root.apps.length === 0
				title: "No web apps yet"
				about: "Open a site and press the install button in the address bar: it gets its own window, and an icon in the Start menu."
			}
			Repeater {
				model: root.apps
				Line {
					id: app
					required property var modelData
					property bool sure: false
					title: modelData.name
					about: Fl.host(modelData.url)
					picture: modelData.icon
					Pill { visible: !app.sure; text: "Remove"; onClicked: app.sure = true }
					Pill { visible: !app.sure; text: "Open"; onClicked: root.openApp(app.modelData.id) }
					Pill { visible: app.sure; text: "Keep"; onClicked: app.sure = false }
					Pill { visible: app.sure; text: "Remove it"; primary: true; onClicked: Native.removeWebApp(app.modelData.id) }
				}
			}

			Section { text: "Pages" }
			Line {
				title: "Block ads"
				about: "Sites you allow keep their ads (the shield in the address bar)."
				Toggle { on: Fl.s("ads"); onToggled: { Fl.set("ads", !Fl.s("ads")); root.adsSwitched(); } }
			}
			Line {
				title: "Dark pages"
				about: "Light sites drawn dark. Sites you turn it off for stay as they are (the moon in the address bar)."
				Toggle { on: Fl.s("dark"); onToggled: Fl.set("dark", !Fl.s("dark")) }
			}
		}
	}
}
