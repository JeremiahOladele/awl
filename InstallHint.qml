import Quickshell
import QtQuick

// Something to install (or set up) from a terminal command: what it's for, a button that runs the
// command in awl's terminal (Terminal.qml), where you see what it's going to do and give your
// password, and the command itself with a copy button, to run it yourself instead.
// After the button is pressed, `checkAgain` fires every few seconds for a while, so the page can look
// again and drop this once it's installed.
Column {
	id: root
	property string about: ""            // "The wake word needs Vosk."
	property string command               // "sudo pacman -S --needed vosk-api python-vosk"
	property string action: "Install"     // the button's words
	property string icon: "download"
	property color tone: Theme.slider     // the colour of `about`
	signal checkAgain
	width: parent ? parent.width : 320
	spacing: 8

	function run(): void {
		Quickshell.execDetached({ command: ["qs", "-p", Quickshell.shellPath("Terminal.qml")], environment: { AWL_RUN: root.command } });
		watching.left = 200; // 10 minutes of looking
	}

	Timer {
		id: watching
		property int left: 0
		interval: 3000
		repeat: true
		running: left > 0 && root.visible
		onTriggered: { left--; root.checkAgain(); }
	}
	Timer { id: copiedFor; interval: 1500 }

	Text {
		visible: root.about !== ""
		width: parent.width
		wrapMode: Text.Wrap
		text: root.about
		color: root.tone
		font.pixelSize: 13
	}
	Flow {
		width: parent.width
		spacing: 8
		PillButton {
			id: go
			height: 34
			strong: true
			icon: root.icon
			text: watching.running ? root.action + " again" : root.action
			onClicked: root.run()
		}
		Rectangle { // the command, to copy
			width: Math.min(line.implicitWidth + 28 + 34, root.width)
			height: 34
			radius: 17
			color: Qt.alpha(Theme.text, 0.08)
			Text {
				id: line
				x: 14
				width: parent.width - 14 - 34
				anchors.verticalCenter: parent.verticalCenter
				text: root.command
				elide: Text.ElideMiddle
				color: Theme.textDim
				font { pixelSize: 12; family: AppLook.mono }
			}
			Rectangle {
				id: copy
				anchors { right: parent.right; rightMargin: 3; verticalCenter: parent.verticalCenter }
				width: 28
				height: 28
				radius: 14
				color: Qt.alpha(Theme.text, copyHit.pressed ? 0.2 : copyHit.containsMouse ? 0.13 : 0)
				Icon { anchors.centerIn: parent; name: copiedFor.running ? "check" : "copy"; size: 15; color: copiedFor.running ? Theme.good : Theme.textDim }
				MouseArea {
					id: copyHit
					anchors.fill: parent
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onClicked: { Quickshell.execDetached(["wl-copy", "--", root.command]); copiedFor.restart(); }
				}
				Tip { visible: copyHit.containsMouse; text: copiedFor.running ? "Copied" : "Copy the command" }
			}
		}
	}
}
