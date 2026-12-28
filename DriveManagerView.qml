import Quickshell
import Quickshell.Io
import QtQuick

// Drive Manager: the drives plugged in (USB sticks, disks, cards), and what can be done with each:
// open or eject it, erase it (with a new name and format), write a boot image onto it (a Linux
// installer .iso), or make it a key drive. scripts/drivetool.py does that, only ever on drives that
// were plugged in. Every disk, the computer's own too, also shows its parts and free space
// (scripts/partitions.py): remove, make, format, grow or shrink parts, and add free space to
// CachyOS. What CachyOS runs from and what starts the computer can't be removed or changed.
AwlWindow {
	id: root
	canSplit: true
	title: "Drive Manager"

	property var plugged: []     // drives.py's list: one entry per part
	property string chosen: ""   // the disk shown
	property var keyList: []
	property string sure: ""     // the action clicked once: "erase", "write", "forget"
	property string problem: ""
	property string said: ""
	Timer { id: unsure; interval: 5000; onTriggered: root.sure = "" }

	// The disks, each with its parts
	readonly property var disks: {
		const out = [];
		for (const p of plugged) {
			let d = out.find(x => x.disk === p.disk);
			if (!d) { d = { disk: p.disk, model: p.model, kind: p.kind, parts: [], size: 0 }; out.push(d); }
			d.parts.push(p);
			d.size += p.size;
		}
		for (const d of out) {
			d.name = d.parts.length === 1 ? d.parts[0].name : d.model || d.parts[0].name;
			d.installer = d.parts.some(p => p.installer);
		}
		return out;
	}
	// the computer's own disks (partitions.py), shown when picked, or when nothing is plugged in
	property var layoutDisks: []
	property var fsInfo: ({})
	property string ownChosen: ""
	readonly property var ownDisks: layoutDisks.filter(d => !d.removable)
	readonly property string ownShown: ownChosen || (disks.length === 0 && ownDisks.length ? ownDisks[0].disk : "")
	readonly property var disk: ownChosen ? null : disks.find(d => d.disk === chosen) ?? disks[0] ?? null
	readonly property var mapDisk: layoutDisks.find(d => d.disk === (root.disk ? root.disk.disk : root.ownShown)) ?? null
	property string pick: ""     // the part (its device) or free space ("free:" start) picked on the map
	property string editing: ""  // "new", "format", "resize" for the one picked
	readonly property var picked: mapDisk ? mapDisk.map.find(e => spot(e) === pick) ?? null : null
	function spot(e: var): string { return e.kind === "free" ? "free:" + e.start : e.device; }
	onMapDiskChanged: if (!picked) { pick = ""; editing = ""; }
	Process {
		id: partLook
		function look(): void { if (!running) running = true; }
		running: true
		command: ["python3", Quickshell.shellPath("scripts/partitions.py"), "layout"]
		stdout: StdioCollector { onStreamFinished: { try { const m = JSON.parse(text); root.layoutDisks = m.disks ?? []; root.fsInfo = m.fs ?? {}; } catch (e) {} } }
	}
	function roleWords(e: var): string {
		if (e.kind === "free") return "Free space";
		return ({ system: "CachyOS runs from it", boot: "The computer starts from it" + (e.boots.length ? " (" + e.boots.join(", ") + ")" : ""),
			windows: "Windows", "windows-boot": "Starts Windows", "windows-reserved": "Windows' reserved space", "windows-recovery": "Windows' recovery tools",
			swap: "Swap" })[e.role] ?? (e.mounts.length ? "Open at " + e.mounts[0] : "Files");
	}
	function roleColor(e: var): color {
		if (e.kind === "free") return "transparent";
		return ({ system: Theme.slider, boot: Theme.warning, swap: Theme.textDim, windows: "#4f8fd8", "windows-boot": "#4f8fd8", "windows-reserved": "#4f8fd8", "windows-recovery": "#4f8fd8" })[e.role] ?? "#8a7fd0";
	}
	function partName(e: var): string {
		if (e.kind === "free") return "Free space";
		return e.label || e.name || ({ system: "CachyOS", boot: "Boot", windows: "Windows", "windows-boot": "Windows boot", "windows-reserved": "Windows reserved",
			"windows-recovery": "Windows recovery", swap: "Swap" })[e.role] || e.device.split("/").pop();
	}
	readonly property var part: disk ? (disk.parts.find(p => p.mount) ?? disk.parts[0]) : null
	readonly property var key: part ? keyList.find(k => k.uuid === part.uuid) ?? null : null
	// vaults (Files Plus) that open with this key drive: erasing it or forgetting it leaves them only their recovery codes
	property var vaultList: []
	readonly property var keyVaults: key ? vaultList.filter(v => v.how === "key" && v.key === key.id).map(v => v.name) : []
	readonly property string vaultWarning: keyVaults.length ? `It's the key of ${keyVaults.length === 1 ? "the vault" : "the vaults"} ${keyVaults.join(", ")}: after this, ${keyVaults.length === 1 ? "it opens" : "they open"} only with ${keyVaults.length === 1 ? "its recovery code" : "their recovery codes"}.` : ""
	Process {
		id: vaultLook
		command: ["python3", Quickshell.shellPath("scripts/vault.py"), "list"]
		stdout: StdioCollector { onStreamFinished: { try { root.vaultList = JSON.parse(text).vaults ?? []; } catch (e) {} } }
	}
	onDiskChanged: { sure = ""; problem = ""; if (!job.running) said = ""; if (disk) nameField.text = disk.parts[0].label || ""; }

	function size(n: real): string { return n >= 1e12 ? (n / 1e12).toFixed(1) + " TB" : n >= 1e9 ? (n >= 1e10 ? Math.round(n / 1e9) : (n / 1e9).toFixed(1)) + " GB" : Math.round(n / 1e6) + " MB"; }
	function ask(what: string): bool { // destructive steps take two clicks
		if (sure === what) { sure = ""; return true; }
		sure = what;
		unsure.restart();
		return false;
	}

	Process {
		running: true
		command: ["python3", Quickshell.shellPath("scripts/drives.py"), "watch"]
		stdout: SplitParser { onRead: line => { try { root.plugged = JSON.parse(line).drives ?? root.plugged; keys.look(); partLook.look(); } catch (e) {} } }
	}
	Process {
		id: keys
		function look(): void { if (!running) running = true; }
		command: ["python3", Quickshell.shellPath("scripts/drivetool.py"), "key-list"]
		stdout: StdioCollector { onStreamFinished: { try { root.keyList = JSON.parse(text).keys ?? []; } catch (e) {} if (!vaultLook.running) vaultLook.running = true; } }
	}

	// ---- one job at a time: mounting, ejecting, erasing, writing, keys
	property string doing: ""    // what the job is, in words
	property real progress: -1   // 0..1 while writing or checking; -1 when it can't be told
	property string phase: ""
	function run(what, args, script) { // untyped: script may be left out (drivetool.py)
		if (job.running) return;
		problem = ""; said = ""; progress = -1; phase = ""; doing = what;
		job.command = ["python3", Quickshell.shellPath("scripts/" + (script || "drivetool.py"))].concat(args);
		job.running = true;
	}
	Process {
		id: job
		stdout: SplitParser {
			onRead: line => {
				let m;
				try { m = JSON.parse(line); } catch (e) { return; }
				if (m.phase) { root.phase = m.phase; root.progress = m.total ? m.done / m.total : -1; return; }
				if (m.ok === false) { root.problem = m.error; return; }
				if (m.ok) {
					root.said = root.doing === "erase" ? `Erased. It's now “${m.name}”, ${m.fs}, empty and ready.`
						: root.doing === "write" ? "Written" + (m.checked ? " and checked" : "") + ". It's a boot drive now: start the computer from it to install."
						: root.doing === "key" ? "It's a key drive now. Keep it safe: whoever has it has the key."
						: root.doing === "forget" ? "It's no longer a key."
						: root.doing === "eject" ? "It can be pulled out now."
						: root.doing === "part-delete" ? "Removed. Its space is free now."
						: root.doing === "part-new" ? "Made, and formatted."
						: root.doing === "part-format" ? "Formatted. It's empty now."
						: root.doing === "part-resize" ? "Done: it's the new size."
						: root.doing === "part-join" ? `Added: CachyOS has ${root.size(m.added || 0)} more space.` : "";
						if (root.doing.startsWith("part-")) { root.pick = ""; root.editing = ""; }
					if (root.doing === "mount" && m.mount) Quickshell.execDetached([Quickshell.shellPath("scripts/files-plus"), "open", m.mount]);
				}
			}
		}
		onExited: { root.doing = ""; root.phase = ""; keys.look(); partLook.look(); }
	}
	readonly property string phaseWords: ({ closing: "Closing it…", clearing: "Clearing it…", erasing: "Erasing everything on it. A big drive takes a while…",
		formatting: "Formatting…", asking: "Asking for your password…", writing: "Writing", finishing: "Finishing: the last of it is being saved onto the drive…",
		checking: "Checking what was written", deleting: "Removing it…", making: "Making the part…", growing: "Growing it…",
		shrinking: "Shrinking it: what's in it is moved together first, which can take a while…" })[phase] ?? (job.running ? "Working…" : "")

	// ---- picking an image to write
	property string image: ""
	property real imageSize: 0
	property string pickFile: ""
	function pickImage(): void {
		pickFile = (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/awl-drives-pick-" + Date.now() + ".json";
		picker.environment = { AWL_PICK: JSON.stringify({ mode: "open", title: "Pick a boot image (.iso)", app: "Drive Manager",
			folder: Quickshell.env("HOME") + "/Downloads", out: pickFile, filters: [], multiple: false }) };
		picker.running = true;
	}
	Process { id: picker; command: ["qs", "-p", Quickshell.shellPath("FilePicker.qml")]; onExited: picked.reload() }
	FileView {
		id: picked
		path: root.pickFile
		printErrors: false
		onLoaded: {
			let a; try { a = JSON.parse(text()); } catch (e) { return; }
			if (a.response === 0 && a.paths?.length) { root.image = decodeURIComponent(a.paths[0]).replace(/^file:\/\//, ""); sizer.running = true; }
		}
	}
	Process {
		id: sizer
		command: ["stat", "-c", "%s", root.image]
		stdout: StdioCollector { onStreamFinished: root.imageSize = parseFloat(text) || 0 }
	}

	// ------------------------------------------------------------------------------ the drives
	Item {
		anchors { fill: parent; topMargin: 4 }
		Column {
			id: side
			width: 250
			anchors { left: parent.left; leftMargin: 14; top: parent.top; topMargin: 6 }
			spacing: 6
			Text { x: 8; text: "DRIVES"; color: Theme.textDim; font { pixelSize: 11; weight: Font.DemiBold; letterSpacing: 0.8 } }
			Repeater {
				model: root.disks
				Rectangle {
					id: entry
					required property var modelData
					readonly property bool current: root.disk?.disk === modelData.disk
					width: side.width
					height: 58
					radius: 14
					color: Qt.alpha(Theme.text, current ? 0.13 : entryHit.containsMouse ? 0.07 : 0.035)
					Icon { id: eIcon; x: 12; anchors.verticalCenter: parent.verticalCenter; name: "disk"; size: 20 }
					Column {
						anchors { left: eIcon.right; leftMargin: 11; right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
						spacing: 2
						Text { width: parent.width; elide: Text.ElideRight; text: entry.modelData.name; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
						Text {
							width: parent.width
							elide: Text.ElideRight
							text: root.size(entry.modelData.size) + " · " + (entry.modelData.installer ? "boot drive" : entry.modelData.kind === "card" ? "card" : entry.modelData.kind === "usb" ? "USB" : "disk")
								+ (root.keyList.some(k => entry.modelData.parts.some(p => p.uuid && p.uuid === k.uuid)) ? " · key" : "")
							color: Theme.textDim
							font.pixelSize: 11
						}
					}
					MouseArea { id: entryHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { root.ownChosen = ""; root.chosen = entry.modelData.disk; } }
				}
			}
			Text {
				visible: root.disks.length === 0
				width: side.width
				wrapMode: Text.Wrap
				leftPadding: 8
				text: "Plug in a USB stick, an external disk or a card."
				color: Theme.textDim
				font.pixelSize: 13
			}
			Text { visible: root.ownDisks.length > 0; x: 8; topPadding: 10; text: "THIS COMPUTER"; color: Theme.textDim; font { pixelSize: 11; weight: Font.DemiBold; letterSpacing: 0.8 } }
			Repeater {
				model: root.ownDisks
				Rectangle {
					id: own
					required property var modelData
					readonly property bool current: root.disk === null && root.ownShown === modelData.disk
					width: side.width
					height: 58
					radius: 14
					color: Qt.alpha(Theme.text, current ? 0.13 : ownHit.containsMouse ? 0.07 : 0.035)
					Icon { id: oIcon; x: 12; anchors.verticalCenter: parent.verticalCenter; name: "disk"; size: 20 }
					Column {
						anchors { left: oIcon.right; leftMargin: 11; right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
						spacing: 2
						Text { width: parent.width; elide: Text.ElideRight; text: own.modelData.model || own.modelData.disk; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
						Text { width: parent.width; elide: Text.ElideRight; text: root.size(own.modelData.size) + (own.modelData.system ? " · CachyOS runs from it" : " · inside"); color: Theme.textDim; font.pixelSize: 11 }
					}
					MouseArea { id: ownHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.ownChosen = own.modelData.disk }
				}
			}
		}

		// ------------------------------------------------------------------------------ the one chosen
		Flickable {
			id: pane
			visible: root.disk !== null || root.ownShown !== ""
			anchors { left: side.right; leftMargin: 14; right: parent.right; rightMargin: 14; top: parent.top; bottom: parent.bottom }
			contentHeight: cards.height + 30
			clip: true
			boundsBehavior: Flickable.StopAtBounds
			Column {
				id: cards
				width: pane.width
				spacing: 12
				topPadding: 6

				// What it is, and what's on it
				SettingCard {
					visible: root.disk !== null
					title: root.disk?.name ?? ""
					about: root.disk ? [root.disk.model, root.size(root.disk.size), root.disk.installer ? "a boot drive (an installer): its files can be looked at, not changed" : ""].filter(x => x).join(" · ") : ""
					side: Row {
						spacing: 6
						PillButton { height: 34; text: "Open"; icon: "folder"; enabled: !job.running && root.part !== null
							onClicked: root.part.mount ? Quickshell.execDetached([Quickshell.shellPath("scripts/files-plus"), "open", root.part.mount]) : root.run("mount", ["mount", root.part.device], "drives.py") }
						PillButton { height: 34; text: "Eject"; icon: "power"; enabled: !job.running; onClicked: root.run("eject", ["eject", root.disk.disk], "drives.py") }
					}
					Column {
						width: parent.width
						spacing: 8
						Repeater {
							model: root.disk?.parts ?? []
							Column {
								required property var modelData
								width: parent.width
								spacing: 4
								Row {
									spacing: 8
									Text { text: modelData.name; color: Theme.text; font.pixelSize: 13 }
									Text { text: (modelData.fs || "not formatted") + (modelData.readOnly ? " · read-only" : "") + (modelData.mount ? "" : " · not open"); color: Theme.textDim; font.pixelSize: 12 }
								}
								Rectangle { // how full it is
									visible: modelData.mount !== "" && modelData.size > 0
									width: parent.width
									height: 8
									radius: 4
									color: Qt.alpha(Theme.text, 0.1)
									Rectangle { width: parent.width * Math.min(1, modelData.used / modelData.size); height: parent.height; radius: 4; color: Theme.slider }
								}
								Text {
									visible: modelData.mount !== ""
									text: root.size(modelData.used) + " used · " + root.size(Math.max(0, modelData.size - modelData.used)) + " free"
									color: Theme.textDim
									font.pixelSize: 11
								}
							}
						}
					}
				}

				// What's happening
				Rectangle {
					visible: job.running || root.problem !== "" || root.said !== ""
					width: parent.width
					height: busyCol.height + 28
					radius: 16
					color: root.problem ? Qt.alpha(Theme.warning, 0.14) : Qt.alpha(Theme.slider, 0.14)
					Column {
						id: busyCol
						x: 18
						y: 14
						width: parent.width - 36
						spacing: 8
						Text {
							width: parent.width
							wrapMode: Text.Wrap
							text: job.running ? root.phaseWords + (root.progress >= 0 ? `  ${Math.round(root.progress * 100)}%` : "") : root.problem || root.said
							color: Theme.text
							font.pixelSize: 13
						}
						Rectangle {
							visible: job.running
							width: parent.width
							height: 6
							radius: 3
							color: Qt.alpha(Theme.text, 0.1)
							Rectangle {
								id: bar
								height: parent.height
								radius: 3
								color: Theme.slider
								width: root.progress >= 0 ? parent.width * root.progress : parent.width * 0.3
								Binding on x { value: 0; when: root.progress >= 0 }
								SequentialAnimation on x { // no telling how far: a sweep
									running: job.running && root.progress < 0
									loops: Animation.Infinite
									NumberAnimation { from: 0; to: busyCol.width * 0.7; duration: 1100; easing.type: Easing.InOutSine }
									NumberAnimation { from: busyCol.width * 0.7; to: 0; duration: 1100; easing.type: Easing.InOutSine }
								}
							}
						}
					}
				}

				PartsCard { view: root }

				// Erase
				SettingCard {
					visible: root.disk !== null
					title: "Erase it"
					about: "Everything on it goes, and it starts again empty, with the name and format you pick."
					Column {
						width: parent.width
						spacing: 10
						Row {
							spacing: 10
							Text { anchors.verticalCenter: parent.verticalCenter; text: "Name"; color: Theme.textDim; font.pixelSize: 13; width: 60 }
							Field { id: nameField; width: 260; height: 38; hint: "USB" }
						}
						Row {
							spacing: 10
							Text { anchors.verticalCenter: parent.verticalCenter; text: "Format"; color: Theme.textDim; font.pixelSize: 13; width: 60 }
							Repeater {
								model: [["exfat", "exFAT"], ["vfat", "FAT32"], ["ext4", "ext4"], ["ntfs", "NTFS"]]
								PillButton {
									required property var modelData
									height: 32
									text: modelData[1]
									strong: root.format === modelData[0]
									onClicked: root.format = modelData[0]
								}
							}
						}
						Text {
							x: 70
							width: parent.width - 70
							wrapMode: Text.Wrap
							text: ({ exfat: "Works on Windows, Mac, Linux, phones and TVs. Big files are fine. The best pick for a stick.",
								vfat: "Works on almost anything, older devices and car stereos too. No file can be over 4 GB.",
								ext4: "For Linux only: Windows and Macs can't read it.",
								ntfs: "For Windows; Macs can only read it. Needs ntfs-3g installed." })[root.format]
							color: Theme.textDim
							font.pixelSize: 12
						}
						Row {
							x: 70
							spacing: 10
							Toggle { id: thorough }
							Text { anchors.verticalCenter: parent.verticalCenter; text: "Erase thoroughly: every part is written over, so nothing can be brought back. Slow."; color: Theme.textDim; font.pixelSize: 12 }
						}
						Text {
							visible: root.vaultWarning !== ""
							x: 70
							width: parent.width - 70
							wrapMode: Text.Wrap
							text: root.vaultWarning
							color: Theme.warning
							font.pixelSize: 12
						}
						Row {
							x: 70
							spacing: 10
							PillButton {
								height: 38
								text: root.sure === "erase" ? `Sure? Everything on ${root.disk?.name} goes` : "Erase"
								icon: "trash"
								tone: Theme.danger
								strong: root.sure === "erase"
								enabled: !job.running
								onClicked: if (root.ask("erase")) root.run("erase", ["erase", root.disk.disk, root.format, nameField.text.trim() || "USB"].concat(thorough.on ? ["thorough"] : []))
							}
						}
					}
				}

				// A boot drive
				SettingCard {
					visible: root.disk !== null
					title: "Make it a boot drive"
					about: "Write an installer onto it, to start a computer from it and install a system: a Linux .iso you downloaded. Everything on the drive is replaced."
					help: "Most Linux systems come as an .iso file made for this (CachyOS, Arch, Ubuntu, Fedora…). Windows' own .iso needs Microsoft's tool or Rufus on Windows instead: written like this it won't start."
					Column {
						width: parent.width
						spacing: 10
						Row {
							spacing: 10
							PillButton { height: 36; text: root.image ? "Another image" : "Pick an image"; icon: "folder"; enabled: !job.running; onClicked: root.pickImage() }
							Text {
								visible: root.image !== ""
								anchors.verticalCenter: parent.verticalCenter
								text: root.image.split("/").pop() + (root.imageSize ? "  ·  " + root.size(root.imageSize) : "")
								color: Theme.text
								font.pixelSize: 13
							}
						}
						Text {
							visible: root.image !== "" && root.disk && root.imageSize > root.disk.size
							text: "It doesn't fit on this drive."
							color: Theme.warning
							font.pixelSize: 12
						}
						PillButton {
							visible: root.image !== ""
							height: 38
							text: root.sure === "write" ? `Sure? Everything on ${root.disk?.name} is replaced` : "Write it"
							icon: "download"
							tone: Theme.danger
							strong: root.sure === "write"
							enabled: !job.running && !(root.disk && root.imageSize > root.disk.size)
							onClicked: if (root.ask("write")) root.run("write", ["write", root.disk.disk, root.image])
						}
						Text {
							visible: root.image !== ""
							width: parent.width
							wrapMode: Text.Wrap
							text: "It asks for your password once. After writing, it reads the drive back to check every part came out right."
							color: Theme.textDim
							font.pixelSize: 12
						}
					}
				}

				// A key
				SettingCard {
					visible: root.disk !== null
					title: root.key ? "It's a key drive: " + root.key.name : "Make it a key drive"
					about: root.key ? "Plugged in, it can stand in for your password where you've allowed it." + (Settings.lockKey ? " Unlocking the lock screen is allowed." : "")
						: "A key drive is a USB stick that can stand in for your password, like a house key: plug it in and awl knows it's you. The drive stays usable for files as before."
					help: "A secret is saved in a hidden file on the drive, and this computer keeps a fingerprint of it. Anyone who copies every file from the drive could copy the key too, so it's weaker than a password or a hardware security key like a YubiKey. Keep it somewhere safe."
					Column {
						width: parent.width
						spacing: 10
						Row {
							visible: !root.key
							spacing: 10
							Field { id: keyName; width: 220; height: 38; hint: "Its name, like Blue stick" }
							PillButton {
								height: 38
								text: "Make it a key"
								icon: "lock"
								enabled: !job.running && root.part !== null && root.part.mount !== "" && !root.part.readOnly
								onClicked: root.run("key", ["key-make", root.part.device, keyName.text.trim() || root.disk.name])
							}
						}
						Text {
							visible: !root.key && root.part !== null && (root.part.mount === "" || root.part.readOnly)
							text: root.part?.readOnly ? "Nothing can be saved on this drive, so it can't be a key." : "Open the drive first."
							color: Theme.textDim
							font.pixelSize: 12
						}
						Row {
							spacing: 10
							Toggle { on: Settings.lockKey; onToggled: on => Settings.set("lockKey", on) }
							Text { anchors.verticalCenter: parent.verticalCenter; text: "A key drive plugged in unlocks the lock screen"; color: Theme.text; font.pixelSize: 13 }
						}
						PillButton {
							visible: root.key !== null
							height: 34
							text: root.sure === "forget" ? (root.keyVaults.length ? "Sure? Its vaults then need their recovery codes" : "Sure? Click again") : "It's not a key any more"
							tone: root.sure === "forget" ? Theme.danger : Theme.text
							enabled: !job.running
							onClicked: if (root.ask("forget")) root.run("forget", ["key-forget", root.key.id])
						}
					}
				}
			}
		}
	}
	property string format: "exfat"
}
