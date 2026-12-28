import Quickshell
import Quickshell.Widgets
import Quickshell.Services.Mpris
import QtQuick

// Where the Media tab's music comes from: a button showing it (for an app: a click goes to it) and an
// arrow opening the list to pick from (Media.pick): whatever plays newest, each app that plays, and
// the built-in Spotify and YouTube Music (Flare keeps them: FlareLink).
Item {
	id: root
	property bool up: true      // the list opens above it (else below)
	property real room: 320     // how tall the list may be
	property real listWidth: width
	property var player: null   // the app shown, when it isn't a built-in one
	readonly property bool open: list.visible
	readonly property string builtin: Media.picked.startsWith("builtin:") ? Media.picked.slice(8) : ""
	readonly property var builtins: [
		{ site: "sp", name: "Spotify", about: "Built in: your account, awl's look" },
		{ site: "yt", name: "YouTube Music", about: "Built in: the site, small" }
	]
	function close(): void { list.visible = false; }
	// A point (in `from`'s coordinates) on the button, the arrow or the open list
	function holds(from: Item, x: real, y: real): bool {
		for (const it of [row, list]) {
			if (!it.visible) continue;
			const q = it.mapFromItem(from, x, y);
			if (q.x >= 0 && q.y >= 0 && q.x <= it.width && q.y <= it.height) return true;
		}
		return false;
	}
	implicitHeight: 46
	implicitWidth: 240

	component Label: Text {
		color: Theme.text
		textFormat: Text.PlainText
		elide: Text.ElideRight
		font.pixelSize: 13
	}
	// The built-in ones' mark: a coloured dot
	component Badge: Rectangle {
		property string site
		width: 22; height: 22; radius: 11
		color: site === "sp" ? "#1ed760" : "#ff2d46"
		Icon {
			anchors.centerIn: parent
			name: parent.site === "sp" ? "music" : "play"
			size: 12
			color: parent.site === "sp" ? "#0b0b0b" : "white"
			fill: parent.site === "yt" ? "white" : "transparent"
		}
	}

	Item {
		id: row
		anchors.fill: parent
		Rectangle {
			id: app
			anchors { left: parent.left; right: pick.left; rightMargin: 6; top: parent.top; bottom: parent.bottom }
			radius: height / 2
			color: Qt.alpha(Theme.text, appArea.pressed ? 0.16 : appArea.containsMouse ? 0.12 : 0.08)
			Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
			Row {
				anchors.centerIn: parent
				width: Math.min(implicitWidth, app.width - 24)
				spacing: 8
				Badge { visible: root.builtin !== ""; anchors.verticalCenter: parent.verticalCenter; site: root.builtin }
				IconImage {
					id: appImage
					anchors.verticalCenter: parent.verticalCenter
					implicitSize: 20
					source: root.builtin === "" ? Media.appIcon(root.player) : ""
					visible: source !== "" && status === Image.Ready
				}
				Icon { visible: root.builtin === "" && !appImage.visible; anchors.verticalCenter: parent.verticalCenter; name: "music"; size: 18 }
				Label {
					anchors.verticalCenter: parent.verticalCenter
					width: Math.min(implicitWidth, app.width - 24 - 30)
					text: root.builtin !== "" ? root.builtins.find(b => b.site === root.builtin).name : root.player ? Media.appName(root.player) : "Where it comes from"
					font.pixelSize: 14
				}
			}
			MouseArea {
				id: appArea
				anchors.fill: parent
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				onClicked: root.builtin === "" && root.player ? Media.raise(root.player) : list.visible = !list.visible
			}
			Tip { visible: appArea.containsMouse && root.builtin === "" && root.player !== null; text: "Go to " + Media.appName(root.player) }
		}
		RoundIcon {
			id: pick
			anchors { right: parent.right; verticalCenter: parent.verticalCenter }
			width: parent.height; height: parent.height
			icon: "down"
			iconSize: 16
			lit: list.visible
			onClicked: list.visible = !list.visible
			Tip { visible: pick.hovered && !list.visible; text: "Pick where the music comes from" }
		}
	}

	// The choices
	Rectangle {
		id: list
		visible: false
		anchors {
			right: parent.right
			bottom: root.up ? parent.top : undefined
			top: root.up ? undefined : parent.bottom
			bottomMargin: 8
			topMargin: 8
		}
		width: Math.max(root.listWidth, 280)
		height: Math.min(choices.height + 12, root.room)
		radius: 18
		color: Theme.deep
		border { width: 1; color: Qt.alpha(Theme.text, 0.1) }
		z: 30
		clip: true
		Flickable {
			anchors { fill: parent; margins: 6 }
			contentHeight: choices.height
			boundsBehavior: Flickable.StopAtBounds
			Column {
				id: choices
				width: parent.width
				Repeater {
					model: [{ auto: true }].concat(Media.players.map(p => ({ player: p }))).concat([{ head: "Built in" }]).concat(root.builtins)
					Item {
						id: choice
						required property var modelData
						readonly property bool head: modelData.head !== undefined
						readonly property bool auto: modelData.auto === true
						readonly property var player: modelData.player ?? null
						readonly property string site: modelData.site ?? ""
						readonly property string value: auto ? "" : site !== "" ? "builtin:" + site : player ? player.dbusName : ""
						readonly property bool chosen: !head && Media.picked === value
						width: choices.width
						height: head ? 30 : 50
						Label {
							visible: choice.head
							x: 12
							anchors.bottom: parent.bottom
							anchors.bottomMargin: 4
							text: choice.modelData.head ?? ""
							color: Theme.textDim
							font { pixelSize: 12; weight: Font.DemiBold }
						}
						Rectangle {
							visible: !choice.head
							anchors.fill: parent
							radius: 12
							color: Qt.alpha(Theme.text, choiceArea.containsMouse ? 0.1 : choice.chosen ? 0.06 : 0)
							Badge { visible: choice.site !== ""; x: 11; anchors.verticalCenter: parent.verticalCenter; site: choice.site }
							IconImage {
								id: choiceImage
								x: 10
								anchors.verticalCenter: parent.verticalCenter
								implicitSize: 24
								source: choice.player ? Media.appIcon(choice.player) : ""
								visible: source !== "" && status === Image.Ready
							}
							Icon {
								x: 12
								visible: choice.site === "" && !choiceImage.visible
								anchors.verticalCenter: parent.verticalCenter
								name: choice.auto ? "spark" : "music"
								size: 20
							}
							Column {
								x: 44
								anchors.verticalCenter: parent.verticalCenter
								width: parent.width - 44 - 34
								Label {
									width: parent.width
									text: choice.auto ? "Newest playing" : choice.site !== "" ? choice.modelData.name : Media.appName(choice.player)
									font { pixelSize: 14; weight: Font.DemiBold }
								}
								Label {
									width: parent.width
									text: choice.auto ? "Whatever started playing last"
										: choice.site !== "" ? choice.modelData.about
										: !choice.player ? ""
										: (choice.player.isPlaying ? "Playing · " : choice.player.playbackState === MprisPlaybackState.Paused ? "Paused · " : "")
											+ (choice.player.trackTitle || "Nothing chosen")
									color: Theme.textDim
									font.pixelSize: 12
								}
							}
							Icon {
								anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
								visible: choice.chosen
								name: "check"
								size: 16
								color: Theme.slider
							}
							MouseArea {
								id: choiceArea
								anchors.fill: parent
								hoverEnabled: true
								cursorShape: Qt.PointingHandCursor
								onClicked: { Media.pick(choice.value); list.visible = false; }
							}
						}
					}
				}
			}
		}
	}
}
