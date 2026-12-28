import Quickshell
import Quickshell.Io
import QtQuick

// Storage: how full each disk is, what takes up the space on the main one, and the apps by size,
// each with a way to uninstall it (in the installer, which shows how that goes).
SettingsPage {
	id: page
	property var disks: []
	property var parts: []
	property bool measuring: false
	property var apps: null
	property int listed: 12
	readonly property var main: disks.find(d => d.at === "/") ?? disks[0] ?? null
	readonly property real counted: parts.reduce((sum, p) => sum + p.size, 0)
	readonly property var colors: ["#8fabb8", "#b39ddb", "#f6a5c0", "#ffd58a", "#9fe0b8", "#8ec5ff", "#ffb38a", "#c5e1a5", "#d7b8f3", "#a7d8de"]
	// The parts, then the rest of what is used, biggest first
	readonly property var pieces: {
		const list = parts.filter(p => p.size > 0).slice().sort((a, b) => b.size - a.size);
		if (main && !measuring) list.push({ name: "System and other", icon: "gauge", size: Math.max(0, main.used - counted), path: "", note: "The system itself, and everything not listed above" });
		return list;
	}

	function look(): void {
		if (measure.running) return;
		parts = [];
		measuring = true;
		measure.go(["storage"], "");
		listing.go(["apps"], "");
	}
	SysCall {
		id: measure
		onAnswered: m => {
			if (m.t === "disks") page.disks = m.disks;
			else if (m.t === "part") page.parts = page.parts.concat([m.part]);
			else if (m.t === "done") page.measuring = false;
		}
		onExited: page.measuring = false
	}
	SysCall { id: listing; onAnswered: m => page.apps = m.apps ?? [] }
	property bool looked: false
	onShowingChanged: if (showing && !looked) { looked = true; look(); }

	// ---- drives plugged in (scripts/drives.py): open, eject
	property var plugged: []
	property string driveSay: ""
	readonly property string drivesPy: Quickshell.shellPath("scripts/drives.py")
	Process {
		running: page.showing
		command: ["python3", page.drivesPy, "watch"]
		stdout: SplitParser { onRead: line => { try { page.plugged = JSON.parse(line).drives ?? page.plugged; } catch (e) {} } }
	}
	Process {
		id: driveJob
		property var drive: null
		property string what: ""
		stdout: SplitParser {
			onRead: line => {
				let m;
				try { m = JSON.parse(line); } catch (e) { return; }
				if (!m.ok) { page.driveSay = m.error; return; }
				page.driveSay = driveJob.what === "eject" ? driveJob.drive.name + " can be removed now." : "";
				if (driveJob.what === "mount" && m.mount) Quickshell.execDetached([Quickshell.shellPath("scripts/files-plus"), "open", m.mount]);
			}
		}
	}
	function driveDo(what: string, d: var): void {
		if (driveJob.running) return;
		if (what === "open" && d.mount) { Quickshell.execDetached([Quickshell.shellPath("scripts/files-plus"), "open", d.mount]); return; }
		driveJob.drive = d;
		driveJob.what = what === "open" ? "mount" : what;
		driveJob.command = ["python3", page.drivesPy, driveJob.what, what === "eject" ? d.disk : d.device];
		page.driveSay = what === "eject" ? "Closing it…" : "Opening it…";
		driveJob.running = true;
	}

	SettingCard {
		title: "Drives"
		lit: page.flash === title
		side: PillButton { height: 34; text: "Drive Manager"; icon: "disk"; onClicked: Quickshell.execDetached(["qs", "-p", Quickshell.shellPath("DriveManager.qml")]) }
		about: page.plugged.length ? "USB sticks, disks and cards plugged in. Eject one before pulling it out, so nothing being saved is lost."
			: "No USB stick, disk or card is plugged in."
		Column {
			width: parent.width
			spacing: 6
			Repeater {
				model: page.plugged
				Rectangle {
					id: drow
					required property var modelData
					width: parent.width
					height: 52
					radius: 14
					color: Qt.alpha(Theme.text, 0.045)
					Icon { id: dicon; x: 14; anchors.verticalCenter: parent.verticalCenter; name: "disk"; size: 20 }
					Column {
						anchors { left: dicon.right; leftMargin: 12; right: dbuttons.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
						spacing: 2
						Text { width: parent.width; elide: Text.ElideRight; text: drow.modelData.name; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
						Text {
							width: parent.width
							elide: Text.ElideRight
							text: (drow.modelData.mount && drow.modelData.used ? Format.size(drow.modelData.used) + " used of " : "") + Format.size(drow.modelData.size)
								+ " · " + (drow.modelData.installer ? "install drive, read-only" : drow.modelData.fs + (drow.modelData.readOnly ? ", read-only" : ""))
								+ (drow.modelData.mount ? "" : " · not open")
							color: Theme.textDim
							font.pixelSize: 11
						}
					}
					Row {
						id: dbuttons
						anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
						spacing: 6
						PillButton { height: 32; text: "Open"; icon: "folder"; onClicked: page.driveDo("open", drow.modelData) }
						PillButton { height: 32; text: "Eject"; icon: "power"; onClicked: page.driveDo("eject", drow.modelData) }
					}
				}
			}
			Text {
				visible: page.driveSay !== ""
				width: parent.width
				wrapMode: Text.Wrap
				text: page.driveSay
				color: Theme.textDim
				font.pixelSize: 12
			}
		}
	}
	SettingCard {
		title: "Open drives when they're plugged in"
		lit: page.flash === title
		about: Settings.driveAuto ? "A drive is ready to use as soon as it's plugged in, with a notice to open or eject it." : "A notice asks first. Open a drive here or from the notice."
		side: Toggle { on: Settings.driveAuto; onToggled: on => Settings.set("driveAuto", on) }
		Row {
			visible: Settings.driveAuto
			spacing: 10
			Toggle { on: Settings.driveOpen; onToggled: on => Settings.set("driveOpen", on) }
			Text { anchors.verticalCenter: parent.verticalCenter; text: "And show its files in Files Plus"; color: Theme.textDim; font.pixelSize: 13 }
		}
	}

	SettingCard {
		title: "Disks"
		lit: page.flash === title
		about: page.disks.length ? "" : "Looking…"
		side: PillButton { text: "Look again"; icon: "restart"; enabled: !page.measuring; onClicked: page.look() }
		Column {
			width: parent.width
			spacing: 14
			Repeater {
				model: page.disks
				Column {
					required property var modelData
					width: parent.width
					spacing: 6
					Item {
						width: parent.width
						height: 20
						Text { text: modelData.at === "/" ? "This computer" : modelData.at.split("/").pop() || modelData.at; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
						Text { anchors.right: parent.right; text: `${Format.size(modelData.free)} free of ${Format.size(modelData.size)}`; color: Theme.textDim; font.pixelSize: 13 }
					}
					Rectangle {
						width: parent.width
						height: 10
						radius: 5
						color: Qt.alpha(Theme.text, 0.1)
						Rectangle {
							width: parent.width * modelData.used / Math.max(1, modelData.size)
							height: parent.height
							radius: 5
							color: modelData.free / modelData.size < 0.1 ? Theme.danger : Theme.slider
						}
					}
				}
			}
		}
	}

	SettingCard {
		title: "What takes up space"
		lit: page.flash === title
		visible: page.main !== null
		about: page.measuring ? "Measuring…" : `On this computer's disk: ${Format.size(page.main?.used ?? 0)} used.`
		Column {
			width: parent.width
			spacing: 10
			// All of it in one bar, a color each
			Row {
				width: parent.width
				height: 14
				clip: true
				Repeater {
					model: page.pieces
					Rectangle {
						required property var modelData
						required property int index
						width: parent.width * modelData.size / Math.max(1, page.main?.size ?? 1)
						height: 14
						color: page.colors[index % page.colors.length]
						Behavior on width { NumberAnimation { duration: Theme.ms(300) } }
					}
				}
			}
			Repeater {
				model: page.pieces
				Item {
					required property var modelData
					required property int index
					width: parent.width
					height: 46
					Rectangle { x: 2; anchors.verticalCenter: parent.verticalCenter; width: 10; height: 10; radius: 5; color: page.colors[index % page.colors.length] }
					Column {
						x: 24
						anchors.verticalCenter: parent.verticalCenter
						Text { text: modelData.name; color: Theme.text; font.pixelSize: 14 }
						Text { visible: text !== ""; text: modelData.note; color: Theme.textDim; font.pixelSize: 11 }
					}
					Row {
						anchors { right: parent.right; verticalCenter: parent.verticalCenter }
						spacing: 12
						Text { anchors.verticalCenter: parent.verticalCenter; text: Format.size(modelData.size); color: Theme.text; font.pixelSize: 13 }
						PillButton {
							visible: modelData.path !== ""
							height: 32
							text: "Open"
							onClicked: Quickshell.execDetached(["xdg-open", modelData.path])
						}
					}
				}
			}
		}
	}

	SettingCard {
		title: "Apps"
		lit: page.flash === title
		about: page.apps === null ? "Looking…" : "Biggest first. Uninstalling opens it in the installer."
		Column {
			width: parent.width
			Repeater {
				model: (page.apps ?? []).slice(0, page.listed)
				Item {
					required property var modelData
					width: parent.width
					height: 50
					readonly property string art: Apps.iconOf(modelData.id)
					Image {
						id: art
						anchors.verticalCenter: parent.verticalCenter
						width: 30
						height: 30
						sourceSize: Qt.size(60, 60)
						source: parent.art
						visible: status === Image.Ready
					}
					Rectangle {
						visible: !art.visible
						anchors.verticalCenter: parent.verticalCenter
						width: 30
						height: 30
						radius: 9
						color: Qt.alpha(Theme.text, 0.12)
						Text { anchors.centerIn: parent; text: modelData.name.charAt(0).toUpperCase(); color: Theme.text; font.pixelSize: 14 }
					}
					Column {
						x: 44
						anchors.verticalCenter: parent.verticalCenter
						Text { text: modelData.name; color: Theme.text; font.pixelSize: 14 }
						Text { text: modelData.via === "Flathub" ? "From Flathub" : "System app"; color: Theme.textDim; font.pixelSize: 11 }
					}
					Row {
						anchors { right: parent.right; verticalCenter: parent.verticalCenter }
						spacing: 12
						Text { anchors.verticalCenter: parent.verticalCenter; text: modelData.size ? Format.size(modelData.size) : ""; color: Theme.text; font.pixelSize: 13 }
						PillButton {
							height: 32
							text: "Uninstall"
							tone: Theme.danger
							onClicked: Quickshell.execDetached({ command: ["qs", "-p", Quickshell.shellPath("Store.qml")], environment: { AWL_SHOW: modelData.package } })
						}
					}
				}
			}
			PillButton {
				visible: (page.apps ?? []).length > page.listed
				text: `Show all ${page.apps?.length ?? 0}`
				onClicked: page.listed = 1000
			}
		}
	}
}
