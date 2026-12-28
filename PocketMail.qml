import Quickshell
import QtQuick

// The Mail tab of the top-right panel (PocketPanel.qml): the Gmail inbox, newest first, and a mail
// read right here (Inbox.qml), which marks it read. Read sign-in codes and security alerts go to
// Gmail's bin 5 minutes later, unless that's switched off below. Nothing is sent. Its size is its own.
Item {
	id: root
	property real room: 600
	property bool shown: false
	implicitWidth: 440
	implicitHeight: body.height
	onShownChanged: if (shown) Inbox.look()
	Timer { interval: 180000; repeat: true; running: root.shown; onTriggered: Inbox.refresh() }
	property real now: Date.now()
	Timer { interval: 15000; repeat: true; running: root.shown; onTriggered: root.now = Date.now() }
	function binNote(m: var): string {
		if (!Settings.mailTidy || !m.throwaway) return "";
		if (!m.binAt) return m.throwaway === "alert" ? "Security alert · goes to the bin 5 min after you read it" : "Code · goes to the bin 5 min after you read it";
		const mins = Math.ceil((m.binAt * 1000 - root.now) / 60000);
		return mins <= 0 ? "Going to the bin now" : "Goes to the bin in " + mins + " min";
	}

	component Words: Text {
		width: parent?.width ?? 0
		wrapMode: Text.Wrap
		color: Theme.textDim
		font.pixelSize: 12
	}

	Column {
		id: body
		width: parent.width
		spacing: 10

		// ---- no Gmail yet
		Column {
			visible: Inbox.setup
			width: parent.width
			spacing: 10
			Row {
				spacing: 10
				Icon { name: "mail"; size: 20; anchors.verticalCenter: parent.verticalCenter }
				Text { text: "Your mail, right here"; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } anchors.verticalCenter: parent.verticalCenter }
			}
			Words { text: Inbox.error }
			Words { text: "It uses the Gmail app password from Settings › Accounts, straight with Google: nothing goes through anyone else, and nothing in your inbox is changed." }
			PillButton {
				height: 34
				strong: true
				icon: "key"
				text: "Open Settings › Accounts"
				onClicked: { Ui.pocketScreen = ""; Quickshell.execDetached(["env", "AWL_PAGE=accounts", "qs", "-p", Quickshell.shellDir + "/SettingsApp.qml"]); }
			}
			PillButton { height: 30; icon: "restart"; text: Inbox.loading ? "Checking…" : "Check again"; onClicked: Inbox.refresh() }
		}

		// ---- the inbox
		Column {
			visible: !Inbox.setup && Inbox.open === null
			width: parent.width
			spacing: 10
			Item {
				width: parent.width
				height: 34
				Column {
					anchors { left: parent.left; right: tools.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
					spacing: 1
					Text {
						width: parent.width
						elide: Text.ElideRight
						text: Inbox.unread > 0 ? Inbox.unread + " unread" : Inbox.account ? "All read" : Inbox.loading ? "Checking your mail…" : "Inbox"
						color: Theme.text
						font { pixelSize: 15; weight: Font.DemiBold }
					}
					Text { width: parent.width; elide: Text.ElideRight; visible: text !== ""; text: Inbox.account; color: Theme.textDim; font.pixelSize: 11 }
				}
				Row {
					id: tools
					anchors { right: parent.right; verticalCenter: parent.verticalCenter }
					spacing: 6
					PillButton { height: 30; icon: "restart"; text: Inbox.loading ? "…" : ""; onClicked: Inbox.refresh() }
					PillButton { height: 30; icon: "open"; text: "Gmail"; onClicked: { Ui.pocketScreen = ""; Qt.openUrlExternally("https://mail.google.com/mail/?authuser=" + encodeURIComponent(Inbox.account)); } }
				}
			}
			Words { visible: Inbox.error !== ""; text: Inbox.error; color: Theme.danger }
			Words { visible: !Inbox.loading && Inbox.error === "" && Inbox.account !== "" && Inbox.mails.length === 0; text: "Your inbox is empty." }
			Words { visible: Inbox.binned !== ""; text: Inbox.binned + ". It stays there 30 days if you need it back."; color: Theme.good }
			Flickable {
				id: scroller
				width: parent.width
				height: Math.min(contentHeight, Math.max(160, root.room - 70))
				contentHeight: list.height
				clip: true
				boundsBehavior: Flickable.StopAtBounds
				Column {
					id: list
					width: parent.width
					spacing: 4
					Repeater {
						model: Inbox.mails
						Rectangle {
							id: mail
							required property var modelData
							width: list.width
							height: root.binNote(modelData) ? 68 : 54
							radius: 14
							color: Qt.alpha(Theme.text, hit.containsMouse ? 0.09 : modelData.unread ? 0.06 : 0.03)
							Rectangle {
								visible: mail.modelData.unread
								x: 9
								anchors.verticalCenter: parent.verticalCenter
								width: 7; height: 7; radius: 3.5
								color: Theme.slider
							}
							Column {
								anchors { left: parent.left; leftMargin: 24; right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
								spacing: 2
								Item {
									width: parent.width
									height: sender.height
									Text {
										id: sender
										anchors { left: parent.left; right: time.left; rightMargin: 8 }
										elide: Text.ElideRight
										text: mail.modelData.from
										color: Theme.text
										font { pixelSize: 13; weight: mail.modelData.unread ? Font.DemiBold : Font.Normal }
									}
									Text { id: time; anchors.right: parent.right; text: Inbox.when(mail.modelData.time); color: Theme.textDim; font.pixelSize: 11 }
								}
								Text {
									width: parent.width
									elide: Text.ElideRight
									text: mail.modelData.subject
									color: mail.modelData.unread ? Theme.text : Theme.textDim
									font.pixelSize: 12
								}
								Text {
									visible: text !== ""
									width: parent.width
									elide: Text.ElideRight
									text: root.binNote(mail.modelData)
									color: Theme.slider
									font.pixelSize: 10
								}
							}
							MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Inbox.read(mail.modelData.uid) }
						}
					}
				}
			}
		}

		// what goes to Gmail's bin on its own (it stays there 30 days)
		Repeater {
			model: [
				{ key: "mailTidy", text: "Bin sign-in code and security alert mails 5 minutes after they're read" },
				{ key: "mailBinPromotions", text: "Bin what Gmail puts in Promotions, as it comes" },
				{ key: "mailBinSocial", text: "Bin what Gmail puts in Social, as it comes" }
			]
			Row {
				required property var modelData
				visible: !Inbox.setup && Inbox.open === null
				width: parent.width
				spacing: 10
				Text {
					width: parent.width - 62
					anchors.verticalCenter: parent.verticalCenter
					wrapMode: Text.Wrap
					text: parent.modelData.text
					color: Theme.textDim
					font.pixelSize: 11
				}
				Toggle { anchors.verticalCenter: parent.verticalCenter; on: Settings[parent.modelData.key]; onToggled: on => Settings.set(parent.modelData.key, on) }
			}
		}
		Text {
			visible: !Inbox.setup && Inbox.open === null
			width: parent.width
			wrapMode: Text.Wrap
			text: "Receipts, orders, bookings and mail from people are never binned. Binned mail stays in Gmail's bin for 30 days."
			color: Qt.alpha(Theme.textDim, 0.8)
			font.pixelSize: 10
		}

		// ---- one mail
		Column {
			visible: !Inbox.setup && Inbox.open !== null
			width: parent.width
			spacing: 10
			Row {
				spacing: 8
				PillButton { height: 30; icon: "left"; text: "Inbox"; onClicked: Inbox.close() }
				PillButton {
					visible: (Inbox.open?.link ?? "") !== ""
					height: 30
					icon: "open"
					text: "Open in Gmail"
					onClicked: { const url = Inbox.open.link; Ui.pocketScreen = ""; Qt.openUrlExternally(url); }
				}
			}
			Text {
				width: parent.width
				wrapMode: Text.Wrap
				text: Inbox.open?.subject ?? ""
				color: Theme.text
				font { pixelSize: 16; weight: Font.DemiBold }
			}
			Text {
				width: parent.width
				elide: Text.ElideRight
				visible: (Inbox.open?.from ?? "") !== ""
				text: (Inbox.open?.from ?? "") + ((Inbox.open?.address ?? "") && Inbox.open.address !== Inbox.open.from ? "  <" + Inbox.open.address + ">" : "") + "  ·  " + Inbox.when(Inbox.open?.time ?? 0)
				color: Theme.textDim
				font.pixelSize: 12
			}
			Words { visible: Inbox.reading; text: "Opening it…" }
			Words {
				visible: Settings.mailTidy && (Inbox.open?.binAt ?? 0) > 0
				text: "A " + (Inbox.open?.throwaway === "alert" ? "security alert" : "sign-in code mail") + ": it goes to Gmail's bin in 5 minutes, where it stays 30 days."
				color: Theme.slider
			}
			Words { visible: (Inbox.open?.error ?? "") !== ""; text: Inbox.open?.error ?? ""; color: Theme.danger }
			Rectangle {
				visible: (Inbox.open?.text ?? "") !== ""
				width: parent.width
				height: Math.min(reading.contentHeight + 28, Math.max(180, root.room - 130))
				radius: 16
				color: Qt.alpha(Theme.text, 0.05)
				Flickable {
					id: readFlick
					anchors { fill: parent; margins: 14 }
					contentHeight: reading.contentHeight
					clip: true
					boundsBehavior: Flickable.StopAtBounds
					TextEdit {
						id: reading
						width: readFlick.width
						text: Inbox.open?.text ?? ""
						readOnly: true
						selectByMouse: true
						wrapMode: TextEdit.Wrap
						color: Theme.text
						selectionColor: Qt.alpha(Theme.slider, 0.6)
						font.pixelSize: 13
					}
				}
			}
		}
	}
}
