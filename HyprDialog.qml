//@ pragma AppId awl-dialog
//@ pragma ShellId awl-dialog
//@ pragma IconTheme breeze-dark
import Quickshell
import Quickshell.Io
import QtQuick

// awl's look for Hyprland's own dialogs: "Application Not Responding" (Terminate or Wait) and its
// permission requests. Hyprland runs hyprland-dialog, found first on its PATH in ~/.local/bin as
// scripts/hyprland-dialog, which opens this with what it was given (AWL_DIALOG, JSON: title, apptitle,
// text, buttons) and prints the button picked, from the file in AWL_DIALOG_ANSWER, as hyprland-dialog
// does. Closed without one: nothing. When Hyprland ends the dialog itself (the app answers again), the
// script goes, and this follows within a second (AWL_DIALOG_PARENT).
ShellRoot {
	id: shell
	Component.onCompleted: {
		Quickshell.watchFiles = false;
		Qt.callLater(() => window.visible = true); // by now awl's size is read: a window keeps the size it opens with
	}
	readonly property var req: {
		try {
			return JSON.parse(Quickshell.env("AWL_DIALOG") || "{}");
		} catch (e) {
			return {};
		}
	}
	readonly property var buttons: String(req.buttons || "OK").split(";").filter(b => b !== "")
	readonly property string heading: req.apptitle || req.title || "Hyprland"
	readonly property string body: String(req.text || "").replace(/\\n|\n/g, "<br>") // shown as simple HTML
	readonly property bool frozen: /not responding/i.test(heading + " " + (req.title || ""))
	// "Terminate" and the like are drawn red; the last button is the main one, unless it's one of those
	function harsh(b: string): bool {
		return /^(terminate|kill|force quit|deny|close it)$/i.test(b.trim());
	}
	function answer(b: string): void {
		out.setText(b);
		Qt.quit();
	}
	FileView {
		id: out
		path: Quickshell.env("AWL_DIALOG_ANSWER") || ""
		blockWrites: true
	}
	// Hyprland ended the dialog: the script that started this is gone
	FileView {
		id: parentAlive
		path: Quickshell.env("AWL_DIALOG_PARENT") ? "/proc/" + Quickshell.env("AWL_DIALOG_PARENT") + "/stat" : ""
		printErrors: false
		onLoadFailed: Qt.quit()
	}
	Timer {
		interval: 1000
		repeat: true
		running: parentAlive.path !== ""
		onTriggered: parentAlive.reload()
	}

	// For testing only: AWL_DIALOG_SHOT saves a picture of it, then AWL_DIALOG_AUTO presses that button
	Timer {
		interval: 900
		running: (Quickshell.env("AWL_DIALOG_AUTO") || Quickshell.env("AWL_DIALOG_SHOT") || "") !== ""
		onTriggered: {
			const press = () => { if (Quickshell.env("AWL_DIALOG_AUTO")) shell.answer(Quickshell.env("AWL_DIALOG_AUTO")); };
			if (Quickshell.env("AWL_DIALOG_SHOT"))
				frame.grabToImage(r => { r.saveToFile(Quickshell.env("AWL_DIALOG_SHOT")); press(); });
			else
				press();
		}
	}
	FloatingWindow {
		id: window
		title: shell.req.title || "Hyprland"
		color: "transparent"
		visible: false
		// as big as what is in it is drawn: AwlWindow draws at awl's size (Theme.scale)
		readonly property int wide: 480
		implicitWidth: Math.ceil(wide * Theme.scale)
		implicitHeight: Math.ceil((card.implicitHeight + 40) * Theme.scale)
		onClosed: Qt.quit()
		AwlWindow {
			id: frame // fills the window by itself (Scaled)
			title: ""
			onDone: Qt.quit()
			Column {
				id: card
				x: 28
				y: 8
				width: window.wide - 56
				spacing: 16
				Row {
					spacing: 14
					Rectangle {
						width: 44
						height: 44
						radius: 22
						color: Qt.alpha(shell.frozen ? Theme.warning : Theme.slider, 0.22)
						Icon {
							anchors.centerIn: parent
							visible: !shell.frozen
							name: "lock"
							size: 22
						}
						Text { // not the "alert" icon: that is the small mark in the corner of another icon
							anchors.centerIn: parent
							visible: shell.frozen
							text: "!"
							color: Theme.warning
							font { pixelSize: 26; weight: Font.Bold }
						}
					}
					Text {
						anchors.verticalCenter: parent.verticalCenter
						width: card.width - 58
						text: shell.heading
						color: Theme.text
						wrapMode: Text.Wrap
						font {
							pixelSize: 18
							weight: Font.Bold
						}
					}
				}
				Text {
					width: parent.width
					visible: text !== ""
					text: shell.body
					textFormat: Text.StyledText // Hyprland puts names in <b>…</b>
					wrapMode: Text.Wrap
					color: Theme.textDim
					font.pixelSize: 13
					lineHeight: 1.15
				}
				Text {
					width: parent.width
					visible: shell.frozen
					text: "Wait gives it more time. Terminate closes it now, and anything not saved in it is lost."
					wrapMode: Text.Wrap
					color: Theme.textDim
					font.pixelSize: 12
				}
				Row {
					anchors.right: parent.right
					spacing: 10
					Repeater {
						model: shell.buttons
						PillButton {
							required property string modelData
							required property int index
							height: 38
							text: modelData
							strong: index === shell.buttons.length - 1 && !shell.harsh(modelData)
							tone: shell.harsh(modelData) ? Theme.danger : Theme.text
							onClicked: shell.answer(modelData)
						}
					}
				}
			}
			Keys.onEscapePressed: Qt.quit()
		}
	}
}
