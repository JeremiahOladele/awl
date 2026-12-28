import Quickshell
import QtQuick

// The start menu grown into the compressor (Compress.qml does the work). While it is open the rest
// of the screen stays usable, so a file can be dragged in from Files Plus or anywhere else.
FocusScope {
	id: root
	property bool shown: false
	signal closed
	readonly property var c: Compress
	readonly property string kindName: ({ video: "Video", audio: "Sound", picture: "Picture", folder: "Folder", file: "File" })[c.info?.kind ?? "file"]

	onShownChanged: if (shown) keys.forceActiveFocus()
	Item {
		id: keys
		focus: true
		Keys.onEscapePressed: root.closed()
		Keys.onLeftPressed: if (!root.c.working && !root.c.result) root.c.level = Math.max(0, root.c.level - 1)
		Keys.onRightPressed: if (!root.c.working && !root.c.result) root.c.level = Math.min(root.c.levels - 1, root.c.level + 1)
		Keys.onReturnPressed: if (root.c.result) root.c.copy(); else root.c.compress()
	}

	// Drop a file anywhere on it
	DropArea {
		id: drop
		anchors.fill: parent
		enabled: !root.c.working
		onEntered: drag => drag.accept(Qt.CopyAction)
		onDropped: drop => {
			const url = (drop.urls ?? []).map(u => String(u)).find(u => u.startsWith("file://"));
			if (url) { drop.accept(Qt.CopyAction); root.c.open(decodeURIComponent(url), false); }
		}
	}

	// ---------------------------------------------------------------- top: back to the menu, name, close
	component Round: Rectangle {
		id: round
		property alias icon: drawn.name
		signal clicked
		width: 32; height: 32; radius: 16
		color: Qt.alpha(Theme.text, hit.pressed ? 0.24 : hit.containsMouse ? 0.14 : 0)
		Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
		Icon { id: drawn; anchors.centerIn: parent; size: 17 }
		MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: round.clicked() }
	}
	Item {
		id: top
		anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16; topMargin: 14 }
		height: 32
		Round { icon: "left"; onClicked: Ui.menuPage = "" }
		Row {
			anchors.centerIn: parent
			spacing: 8
			Icon { name: "compress"; size: 18; color: Theme.slider; anchors.verticalCenter: parent.verticalCenter }
			Text { text: "Compress"; color: Theme.text; font { pixelSize: 16; weight: Font.DemiBold } }
		}
		Round { anchors.right: parent.right; icon: "close"; onClicked: root.closed() }
	}

	// ---------------------------------------------------------------- nothing chosen yet
	Rectangle {
		visible: root.c.path === ""
		anchors { left: parent.left; right: parent.right; top: top.bottom; bottom: parent.bottom; margins: 20; topMargin: 14 }
		radius: 20
		color: Qt.alpha(Theme.text, drop.containsDrag ? 0.12 : 0.05)
		border { width: 2; color: Qt.alpha(drop.containsDrag ? Theme.slider : Theme.text, drop.containsDrag ? 0.9 : 0.2) }
		Behavior on color { ColorAnimation { duration: Theme.ms(150) } }
		Column {
			anchors.centerIn: parent
			spacing: 14
			Icon { anchors.horizontalCenter: parent.horizontalCenter; name: "compress"; size: 50; color: Theme.slider }
			Text {
				anchors.horizontalCenter: parent.horizontalCenter
				text: drop.containsDrag ? "Let go to compress it" : "Drop a file or folder here"
				color: Theme.text
				font { pixelSize: 19; weight: Font.DemiBold }
			}
			Text {
				anchors.horizontalCenter: parent.horizontalCenter
				text: "Videos, pictures and sound get smaller copies; anything else is packed into an archive."
				color: Theme.textDim
				font.pixelSize: 13
			}
			Item { width: 1; height: 6 }
			Row {
				anchors.horizontalCenter: parent.horizontalCenter
				spacing: 10
				PillButton { text: "Choose a file"; icon: "file"; strong: true; onClicked: root.c.choose(false) }
				PillButton { text: "Choose a folder"; icon: "folder"; onClicked: root.c.choose(true) }
			}
		}
	}

	// ---------------------------------------------------------------- a file chosen
	Item {
		visible: root.c.path !== ""
		anchors { left: parent.left; right: parent.right; top: top.bottom; bottom: parent.bottom; margins: 20; topMargin: 14 }

		// What goes in
		Rectangle {
			id: card
			width: parent.width
			height: 80
			radius: 18
			color: Qt.alpha(Theme.text, drop.containsDrag ? 0.14 : 0.07)
			border { width: drop.containsDrag ? 2 : 0; color: Theme.slider }
			Rectangle {
				id: thumb
				x: 10; anchors.verticalCenter: parent.verticalCenter
				width: 60; height: 60; radius: 12
				color: Qt.alpha(Theme.text, 0.08)
				clip: true
				Image {
					anchors.fill: parent
					visible: root.c.info?.kind === "picture"
					source: visible ? "file://" + root.c.path.split("/").map(encodeURIComponent).join("/") : ""
					sourceSize { width: 120; height: 120 }
					fillMode: Image.PreserveAspectCrop
					asynchronous: true
				}
				Icon {
					anchors.centerIn: parent
					visible: root.c.info?.kind !== "picture"
					size: 28
					name: ({ video: "video", audio: "music", folder: "folder" })[root.c.info?.kind ?? ""] ?? "file"
				}
			}
			Column {
				anchors { left: thumb.right; leftMargin: 14; right: other.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
				spacing: 4
				Text { width: parent.width; text: drop.containsDrag ? "Let go to compress this instead" : root.c.name; elide: Text.ElideMiddle; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
				Text {
					width: parent.width
					elide: Text.ElideRight
					color: Theme.textDim
					font.pixelSize: 12
					text: {
						const i = root.c.info;
						if (root.c.problem && !i) return root.c.problem;
						if (!i) return "Looking at it…";
						const parts = [root.kindName, Format.size(i.bytes)];
						if (i.w) parts.push(i.w + " × " + i.h);
						if (i.seconds) parts.push(Math.floor(i.seconds / 60) + ":" + String(Math.floor(i.seconds % 60)).padStart(2, "0"));
						if (i.kind === "folder") parts.push(i.files + (i.files === 1 ? " file" : " files"));
						return parts.join("  ·  ");
					}
				}
			}
			PillButton {
				id: other
				anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
				height: 34
				text: "Another…"
				enabled: !root.c.working
				onClicked: root.c.choose(false)
			}
		}

		// How hard
		Column {
			id: strength
			anchors { top: card.bottom; topMargin: 20; left: parent.left; right: parent.right }
			spacing: 10
			opacity: root.c.working || root.c.result ? 0.45 : 1
			enabled: !root.c.working && !root.c.result
			Behavior on opacity { NumberAnimation { duration: Theme.ms(200) } }
			Item {
				width: parent.width; height: 20
				Text { text: "Strength"; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
				Text {
					anchors.right: parent.right
					text: root.c.names[root.c.level] + "  ·  " + (root.c.level + 1) + " of " + root.c.levels
					color: Theme.slider
					font { pixelSize: 14; weight: Font.DemiBold }
				}
			}
			Item {
				width: parent.width
				height: 22
				// a notch for each strength
				Repeater {
					model: root.c.levels
					Rectangle {
						required property int index
						x: 11 + (parent.width - 22) * index / (root.c.levels - 1) - 2
						y: -6
						width: 4; height: 4; radius: 2
						color: Qt.alpha(Theme.text, index === root.c.level ? 0.9 : 0.3)
					}
				}
				LineSlider {
					anchors.fill: parent
					value: root.c.level / (root.c.levels - 1)
					onMoved: v => root.c.level = Math.round(v * (root.c.levels - 1))
				}
			}
			Item {
				width: parent.width; height: 14
				Repeater {
					model: root.c.levels
					Text {
						required property int index
						visible: index === 0 || index === 3 || index === root.c.levels - 1
						x: index === 0 ? 0 : index === root.c.levels - 1 ? parent.width - width : 11 + (parent.width - 22) * index / (root.c.levels - 1) - width / 2
						text: root.c.names[index]
						color: Theme.textDim
						font.pixelSize: 11
					}
				}
			}
			Text {
				width: parent.width
				text: root.c.info?.levels?.[root.c.level] ?? ""
				color: Theme.textDim
				font.pixelSize: 13
				wrapMode: Text.WordWrap
			}
		}

		// About how big
		Rectangle {
			id: outcome
			anchors { top: strength.bottom; topMargin: 18; left: parent.left; right: parent.right }
			height: 92
			radius: 18
			color: Qt.alpha(Theme.text, 0.07)
			readonly property real from: root.c.info?.bytes ?? 0
			readonly property real to: root.c.result ? root.c.result.bytes : root.c.guess ?? 0
			readonly property bool known: root.c.result !== null || root.c.guess !== null
			// (said only once it is sure: the first rough guess can come out high)
			readonly property bool noGain: known && (root.c.result !== null || root.c.estimatesFinal) && to >= from * 0.95
			Column {
				anchors { left: parent.left; leftMargin: 18; right: parent.right; rightMargin: 18; verticalCenter: parent.verticalCenter }
				spacing: 10
				Row {
					spacing: 10
					Text {
						anchors.baseline: big.baseline
						text: root.c.result ? "Now" : "About"
						color: Theme.textDim
						font.pixelSize: 14
						visible: outcome.known
					}
					Text {
						id: big
						text: !root.c.info ? "" : outcome.known ? Format.size(outcome.to)
							: root.c.working ? "Compressing at " + root.c.names[root.c.level] + " strength…" : "Working out how small it gets…"
						color: Theme.text
						font { pixelSize: outcome.known ? 26 : 15; weight: Font.DemiBold }
					}
					Text {
						anchors.baseline: big.baseline
						visible: outcome.known && outcome.from > 0 && (outcome.noGain || outcome.to < outcome.from)
						text: outcome.noGain ? (outcome.to > outcome.from ? "bigger than now" : "hardly smaller")
							: `${Math.round((1 - outcome.to / outcome.from) * 100)}% smaller (was ${Format.size(outcome.from)})`
						color: outcome.noGain ? Theme.warning : Theme.good
						font.pixelSize: 14
					}
					Text {
						anchors.baseline: big.baseline
						visible: outcome.known && !root.c.result && !root.c.estimatesFinal
						text: "· still checking"
						color: Theme.textDim
						font.pixelSize: 12
					}
				}
				Item {
					width: parent.width; height: 8
					Rectangle { width: parent.width; height: 8; radius: 4; color: Qt.alpha(Theme.text, 0.12) }
					Rectangle {
						width: outcome.known && outcome.from ? Math.min(1, outcome.to / outcome.from) * parent.width : 0
						height: 8; radius: 4
						color: outcome.noGain ? Theme.warning : root.c.result ? Theme.good : Theme.slider
						Behavior on width { NumberAnimation { duration: Theme.ms(300); easing.type: Easing.OutCubic } }
					}
				}
			}
		}

		// Working: how far
		Column {
			anchors { top: outcome.bottom; topMargin: 16; left: parent.left; right: parent.right }
			spacing: 8
			visible: root.c.working
			Item {
				width: parent.width; height: 18
				Text { text: "Compressing… " + Math.round(root.c.progress * 100) + "%"; color: Theme.text; font.pixelSize: 13 }
				Text { anchors.right: parent.right; text: root.c.timeLeft + (root.c.timeLeft ? "  ·  " : "") + "you can close this"; color: Theme.textDim; font.pixelSize: 13 }
			}
			Item {
				width: parent.width; height: 6
				Rectangle { width: parent.width; height: 6; radius: 3; color: Qt.alpha(Theme.text, 0.12) }
				Rectangle {
					width: parent.width * root.c.progress; height: 6; radius: 3; color: Theme.slider
					Behavior on width { NumberAnimation { duration: Theme.ms(250) } }
				}
			}
		}

		// What to do
		Item {
			anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
			height: 40
			Text {
				anchors { left: parent.left; right: buttons.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
				text: root.c.note || root.c.problem || (root.c.result ? "Ready: copy it or save it." : "")
				color: root.c.problem && !root.c.note ? Theme.danger : Theme.text
				elide: Text.ElideRight
				font.pixelSize: 13
			}
			Row {
				id: buttons
				anchors { right: parent.right; verticalCenter: parent.verticalCenter }
				spacing: 8
				PillButton { visible: root.c.working; text: "Stop"; icon: "stop"; onClicked: root.c.cancel() }
				PillButton {
					visible: !root.c.working && !root.c.result
					text: "Compress"; icon: "compress"; strong: true
					enabled: root.c.info !== null
					onClicked: root.c.compress()
				}
				PillButton { visible: root.c.result !== null; text: "Other strength"; icon: "sliders"; onClicked: root.c.result = null }
				PillButton { visible: root.c.result !== null; text: "Save…"; icon: "download"; onClicked: root.c.save() }
				PillButton { visible: root.c.result !== null; text: "Copy"; icon: "copy"; strong: true; onClicked: root.c.copy() }
			}
		}
	}
}
