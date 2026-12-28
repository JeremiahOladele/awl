import Quickshell
import QtQuick

// Printers: the printing system (CUPS) installed and running, your printers, the default one, a
// test page, what's printing (and stopping it), printers found on the network to add, and adding
// one by its address. Adding and removing a printer is done in the terminal, which asks for your
// password; choosing the default and stopping your own print jobs aren't.
SettingsPage {
	id: page
	property var got: null
	property string problem: ""
	property string said: ""
	property string sure: ""
	SysCall { id: info; onAnswered: m => page.got = m }
	SysCall {
		id: act
		property string done: ""
		onAnswered: m => { page.problem = m.ok ? "" : m.error; page.said = m.ok ? act.done : ""; info.go(["printers"], ""); }
	}
	function go(args: var, done: string): void { if (!act.running) { act.done = done; act.go(args, ""); } }
	onShowingChanged: if (showing) info.go(["printers"], "")
	Timer { interval: 5000; repeat: true; running: page.showing && !act.running && !info.running; onTriggered: info.go(["printers"], "") }
	Timer { id: unsure; interval: 4000; onTriggered: page.sure = "" }
	readonly property bool ready: got?.installed === true && got?.running === true
	function terminal(command: string): void {
		Quickshell.execDetached({ command: ["qs", "-p", Quickshell.shellPath("Terminal.qml")], environment: { AWL_RUN: command } });
	}
	function addCommand(name: string, uri: string): string {
		const safe = name.replace(/[^A-Za-z0-9_-]/g, "_").slice(0, 60) || "Printer";
		return `sudo lpadmin -p ${safe} -E -v '${uri.replace(/'/g, "")}' -m everywhere && echo "Added ${safe}."`;
	}

	SettingCard {
		title: "Printers"
		lit: page.flash === title
		about: !page.got ? "Looking…" : !page.got.installed ? "Printing needs CUPS, the printing system, which isn't installed yet."
			: !page.got.running ? "The printing system is installed but not running."
			: page.got.printers.length ? "" : "No printer added yet. Printers on your network show below; a USB printer shows once it's plugged in."
		help: "Most printers made since 2013 need no driver: they're found on the network and just work. Apps' print windows also show printers on the network that haven't been added."
		Column {
			width: parent.width
			spacing: 8
			InstallHint {
				visible: page.got !== null && !page.got.installed
				about: "Installs CUPS and starts it:"
				command: "sudo pacman -S --needed cups cups-filters ghostscript && sudo systemctl enable --now cups.socket"
				onCheckAgain: info.go(["printers"], "")
			}
			InstallHint {
				visible: page.got?.installed === true && !page.got.running
				about: "Starts it, and from now on with the computer:"
				action: "Start"
				icon: "power"
				command: "sudo systemctl enable --now cups.socket"
				onCheckAgain: info.go(["printers"], "")
			}
			Repeater {
				model: page.ready ? page.got.printers : []
				Rectangle {
					id: row
					required property var modelData
					width: parent.width
					height: 52
					radius: 14
					color: Qt.alpha(Theme.text, row.modelData.default ? 0.1 : 0.045)
					Icon { id: mark; x: 14; anchors.verticalCenter: parent.verticalCenter; name: "file"; size: 18 }
					Column {
						anchors { left: mark.right; leftMargin: 12; right: buttons.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
						spacing: 2
						Text { width: parent.width; elide: Text.ElideRight; text: row.modelData.name.replace(/_/g, " "); color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
						Text {
							text: (row.modelData.default ? "Default · " : "") + ({ idle: "Ready", printing: "Printing", off: "Switched off in CUPS" }[row.modelData.state] ?? row.modelData.state)
							color: Theme.textDim
							font.pixelSize: 11
						}
					}
					Row {
						id: buttons
						anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
						spacing: 6
						PillButton { visible: !row.modelData.default; height: 32; text: "Make default"; onClicked: page.go(["printer-default", row.modelData.name], row.modelData.name.replace(/_/g, " ") + " is your default printer.") }
						PillButton { height: 32; text: "Test page"; onClicked: page.go(["printer-test", row.modelData.name], "A test page is on its way to " + row.modelData.name.replace(/_/g, " ") + ".") }
						PillButton {
							height: 32
							text: page.sure === row.modelData.name ? "Sure? Click again" : ""
							icon: page.sure === row.modelData.name ? "check" : "trash"
							tone: page.sure === row.modelData.name ? Theme.danger : Theme.text
							onClicked: {
								if (page.sure !== row.modelData.name) { page.sure = row.modelData.name; unsure.restart(); return; }
								page.sure = "";
								page.terminal(`sudo lpadmin -x ${row.modelData.name} && echo "Removed ${row.modelData.name}."`);
							}
						}
					}
				}
			}
			Text {
				visible: page.problem !== "" || page.said !== ""
				width: parent.width
				wrapMode: Text.Wrap
				text: page.problem || page.said
				color: page.problem ? Theme.warning : Theme.textDim
				font.pixelSize: 12
			}
		}
	}
	SettingCard {
		visible: page.ready && page.got.jobs.length > 0
		title: "Printing now"
		lit: page.flash === title
		about: "What's waiting to print. Stop one that's stuck."
		Column {
			width: parent.width
			spacing: 6
			Repeater {
				model: page.ready ? page.got.jobs : []
				Item {
					required property var modelData
					width: parent.width
					height: 36
					Text { anchors.verticalCenter: parent.verticalCenter; text: "Job " + modelData.id.split("-").pop() + " · " + modelData.printer.replace(/_/g, " ") + " · " + modelData.user; color: Theme.text; font.pixelSize: 13 }
					PillButton { anchors { right: parent.right; verticalCenter: parent.verticalCenter } height: 30; text: "Stop"; onClicked: page.go(["printer-cancel", modelData.id], "Stopped.") }
				}
			}
		}
	}
	SettingCard {
		visible: page.ready
		title: "Add a printer"
		lit: page.flash === title
		about: page.got?.nearby?.length ? "Found on your network:" : "None found on your network. Is the printer on, and on the same Wi-Fi? You can also add one by its address."
		Column {
			width: parent.width
			spacing: 8
			Repeater {
				model: page.ready ? page.got.nearby : []
				Rectangle {
					required property var modelData
					width: parent.width
					height: 46
					radius: 14
					color: Qt.alpha(Theme.text, 0.045)
					Text { x: 14; anchors.verticalCenter: parent.verticalCenter; text: modelData.name.replace(/_/g, " "); color: Theme.text; font.pixelSize: 13 }
					PillButton {
						anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
						height: 32
						text: "Add"
						icon: "plus"
						onClicked: page.terminal(page.addCommand(modelData.name, modelData.uri))
					}
				}
			}
			Row {
				spacing: 8
				Field { id: address; width: Math.min(460, parent.parent.width - addByAddress.width - 8); height: 38; hint: "Its address, like ipp://192.168.1.20/ipp/print"; onAccepted: addByAddress.clicked() }
				PillButton {
					id: addByAddress
					height: 38
					text: "Add"
					enabled: /^(ipps?|https?|socket|lpd):\/\/\S+$/.test(address.text.trim())
					onClicked: page.terminal(page.addCommand("Printer_" + (address.text.match(/\/\/([^/:]+)/)?.[1] ?? "new"), address.text.trim()))
				}
			}
		}
	}
	SettingCard {
		visible: page.got?.installed === true
		title: "Printers found by name"
		about: "So printers on the network can be reached by their names (printer.local), the computer needs to look those names up. This adds that to its settings."
		InstallHint {
			about: "Once:"
			action: "Turn on"
			icon: "check"
			command: "sudo sed -i 's/^hosts: mymachines /hosts: mymachines mdns_minimal [NOTFOUND=return] /' /etc/nsswitch.conf && grep '^hosts' /etc/nsswitch.conf"
		}
	}
}
