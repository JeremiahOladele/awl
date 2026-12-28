import Quickshell
import QtQuick

// Wi-Fi: on or off, the network you're on and its details, the ones around to join, and the saved ones.
SettingsPage {
	id: page
	property var got: null
	property string open: ""      // the network whose row is open, to type its password
	property string joining: ""   // being connected to
	property string problem: ""
	property string problemFor: ""
	readonly property var networks: (got?.networks ?? []).filter(n => !n.active)
	readonly property var here: got?.connected ?? null

	function look(scan: bool): void { info.go([scan ? "wifi-scan" : "wifi"], ""); }
	function join(ssid: string, password: string): void {
		joining = ssid;
		problem = "";
		act.go(["wifi-connect", ssid], password);
	}
	SysCall {
		id: info
		onAnswered: m => page.got = m
	}
	SysCall {
		id: act
		onAnswered: m => {
			if (!m.ok) { page.problem = m.error; page.problemFor = page.joining; }
			else page.open = "";
			page.joining = "";
			page.look(false);
		}
	}
	onShowingChanged: if (showing) look(true)
	Timer { interval: 6000; repeat: true; running: page.showing && !act.running; onTriggered: page.look(false) }

	SettingCard {
		title: "Wi-Fi"
		lit: page.flash === title
		about: !page.got ? "Looking…" : page.got.ok === false ? page.got.error
			: !page.got.device ? "This computer has no Wi-Fi card." : page.got.enabled ? "On" : "Off"
		side: Toggle {
			visible: !!page.got?.device
			on: page.got?.enabled ?? false
			onToggled: wanted => { page.got = Object.assign({}, page.got, { enabled: wanted }); act.go(["wifi-power", wanted ? "on" : "off"], ""); }
		}
	}

	SettingCard {
		title: "Connected to"
		lit: page.flash === title
		visible: page.here !== null
		about: page.here ? page.here.ssid : ""
		side: NetworkIcon { kind: "wifi"; level: (page.here?.signal ?? 0) / 100; size: 24 }
		Column {
			width: parent.width
			Fact { label: "Signal"; value: page.here ? page.here.signal + "%" : "" }
			Fact { label: "Band"; value: page.here?.band ?? "" }
			Fact { label: "Security"; value: page.here ? (page.here.secure ? page.here.security : "None, open network") : "" }
			Fact { label: "IP address"; value: page.here?.ip ?? "" }
			Fact { label: "Router"; value: page.here?.gateway ?? "" }
			Fact { label: "DNS"; value: page.here?.dns ?? "" }
			Fact { label: "Hardware address"; value: page.here?.mac ?? "" }
			Item { width: 1; height: 10 }
			Row {
				spacing: 8
				PillButton { text: "Disconnect"; icon: "close"; onClicked: act.go(["wifi-off", page.here.connection || page.here.ssid], "") }
				PillButton { text: "Forget"; icon: "trash"; tone: Theme.danger; onClicked: act.go(["wifi-forget", page.here.connection || page.here.ssid], "") }
			}
		}
	}

	SettingCard {
		title: "Networks"
		lit: page.flash === title
		visible: page.got?.enabled ?? false
		about: info.running && page.networks.length === 0 ? "Looking for networks…" : page.networks.length ? "" : "None found nearby."
		side: PillButton { text: info.running ? "Looking…" : "Look again"; icon: "restart"; enabled: !info.running; onClicked: page.look(true) }
		Column {
			width: parent.width
			spacing: 4
			Repeater {
				model: page.networks
				Rectangle {
					id: row
					required property var modelData
					readonly property bool opened: page.open === modelData.ssid
					readonly property bool busy: page.joining === modelData.ssid
					readonly property bool needs: modelData.secure && !modelData.saved
					width: parent.width
					height: opened ? 56 + more.height : 52
					radius: 16
					clip: true
					color: Qt.alpha(Theme.text, opened ? 0.08 : tap.containsMouse ? 0.06 : 0)
					Behavior on height { NumberAnimation { duration: Theme.ms(200); easing.type: Easing.OutCubic } }
					NetworkIcon { id: bars; x: 14; y: 14; kind: "wifi"; level: row.modelData.signal / 100; size: 22 }
					Column {
						anchors { left: bars.right; leftMargin: 14; right: parent.right; rightMargin: 14 }
						y: 9
						Text { width: parent.width; elide: Text.ElideRight; text: row.modelData.ssid; color: Theme.text; font.pixelSize: 14 }
						Text {
							text: row.busy ? "Connecting…" : [row.modelData.saved ? "Saved" : "", row.modelData.secure ? "Secured" : "Open", row.modelData.band].filter(t => t).join(" · ")
							color: Theme.textDim
							font.pixelSize: 11
						}
					}
					Icon { visible: row.modelData.secure; anchors { right: parent.right; rightMargin: 16 } y: 16; name: "lock"; size: 15; color: Theme.textDim }
					MouseArea {
						id: tap
						width: parent.width
						height: 52
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onClicked: {
							page.problem = "";
							if (row.needs) { page.open = row.opened ? "" : row.modelData.ssid; if (page.open) Qt.callLater(() => password.take()); }
							else page.open = row.opened ? "" : row.modelData.ssid;
						}
					}
					Column {
						id: more
						x: 50
						y: 52
						width: parent.width - 64
						spacing: 8
						Row {
							spacing: 8
							Field { id: password; visible: row.needs; width: 240; hidden: true; hint: "Password"; onAccepted: page.join(row.modelData.ssid, text) }
							PillButton {
								text: row.busy ? "Connecting…" : "Connect"
								strong: true
								enabled: !row.busy && (!row.needs || password.text.length >= 8)
								onClicked: page.join(row.modelData.ssid, row.needs ? password.text : "")
							}
						}
						Text {
							visible: page.problem !== "" && page.problemFor === row.modelData.ssid
							text: page.problem
							color: Theme.warning
							font.pixelSize: 12
						}
						Item { width: 1; height: 2 }
					}
				}
			}
		}
	}

	SettingCard {
		title: "Saved networks"
		lit: page.flash === title
		visible: (page.got?.saved ?? []).length > 0
		help: "Joined by itself when it's in reach. Forget one to stop that."
		Column {
			width: parent.width
			Repeater {
				model: page.got?.saved ?? []
				Item {
					required property var modelData
					width: parent.width
					height: 44
					Text { anchors.verticalCenter: parent.verticalCenter; text: modelData.name; color: Theme.text; font.pixelSize: 14 }
					PillButton {
						anchors { right: parent.right; verticalCenter: parent.verticalCenter }
						height: 34
						text: "Forget"
						onClicked: act.go(["wifi-forget", modelData.name], "")
					}
				}
			}
		}
	}
}
