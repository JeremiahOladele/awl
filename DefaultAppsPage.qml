import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import QtQuick

// Default apps: which app opens web links, email, folders, music, videos, pictures, text, PDFs and
// office documents (scripts/default-apps.py, which keeps the choice where every app looks for it).
// Each card shows the app in use; "Change" lists the apps that say they can open that kind.
SettingsPage {
	id: page
	property var kinds: []
	property string picking: "" // the kind whose apps are listed
	property string problem: ""
	readonly property var about: ({
		web: "Opens links from other apps and web pages saved on your PC.",
		mail: "Opens email links, like ones that start a new message.",
		files: "Opens folders, from other apps and from links.",
		music: "Opens songs and other sound files.",
		videos: "Opens video files.",
		pictures: "Opens photos and other pictures.",
		text: "Opens plain text and Markdown files.",
		pdf: "Opens PDF documents.",
		office: "Opens Word, Excel and PowerPoint files, and their LibreOffice kinds."
	})

	onShowingChanged: if (showing) look.running = true
	Process {
		id: look
		command: ["python3", Quickshell.shellPath("scripts/default-apps.py"), "list"]
		stdout: StdioCollector { onStreamFinished: page.took(text) }
	}
	Process {
		id: choose
		stdout: StdioCollector { onStreamFinished: page.took(text) }
	}
	function took(text: string): void {
		try {
			const got = JSON.parse(text);
			if (got.error) { problem = got.error; return; }
			kinds = got.kinds;
			problem = "";
			picking = "";
		} catch (e) {
			problem = "The list couldn't be read.";
		}
	}
	function pick(kind: string, app: string): void {
		if (choose.running) return;
		choose.command = ["python3", Quickshell.shellPath("scripts/default-apps.py"), "set", kind, app];
		choose.running = true;
	}
	function iconOf(app: var): string {
		const id = app.id.replace(/\.desktop$/, "");
		return Apps.own[id] ? Apps.iconOf(id) : Apps.icon(app.icon || id);
	}

	component AppLook: Row {
		property var app: null
		spacing: 10
		Item {
			visible: parent.app !== null
			width: 26; height: 26
			anchors.verticalCenter: parent.verticalCenter
			IconImage { id: art; anchors.fill: parent; source: parent.parent.app ? page.iconOf(parent.parent.app) : ""; visible: source != "" }
			Text { anchors.centerIn: parent; visible: !art.visible; text: (parent.parent.app?.name ?? "?").charAt(0).toUpperCase(); color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
		}
		Text {
			anchors.verticalCenter: parent.verticalCenter
			text: parent.app?.name ?? "None picked"
			color: parent.app ? Theme.text : Theme.textDim
			font.pixelSize: 14
		}
	}

	Text {
		visible: page.kinds.length === 0
		width: parent.width
		text: page.problem || "Looking…"
		color: page.problem ? Theme.warning : Theme.textDim
		font.pixelSize: 13
	}
	Repeater {
		model: page.kinds
		SettingCard {
			id: card
			required property var modelData
			readonly property bool open: page.picking === modelData.id
			title: modelData.name
			lit: page.flash === title
			about: page.about[modelData.id] ?? ""
			side: PillButton {
				visible: card.modelData.apps.length > 0
				height: 34
				text: card.open ? "Cancel" : "Change"
				onClicked: { page.problem = ""; page.picking = card.open ? "" : card.modelData.id; }
			}
			Column {
				width: parent.width
				spacing: 6
				AppLook { visible: !card.open; app: card.modelData.current }
				Text {
					visible: !card.open && card.modelData.apps.length === 0
					width: parent.width
					wrapMode: Text.Wrap
					text: "No app you have can open these yet. Install one from the Store, then pick it here."
					color: Theme.textDim
					font.pixelSize: 12
				}
				Repeater {
					model: card.open ? card.modelData.apps : []
					Rectangle {
						id: choice
						required property var modelData
						readonly property bool now: card.modelData.current?.id === modelData.id
						width: parent.width
						height: 44
						radius: 12
						color: Qt.alpha(Theme.text, now ? 0.12 : over.containsMouse ? 0.09 : 0.04)
						AppLook { x: 12; anchors.verticalCenter: parent.verticalCenter; app: choice.modelData }
						Text {
							visible: choice.now
							anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
							text: "In use"
							color: Theme.textDim
							font.pixelSize: 12
						}
						MouseArea {
							id: over
							anchors.fill: parent
							hoverEnabled: true
							cursorShape: Qt.PointingHandCursor
							onClicked: if (!choice.now) page.pick(card.modelData.id, choice.modelData.id); else page.picking = ""
						}
					}
				}
				Text {
					visible: card.open && (page.problem !== "" || choose.running)
					width: parent.width
					wrapMode: Text.Wrap
					text: choose.running ? "Saving…" : page.problem
					color: page.problem ? Theme.warning : Theme.textDim
					font.pixelSize: 12
				}
			}
		}
	}
}
