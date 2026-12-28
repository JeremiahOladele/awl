//@ pragma UseQApplication
import QtQuick
import QtQuick.Controls
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

// awl's safe shell: what runs instead of the awl shell when it can't. Plain on purpose: nothing of
// awl's own (no Theme, Settings or singletons, any of which could be what broke), only Qt and
// Quickshell. A bar along the top of each screen: what happened, a terminal, the crash logs, trying
// awl again, and logging out, restarting or turning off.
//
//   AWL_SAFE_WHY=crash   started by keep-shell.sh after awl crashed over and over. "Try awl again"
//                        quits with code 75, and the keeper starts the real shell again.
//   AWL_SAFE_WHY=login   the safe login (session/awl-safe.desktop): awl is off for this whole login
//   AWL_POWER            what runs for log out / restart / turn off (tests: a stand-in), else
//                        hyprctl and systemctl
ShellRoot {
	id: root
	readonly property string why: Quickshell.env("AWL_SAFE_WHY") || "crash"
	readonly property string home: Quickshell.env("HOME")
	readonly property string crashDir: (Quickshell.env("XDG_STATE_HOME") || home + "/.local/state") + "/awl/crashes"
	readonly property string terminal: Quickshell.env("AWL_SAFE_TERMINAL") || "alacritty"
	readonly property color bg: "#16161a"
	readonly property color raised: "#26262c"
	readonly property color hover: "#33333b"
	readonly property color text: "#ececf1"
	readonly property color dim: "#9a9aa6"
	readonly property color warn: "#ff8a9a"
	property bool logsOpen: Quickshell.env("AWL_SAFE_LOGS") === "1" // (tests: open at start)
	property string asking: "" // "logout" | "reboot" | "poweroff": waiting for a second click

	function power(what: string): void {
		const fake = Quickshell.env("AWL_POWER");
		if (fake) { Quickshell.execDetached([fake, what]); return; }
		if (what === "logout") Quickshell.execDetached(["hyprctl", "dispatch", "hl.dsp.exit()"]);
		else Quickshell.execDetached(["systemctl", what]);
	}
	Timer { id: forget; interval: 4000; onTriggered: root.asking = "" }

	component Btn: Rectangle {
		id: b
		property string label
		property bool strong: false
		signal clicked
		implicitWidth: t.implicitWidth + 24
		implicitHeight: 28
		radius: 8
		color: hit.pressed ? Qt.darker(root.hover, 1.2) : hit.containsMouse ? root.hover : strong ? "#3a3340" : root.raised
		Text { id: t; anchors.centerIn: parent; text: b.label; color: b.strong ? root.warn : root.text; font.pixelSize: 13 }
		MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: b.clicked() }
	}
	// asks once more before it acts: the second click within 4 s does it
	component PowerBtn: Btn {
		required property string what
		required property string name
		label: root.asking === what ? name + "? Click again" : name
		strong: root.asking === what
		onClicked: {
			if (root.asking === what) { root.asking = ""; root.power(what); }
			else { root.asking = what; forget.restart(); }
		}
	}

	Variants {
		model: Quickshell.screens
		PanelWindow {
			id: bar
			required property var modelData
			screen: modelData
			anchors { left: true; right: true; top: true }
			implicitHeight: 40
			color: root.bg

			Row {
				anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
				spacing: 8
				Rectangle {
					width: badge.implicitWidth + 20; height: 26; radius: 13
					color: "#3a2a30"
					Text { id: badge; anchors.centerIn: parent; text: "Safe mode"; color: root.warn; font { pixelSize: 13; weight: Font.DemiBold } }
				}
				Text {
					anchors.verticalCenter: parent.verticalCenter
					visible: bar.width > 1150 // room for it beside the buttons
					text: root.why === "login" ? "awl is off for this login" : "awl kept crashing, so it was stopped"
					color: root.dim
					font.pixelSize: 13
				}
				Item { width: 6; height: 1 }
				Btn { label: "Terminal"; onClicked: Quickshell.execDetached([root.terminal]) }
				Btn { label: root.logsOpen ? "Hide crash logs" : "Crash logs"; onClicked: root.logsOpen = !root.logsOpen }
				Btn {
					visible: root.why === "crash"
					label: "Try awl again"
					strong: true
					onClicked: Qt.exit(75)
				}
				// workspaces, so windows aren't lost
				Repeater {
					model: Hyprland.workspaces
					Rectangle {
						required property var modelData
						visible: modelData.id > 0
						width: 26; height: 26; radius: 13
						color: modelData.focused ? root.hover : "transparent"
						border { width: 1; color: root.raised }
						Text { anchors.centerIn: parent; text: modelData.id; color: root.text; font.pixelSize: 12 }
						MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: parent.modelData.activate() }
					}
				}
			}
			Row {
				anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
				spacing: 8
				Text {
					anchors.verticalCenter: parent.verticalCenter
					rightPadding: 6
					color: root.text
					font.pixelSize: 13
					text: Qt.formatTime(clock.date, "hh:mm")
				}
				PowerBtn { what: "logout"; name: "Log out" }
				PowerBtn { what: "reboot"; name: "Restart" }
				PowerBtn { what: "poweroff"; name: "Turn off" }
			}
		}
	}
	SystemClock { id: clock; precision: SystemClock.Minutes }

	// ---- the crash logs: what awl said before each crash (keep-shell.sh keeps the last 10)
	FloatingWindow {
		id: logWin
		visible: root.logsOpen
		title: "awl crash logs"
		implicitWidth: 900
		implicitHeight: 560
		color: root.bg
		onVisibleChanged: if (!visible) root.logsOpen = false
		FolderListModel {
			id: logs
			folder: "file://" + root.crashDir
			nameFilters: ["crash-*.log"]
			sortField: FolderListModel.Name
			sortReversed: true
			showDirs: false
		}
		property string picked: ""
		readonly property string shown: picked || (logs.count > 0 ? logs.get(0, "filePath") : "")
		FileView { id: logText; path: logWin.shown; watchChanges: true; onFileChanged: reload() }
		ListView {
			id: list
			anchors { left: parent.left; top: parent.top; bottom: parent.bottom; margins: 10 }
			width: 250
			clip: true
			spacing: 4
			model: logs
			delegate: Rectangle {
				id: row
				required property string fileName
				required property string filePath
				width: ListView.view.width
				height: 34
				radius: 8
				color: filePath === logWin.shown ? root.hover : rowHit.containsMouse ? root.raised : "transparent"
				Text {
					anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
					// crash-20261225-104818-296.log → 2026-12-25 10:48:18
					text: { const m = /crash-(\d{4})(\d\d)(\d\d)-(\d\d)(\d\d)(\d\d)/.exec(row.fileName); return m ? `${m[1]}-${m[2]}-${m[3]}  ${m[4]}:${m[5]}:${m[6]}` : row.fileName; }
					color: root.text
					font.pixelSize: 13
				}
				MouseArea { id: rowHit; anchors.fill: parent; hoverEnabled: true; onClicked: logWin.picked = row.filePath }
			}
			Text { visible: logs.count === 0; text: "No crashes kept"; color: root.dim; font.pixelSize: 13; padding: 10 }
		}
		ScrollView {
			anchors { left: list.right; right: parent.right; top: parent.top; bottom: parent.bottom; margins: 10 }
			TextArea {
				readOnly: true
				selectByMouse: true
				wrapMode: TextEdit.Wrap
				text: logText.loaded ? logText.text() : ""
				color: root.text
				font { family: "monospace"; pixelSize: 12 }
				background: Rectangle { color: root.raised; radius: 8 }
			}
		}
	}
}
