import Quickshell
import Quickshell.Widgets
import QtQuick

// Everything about one app, and the buttons to install, update, delete or open it.
Item {
	id: root
	property var app: null
	property real size: -1
	property var job: null
	signal back
	signal act(action: string)
	signal cancel

	// Keeps showing the last app while fading out
	property var shown: ({ id: "", name: "", summary: "", icon: "", about: "", shots: [], maker: "", version: "", license: "", home: "", via: "", have: "", launch: "", installed: false, update: false })
	onAppChanged: {
		if (!app) return;
		if (app.id !== shown.id) {
			flick.contentY = 0;
			sure = stopping = false;
		}
		shown = app;
	}
	readonly property bool mine: job !== null && job.id === shown.id
	readonly property bool working: mine && !job.ended
	readonly property bool blocked: job !== null && !job.ended && !mine // one at a time
	readonly property bool system: shown.via === "system"
	property bool sure: false     // Delete was clicked once
	property bool stopping: false // Cancel was clicked
	onWorkingChanged: stopping = false
	Timer { running: root.sure; interval: 3500; onTriggered: root.sure = false }

	readonly property var entry: shown.installed ? Apps.find(shown.launch.replace(/\.desktop$/, "")) : null

	Item {
		id: goBack
		width: 96
		height: 36
		Rectangle { anchors.fill: parent; radius: 18; color: Qt.alpha(Theme.text, overBack.containsMouse ? 0.14 : 0) }
		Icon { id: arrow; x: 8; anchors.verticalCenter: parent.verticalCenter; name: "left"; size: 18 }
		Text { anchors { left: arrow.right; leftMargin: 8; verticalCenter: parent.verticalCenter } text: "Back"; color: Theme.text; font.pixelSize: 14 }
		MouseArea { id: overBack; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.back() }
	}
	focus: app !== null
	onFocusChanged: if (focus) forceActiveFocus()
	Keys.onEscapePressed: root.back()

	Flickable {
		id: flick
		anchors { left: parent.left; right: parent.right; top: goBack.bottom; topMargin: 8; bottom: parent.bottom }
		contentHeight: content.height + 30
		clip: true
		boundsBehavior: Flickable.StopAtBounds

		Column {
			id: content
			anchors.horizontalCenter: parent.horizontalCenter
			width: Math.min(860, parent.width - 20)
			spacing: 20

			Item {
				width: parent.width
				height: Math.max(112, names.height)
				IconImage { id: picture; implicitSize: 104; source: root.shown.icon ? "file://" + root.shown.icon : ""; asynchronous: true }
				Icon { anchors.centerIn: picture; visible: root.shown.icon === ""; name: "download2"; size: 64; opacity: 0.6 }
				Column {
					id: names
					anchors { left: picture.right; leftMargin: 22; right: buttons.left; rightMargin: 20; verticalCenter: picture.verticalCenter }
					spacing: 4
					Text { width: parent.width; text: root.shown.name; textFormat: Text.PlainText; elide: Text.ElideRight; color: Theme.text; font { pixelSize: 26; weight: Font.Bold } }
					Text { width: parent.width; visible: text !== ""; text: root.shown.maker; textFormat: Text.PlainText; elide: Text.ElideRight; color: Theme.textDim; font.pixelSize: 13 }
					Text { width: parent.width; text: root.shown.summary; textFormat: Text.PlainText; wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight; color: Theme.text; font.pixelSize: 15 }
				}
				Column {
					id: buttons
					anchors { right: parent.right; verticalCenter: picture.verticalCenter }
					width: 150
					spacing: 8
					enabled: !root.working && !root.blocked
					opacity: root.working ? 0.4 : 1
					PillButton { width: parent.width; visible: !root.shown.installed; icon: "download"; text: "Install"; strong: true; onClicked: root.act("install") }
					PillButton { width: parent.width; visible: root.shown.installed && root.entry !== null; icon: "open"; text: "Open"; strong: !root.shown.update; onClicked: Apps.launch(root.entry) }
					PillButton { width: parent.width; visible: root.shown.update; icon: "restart"; text: "Update"; strong: true; onClicked: root.act("update") }
					PillButton {
						width: parent.width
						visible: root.shown.installed
						icon: "trash"
						text: root.sure ? "Really delete" : "Delete"
						tone: root.sure ? Theme.danger : Theme.text
						onClicked: {
							if (root.sure) root.act("delete");
							root.sure = !root.sure;
						}
					}
				}
			}

			// How far it is
			Rectangle {
				id: progress
				readonly property string phase: root.job?.phase ?? ""
				readonly property bool failed: root.mine && root.job.ended && root.job.error !== "" && root.job.error !== "Cancelled."
				visible: root.working || failed || root.blocked
				width: parent.width
				height: failed || root.blocked ? problem.height + 32 : 84
				radius: 18
				color: Qt.alpha(Theme.text, 0.065)

				Text {
					id: problem
					visible: progress.failed || root.blocked
					anchors { left: parent.left; right: parent.right; margins: 18; verticalCenter: parent.verticalCenter }
					wrapMode: Text.Wrap
					textFormat: Text.PlainText
					text: root.blocked ? `${root.job.name} is still being worked on. One at a time.` : progress.failed ? root.job.error : ""
					color: progress.failed ? Theme.danger : Theme.textDim
					font.pixelSize: 14
				}
				Item {
					visible: root.working
					anchors { fill: parent; margins: 18 }
					Text {
						id: doing
						text: root.stopping ? "Cancelling…" : ({
							start: "Starting…", allow: "Waiting for your permission…", refresh: "Checking for updates…",
							download: root.job?.part >= 0.995 ? "Finishing…" : "Downloading", install: "Installing", remove: "Deleting…"
						})[progress.phase] ?? ""
						color: Theme.text
						font { pixelSize: 14; weight: Font.DemiBold }
					}
					Text {
						anchors { right: stop.left; rightMargin: 16; baseline: doing.baseline }
						readonly property real part: root.job?.part ?? 0
						text: {
							if (!["download", "install"].includes(progress.phase)) return "";
							const percent = Math.floor(part * 100) + "%";
							return progress.phase === "download" && root.job.total > 0
								? `${percent}  ·  ${Format.size(root.job.done)} / ${Format.size(root.job.total)}` : percent;
						}
						color: Theme.text
						font { pixelSize: 14; weight: Font.DemiBold }
					}
					Bar {
						anchors { left: parent.left; right: stop.left; rightMargin: 16; bottom: parent.bottom; bottomMargin: 4 }
						height: 12
						property real part: root.job?.part ?? 0
						Behavior on part { NumberAnimation { duration: 200 } }
						value: part
						color: Theme.slider
					}
					PillButton {
						id: stop
						anchors { right: parent.right; verticalCenter: parent.verticalCenter }
						text: "Cancel"
						enabled: !root.stopping && ["allow", "refresh", "download"].includes(progress.phase)
						onClicked: {
							root.stopping = true;
							root.cancel();
						}
					}
				}
			}

			Rectangle { // a system package it works better with
				visible: (root.shown.need ?? null) !== null && !root.working && !root.blocked
				width: parent.width
				height: 64
				radius: 18
				color: Qt.alpha(Theme.text, 0.065)
				Text {
					anchors { left: parent.left; leftMargin: 18; right: addNeed.left; rightMargin: 14; verticalCenter: parent.verticalCenter }
					wrapMode: Text.Wrap
					text: !root.shown.need ? "" : root.shown.installed ? `${root.shown.need.why} It needs the system package ${root.shown.need.package}.`
						: `Also adds ${root.shown.need.package} at the end, which asks for your password. ${root.shown.need.why}`
					color: Theme.text
					font.pixelSize: 13
				}
				PillButton {
					id: addNeed
					anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
					visible: root.shown.installed
					width: visible ? implicitWidth : 0
					text: "Add"
					strong: true
					onClicked: root.act("extra")
				}
			}

			Text { // what Update means for apps from the system's own packages
				visible: root.shown.update && root.system && !root.working
				width: parent.width
				wrapMode: Text.Wrap
				text: `System apps can only be updated together, so this updates ${root.shown.waiting ?? "all"} packages on your computer.`
				color: Theme.textDim
				font.pixelSize: 13
			}

			Row {
				spacing: 10
				component Fact: Rectangle {
					property string name
					property string value
					visible: value !== ""
					width: Math.max(96, inside.width + 34)
					height: 56
					radius: 16
					color: Qt.alpha(Theme.text, 0.065)
					Column {
						id: inside
						anchors.centerIn: parent
						Text { anchors.horizontalCenter: parent.horizontalCenter; text: value; textFormat: Text.PlainText; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
						Text { anchors.horizontalCenter: parent.horizontalCenter; text: name; color: Theme.textDim; font.pixelSize: 11 }
					}
				}
				Fact { name: "Version"; value: (root.shown.have || root.shown.version).replace(/^\d+:/, "").replace(/-[\d.]+$/, "") }
				Fact { name: "Download"; value: root.size < 0 ? "…" : root.size === 0 ? "" : Format.size(root.size) }
				Fact { name: "From"; value: root.system ? "System packages" : "Flathub" }
				Fact { name: "License"; value: root.shown.license.startsWith("LicenseRef-proprietary") ? "Proprietary" : root.shown.license.length <= 26 ? root.shown.license : "" }
			}

			ListView {
				visible: root.shown.shots.length > 0
				width: parent.width
				height: 250
				orientation: ListView.Horizontal
				spacing: 12
				clip: true
				boundsBehavior: Flickable.StopAtBounds
				model: root.shown.shots
				delegate: Rectangle {
					required property string modelData
					width: shot.status === Image.Ready ? Math.max(120, shot.implicitWidth / shot.implicitHeight * 250) : 400
					height: 250
					radius: 14
					color: Qt.alpha(Theme.text, 0.06)
					Image {
						id: shot
						anchors.fill: parent
						source: parent.modelData
						asynchronous: true
						fillMode: Image.PreserveAspectFit
						opacity: status === Image.Ready ? 1 : 0
						Behavior on opacity { NumberAnimation { duration: Theme.ms(200) } }
					}
				}
			}

			Text {
				width: parent.width
				text: root.shown.about
				textFormat: Text.PlainText
				wrapMode: Text.Wrap
				lineHeight: 1.25
				color: Theme.text
				font.pixelSize: 14
			}
			PillButton { visible: root.shown.home !== ""; icon: "globe"; text: "Website"; onClicked: Qt.openUrlExternally(root.shown.home) }
		}
	}
}
