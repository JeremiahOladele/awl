import Quickshell
import Quickshell.Io
import QtQuick

// VPN: your VPN connections (NetworkManager) to switch on and off, adding one from the file your
// VPN service gives you (WireGuard .conf, OpenVPN .ovpn), and removing one. One that needs a
// password or a code each time connects in the terminal, which asks for it.
SettingsPage {
	id: page
	property var got: null
	property string problem: ""
	property string busy: ""   // the connection being switched
	property string sure: ""   // remove clicked once
	readonly property var list: got?.connections ?? []
	SysCall { id: info; onAnswered: m => page.got = m }
	SysCall {
		id: act
		property string uuid: ""
		onAnswered: m => {
			page.problem = m.ok ? "" : m.error;
			page.needs = m.needsPassword ? act.uuid : "";
			page.busy = "";
			info.go(["vpn"], "");
		}
	}
	property string needs: ""  // the connection that wants a password typed
	function go(args: var, uuid: string): void { if (act.running) return; act.uuid = uuid; busy = uuid; problem = ""; act.go(args, ""); }
	onShowingChanged: if (showing) info.go(["vpn"], "")
	Timer { interval: 4000; repeat: true; running: page.showing && !act.running; onTriggered: info.go(["vpn"], "") }
	Timer { id: unsure; interval: 4000; onTriggered: page.sure = "" }

	// adding: the file picker, then nmcli imports what was picked
	property string pickFile: ""
	function pick(): void {
		pickFile = (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/awl-vpn-pick-" + Date.now() + ".json";
		picker.environment = { AWL_PICK: JSON.stringify({ mode: "open", title: "Pick your VPN file (.conf or .ovpn)", app: "Settings",
			folder: Quickshell.env("HOME") + "/Downloads", out: pickFile, filters: [], multiple: false }) };
		picker.running = true;
	}
	Process { id: picker; command: ["qs", "-p", Quickshell.shellPath("FilePicker.qml")]; onExited: picked.reload() }
	FileView {
		id: picked
		path: page.pickFile
		printErrors: false
		onLoaded: {
			let a; try { a = JSON.parse(text()); } catch (e) { return; }
			if (a.response === 0 && a.paths?.length) page.go(["vpn-import", decodeURIComponent(a.paths[0]).replace(/^file:\/\//, "")], "");
		}
	}

	SettingCard {
		title: "VPN"
		lit: page.flash === title
		about: !page.got ? "Looking…" : page.list.some(c => c.active) ? "Connected: what you do online goes through " + page.list.find(c => c.active).name + "."
			: page.list.length ? "Not connected." : "No VPN yet. Add the file your VPN service gives you, for WireGuard or OpenVPN."
		side: PillButton { height: 34; text: "Add"; icon: "plus"; onClicked: page.pick() }
		Column {
			width: parent.width
			spacing: 6
			Repeater {
				model: page.list
				Rectangle {
					id: row
					required property var modelData
					width: parent.width
					height: 52
					radius: 14
					color: Qt.alpha(Theme.text, row.modelData.active ? 0.1 : 0.045)
					Icon { id: mark; x: 14; anchors.verticalCenter: parent.verticalCenter; name: "lock"; size: 18; color: row.modelData.active ? Theme.text : Theme.textDim }
					Column {
						anchors { left: mark.right; leftMargin: 12; right: buttons.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
						spacing: 2
						Text { width: parent.width; elide: Text.ElideRight; text: row.modelData.name; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
						Text {
							text: row.modelData.kind + " · " + (page.busy === row.modelData.uuid ? "Working…" : row.modelData.connecting ? "Connecting…" : row.modelData.active ? "Connected" : "Off")
							color: Theme.textDim
							font.pixelSize: 11
						}
					}
					Row {
						id: buttons
						anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
						spacing: 6
						PillButton {
							visible: page.needs === row.modelData.uuid
							height: 32
							text: "Connect in the terminal"
							onClicked: Quickshell.execDetached({ command: ["qs", "-p", Quickshell.shellPath("Terminal.qml")], environment: { AWL_RUN: "nmcli --ask connection up uuid " + row.modelData.uuid } })
						}
						PillButton {
							visible: page.sure !== row.modelData.uuid
							height: 32
							strong: !row.modelData.active
							text: row.modelData.active ? "Disconnect" : "Connect"
							onClicked: page.go([row.modelData.active ? "vpn-down" : "vpn-up", row.modelData.uuid], row.modelData.uuid)
						}
						PillButton {
							height: 32
							text: page.sure === row.modelData.uuid ? "Sure? Click again" : ""
							icon: page.sure === row.modelData.uuid ? "check" : "trash"
							tone: page.sure === row.modelData.uuid ? Theme.danger : Theme.text
							onClicked: {
								if (page.sure !== row.modelData.uuid) { page.sure = row.modelData.uuid; unsure.restart(); return; }
								page.sure = "";
								page.go(["vpn-remove", row.modelData.uuid], row.modelData.uuid);
							}
						}
					}
				}
			}
			Text {
				visible: page.problem !== ""
				width: parent.width
				wrapMode: Text.Wrap
				text: page.problem
				color: Theme.warning
				font.pixelSize: 12
			}
		}
	}
	SettingCard {
		title: "Kinds of VPN"
		about: "WireGuard works as it is. OpenVPN " + ((page.got?.plugins ?? []).includes("openvpn") ? "is installed too." : "needs networkmanager-openvpn.")
			+ " A work VPN may use another kind: Cisco AnyConnect needs networkmanager-openconnect."
		Column { // holds no space while the hint is hidden
			width: parent.width
			InstallHint {
				visible: page.got !== null && !(page.got.plugins ?? []).includes("openvpn")
				about: "For OpenVPN:"
				command: "sudo pacman -S --needed networkmanager-openvpn"
				onCheckAgain: info.go(["vpn"], "")
			}
		}
	}
}
