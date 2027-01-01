import Quickshell
import Quickshell.Io
import Quickshell.Services.Pam
import QtQuick

// About this PC: its name (which can be changed), what is inside it, and what it runs. At the end,
// "Reset awl": its settings back to default (scripts/reset.py), after your password, your finger and
// a code from an authenticator app on your phone.
SettingsPage {
	id: page
	property var got: null
	property bool renaming: false
	property string problem: ""
	readonly property string specs: !got ? "" : [
		"Name: " + got.name, "Model: " + got.model, "Processor: " + got.cpu, "Memory: " + Format.size(got.memory),
		"Graphics: " + got.gpus.join(", "), "System: " + got.os, "Kernel: " + got.kernel,
		"Hyprland: " + got.hyprland, got.quickshell
	].join("\n")

	function uptime(seconds: int): string {
		const d = Math.floor(seconds / 86400), h = Math.floor(seconds % 86400 / 3600), m = Math.floor(seconds % 3600 / 60);
		return [d ? d + (d === 1 ? " day" : " days") : "", h ? h + (h === 1 ? " hour" : " hours") : "", !d && m ? m + " min" : ""].filter(t => t).join(", ") || "Just now";
	}
	SysCall { id: info; onAnswered: m => page.got = m }
	SysCall {
		id: act
		onAnswered: m => {
			if (m.ok) page.renaming = false;
			else page.problem = m.error;
			info.go(["about"], "");
		}
	}
	onShowingChanged: if (showing) { info.go(["about"], ""); if (!fw) fwInfo.go(["firmware"], ""); resetLook(); upStatus.running = true; }

	// ---- firmware: fwupd, with updates from the LVFS (where makers like HP, Dell and Lenovo publish them)
	property var fw: null
	property bool fwChecking: false
	property string fwProblem: ""
	property var fwOpen: ({})  // updates showing their notes
	property bool fwAll: false // the whole list of parts
	SysCall { id: fwInfo; onAnswered: m => { page.fw = m; page.fwChecking = false; } }
	SysCall {
		id: fwRefresh
		onAnswered: m => { page.fwProblem = m.ok ? "" : m.error; fwInfo.go(["firmware"], ""); }
	}
	function fwCheck(): void { fwChecking = true; fwProblem = ""; fwRefresh.go(["firmware-refresh"], ""); }
	function fwUpdate(u: var): void {
		Quickshell.execDetached({ command: ["qs", "-p", Quickshell.shellPath("Terminal.qml")], environment: { AWL_RUN: "fwupdmgr update " + u.id } });
	}
	function biosDate(d: string): string { // 06/13/2026 → 13 June 2026
		const m = /^(\d+)\/(\d+)\/(\d+)$/.exec(d || "");
		return m ? new Date(+m[3], +m[1] - 1, +m[2]).toLocaleDateString(Qt.locale(), "d MMMM yyyy") : d;
	}

	SettingCard {
		title: "This PC"
		lit: page.flash === title
		about: page.got?.model ?? "Looking…"
		side: PillButton {
			visible: !page.renaming
			text: "Rename"
			icon: "edit"
			onClicked: { page.renaming = true; page.problem = ""; newName.text = page.got?.name ?? ""; Qt.callLater(() => newName.take()); }
		}
		Column {
			width: parent.width
			spacing: 10
			Text { visible: !page.renaming; text: page.got?.name ?? ""; color: Theme.text; font { pixelSize: 26; weight: Font.DemiBold } }
			Row {
				visible: page.renaming
				spacing: 8
				Field { id: newName; width: 260; hint: "Name of this PC"; onAccepted: act.go(["rename", text.trim()], "") }
				PillButton { text: act.running ? "Saving…" : "Save"; strong: true; enabled: !act.running && newName.text.trim() !== ""; onClicked: act.go(["rename", newName.text.trim()], "") }
				PillButton { text: "Cancel"; onClicked: page.renaming = false }
			}
			Text {
				visible: page.renaming || page.problem !== ""
				width: parent.width
				wrapMode: Text.Wrap
				text: page.problem || "Others see this name on the network. Letters, numbers and dashes. You may be asked for permission."
				color: page.problem ? Theme.warning : Theme.textDim
				font.pixelSize: 12
			}
		}
	}

	SettingCard {
		title: "Inside"
		lit: page.flash === title
		visible: page.got !== null
		side: PillButton { text: copied.running ? "Copied" : "Copy all"; icon: copied.running ? "check" : ""; onClicked: { Quickshell.execDetached(["wl-copy", page.specs]); copied.restart(); } }
		Timer { id: copied; interval: 1600 }
		Column {
			width: parent.width
			Fact { label: "Processor"; value: page.got ? `${page.got.cpu} (${page.got.cores} threads)` : "" }
			Fact { label: "Memory"; value: page.got ? Format.size(page.got.memory) : "" }
			Fact { label: "Graphics"; value: page.got?.gpus.join("\n") ?? "" }
			Fact { label: "Kind"; value: page.got?.chassis ? page.got.chassis.charAt(0).toUpperCase() + page.got.chassis.slice(1) : "" }
		}
	}

	SettingCard {
		title: "Firmware"
		lit: page.flash === title
		about: !page.fw ? "Looking…" : "The built-in software of the computer and its parts. " + (page.fw.bios ? `BIOS ${page.fw.bios}, from ${page.biosDate(page.fw.biosDate)}.` : "")
		help: "Firmware updates come from the LVFS, where makers like HP, Dell and Lenovo publish them, so only parts whose maker publishes there get updates here. For the rest, the maker's own tool (on Windows, HP Support Assistant) still works."
		side: PillButton {
			visible: page.fw?.running === true
			height: 34
			text: page.fwChecking ? "Checking…" : "Check for updates"
			icon: "restart"
			enabled: !page.fwChecking
			onClicked: page.fwCheck()
		}
		Column {
			width: parent.width
			spacing: 10
			InstallHint {
				visible: page.fw !== null && !page.fw.installed
				about: "Firmware updates need fwupd, the firmware updater most Linux systems use:"
				command: "sudo pacman -S --needed fwupd"
				onCheckAgain: fwInfo.go(["firmware"], "")
			}
			Text {
				visible: page.fw?.installed === true && !page.fw.running
				width: parent.width
				wrapMode: Text.Wrap
				text: page.fw?.error ?? ""
				color: Theme.warning
				font.pixelSize: 12
			}
			Text {
				visible: page.fw?.running === true && !(page.fw.updates ?? []).length
				width: parent.width
				wrapMode: Text.Wrap
				text: page.fw?.needsRefresh ? "The list of updates hasn't been fetched yet. Check for updates to get it." : "Everything is up to date."
				color: Theme.text
				font.pixelSize: 13
			}
			// Each update found
			Repeater {
				model: page.fw?.updates ?? []
				Rectangle {
					id: upd
					required property var modelData
					readonly property bool opened: page.fwOpen[modelData.id] === true
					width: parent.width
					height: updCol.height + 24
					radius: 14
					color: Qt.alpha(Theme.text, 0.05)
					Column {
						id: updCol
						x: 14
						y: 12
						width: parent.width - 28
						spacing: 6
						Item {
							width: parent.width
							height: 34
							Column {
								anchors { left: parent.left; right: updButtons.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
								Text { width: parent.width; elide: Text.ElideRight; text: upd.modelData.name; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
								Text {
									width: parent.width
									elide: Text.ElideRight
									text: `${upd.modelData.from} → ${upd.modelData.to}` + (upd.modelData.size ? " · " + Format.size(upd.modelData.size) : "")
										+ (upd.modelData.urgency === "high" || upd.modelData.urgency === "critical" ? " · important" : "")
									color: upd.modelData.urgency === "high" || upd.modelData.urgency === "critical" ? Theme.warning : Theme.textDim
									font.pixelSize: 11
								}
							}
							Row {
								id: updButtons
								anchors { right: parent.right; verticalCenter: parent.verticalCenter }
								spacing: 6
								PillButton {
									visible: upd.modelData.notes !== ""
									height: 32
									text: upd.opened ? "Hide" : "What's new"
									onClicked: { const o = Object.assign({}, page.fwOpen); o[upd.modelData.id] = !upd.opened; page.fwOpen = o; }
								}
								PillButton { height: 32; text: "Update"; icon: "download"; strong: true; onClicked: page.fwUpdate(upd.modelData) }
							}
						}
						Text {
							visible: upd.opened
							width: parent.width
							wrapMode: Text.Wrap
							text: upd.modelData.notes
							color: Theme.textDim
							font.pixelSize: 12
						}
						Text {
							width: parent.width
							wrapMode: Text.Wrap
							text: (upd.modelData.needsPower ? "Plug in the charger first. " : "") + (upd.modelData.reboot ? "It's finished when the computer restarts: don't turn it off while that happens. " : "")
								+ "It opens in the terminal, which asks for your password."
							color: Theme.textDim
							font.pixelSize: 11
						}
					}
				}
			}
			Text {
				visible: page.fwProblem !== ""
				width: parent.width
				wrapMode: Text.Wrap
				text: page.fwProblem
				color: Theme.warning
				font.pixelSize: 12
			}
			// The parts with firmware
			Text {
				visible: (page.fw?.devices ?? []).length > 0
				text: (page.fwAll ? "▾ " : "▸ ") + `Parts with firmware (${page.fw?.devices?.length ?? 0})`
				color: Theme.textDim
				font.pixelSize: 12
				MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: page.fwAll = !page.fwAll }
			}
			Column {
				visible: page.fwAll
				width: parent.width
				Repeater {
					model: page.fwAll ? page.fw?.devices ?? [] : []
					Fact { required property var modelData; label: modelData.name; value: modelData.version + (modelData.updatable ? "" : " · can't be updated here") }
				}
			}
		}
	}

	SettingCard {
		title: "Software"
		lit: page.flash === title
		visible: page.got !== null
		Column {
			width: parent.width
			Fact { label: "System"; value: page.got?.os ?? "" }
			Fact { label: "Kernel"; value: page.got?.kernel ?? "" }
			Fact { label: "Desktop"; value: page.got ? "awl, on Hyprland " + page.got.hyprland : "" }
			Fact { label: "Quickshell"; value: page.got?.quickshell.replace(/^Quickshell\s*/, "").replace(/\s*\(.*$/, "") ?? "" }
			Fact { label: "User"; value: page.got?.user ?? "" }
			Fact { label: "On for"; value: page.got ? page.uptime(page.got.uptime) : "" }
		}
	}

	// ---- Reset awl (scripts/reset.py). Reset: your password, your finger (when one is set up), then the
	// code from your authenticator app (or the recovery code). Undo: password and code. The app is set
	// up once (password, then its QR code and first code), which gives you the recovery code.
	property var rs: null           // reset.py status
	property string task: ""        // "reset", "undo", "setup" (the first time), "change" (another app)
	property string step: ""        // "", "password", "finger", "code", "setup", "recovery", "working", "done"
	property string rsNote: ""
	property string typed: ""
	property var fresh: null        // a new authenticator: {key, qr}
	property string recovery: ""    // shown once, to write down
	readonly property string resetPy: Quickshell.shellPath("scripts/reset.py")
	readonly property var steps: !rs ? [] : ({
		reset: ["password"].concat(rs.finger ? ["finger"] : [], ["code"]),
		undo: ["password", "code"],
		setup: ["password", "setup", "recovery"],
		change: ["password", "code", "setup", "recovery"]
	})[task] ?? []
	readonly property var stepNames: ({ password: "Password", finger: "Finger", code: "Code", setup: "Phone", recovery: "Recovery code" })
	function resetLook(): void { rsStatus.running = true; }
	function resetBegin(what: string): void {
		task = what; rsNote = ""; fresh = null; recovery = ""; step = "password";
		Qt.callLater(() => rsPassword.take());
	}
	function resetCancel(): void {
		step = ""; task = ""; rsNote = ""; typed = ""; fresh = null; recovery = "";
		rsPassword.text = ""; rsCode.text = ""; rsFirst.text = "";
		finger.abort(); pass.abort();
	}
	function goTo(next: string): void {
		rsNote = ""; step = next;
		if (next === "finger") finger.start();
		else if (next === "code") { rsCode.text = ""; Qt.callLater(() => rsCode.take()); }
		else if (next === "setup") rsRun.go(["auth-new"].concat(task === "change" ? [rsCode.text.trim()] : []));
	}
	function resetNext(): void { goTo(steps[steps.indexOf(step) + 1] ?? ""); }
	function codeGiven(): void {
		const code = rsCode.text.trim();
		if (code === "") return;
		if (task === "change") { goTo("setup"); return; } // auth-new checks it
		step = "working";
		rsRun.go([task, code]);
	}
	function when(t: int): string { return new Date(t * 1000).toLocaleString(Qt.locale(), "d MMMM yyyy, HH:mm"); }

	Process {
		id: rsStatus
		command: ["python3", page.resetPy, "status"]
		stdout: StdioCollector { onStreamFinished: { try { page.rs = JSON.parse(text); } catch (e) {} } }
	}
	Process {
		id: rsRun
		property string doing: ""
		function go(args: var): void { doing = args[0]; command = ["python3", page.resetPy].concat(args); running = true; }
		stdout: StdioCollector {
			onStreamFinished: {
				let m = null;
				try { m = JSON.parse(text); } catch (e) { m = { ok: false, error: "Something went wrong: nothing was changed." }; }
				const was = rsRun.doing;
				if (!m.ok) {
					page.rsNote = m.error;
					if (was === "auth-new" && page.task === "change") page.step = "code"; // the code was wrong
					else if (was === "reset" || was === "undo") page.step = "code";
					if (page.step === "code") { rsCode.text = ""; Qt.callLater(() => rsCode.take()); }
					else if (page.step === "setup") { rsFirst.text = ""; Qt.callLater(() => rsFirst.take()); }
					return;
				}
				page.rsNote = "";
				if (was === "auth-new") { page.fresh = m; Qt.callLater(() => rsFirst.take()); }
				else if (was === "auth-confirm") { page.recovery = m.recovery; page.step = "recovery"; page.resetLook(); }
				else { page.step = "done"; quitSoon.start(); } // reset, undo
			}
		}
	}
	// Settings keeps what it has open: closed, so it can't save the old settings over the new ones
	Timer { id: quitSoon; interval: 4000; onTriggered: Qt.quit() }
	PamContext {
		id: pass
		config: "login" // the system's own login rules (see Lock.qml)
		user: Quickshell.env("AWL_RESET_PAM_USER") ?? "" // tests: another user (never yours); "" is you
		onPamMessage: { if (responseRequired) { respond(page.typed); page.typed = ""; } }
		onCompleted: result => {
			page.typed = "";
			rsPassword.text = "";
			if (result === PamResult.Success) page.resetNext();
			else { page.rsNote = "That isn't your password. Try again."; rsPassword.take(); }
		}
	}
	PamContext {
		id: finger
		configDirectory: Quickshell.shellPath("pam")
		config: "awl-finger"
		user: pass.user
		onPamMessage: { if (responseRequired) respond(""); }
		onCompleted: result => {
			if (page.step !== "finger") return;
			if (result === PamResult.Success) page.resetNext();
			else page.rsNote = "That finger didn't match, or the reader stopped listening.";
		}
	}

	// awl's own updates (scripts/update.py): from GitHub, when asked and once at login (Updates.qml)
	readonly property string updatePy: Quickshell.shellPath("scripts/update.py")
	property var up: null      // how awl is installed: {how, version, dir, changed}
	property var upNews: null  // what GitHub has that this doesn't: {behind, changes, command} or {error}
	Process {
		id: upStatus
		command: ["python3", page.updatePy, "status"]
		stdout: StdioCollector { onStreamFinished: { try { page.up = JSON.parse(text); } catch (e) { return; } if (!page.upNews && !upCheck.running) page.upNews = page.up.news ?? null; } }
	}
	Process {
		id: upCheck
		command: ["python3", page.updatePy, "check"]
		stdout: StdioCollector { onStreamFinished: { try { page.upNews = JSON.parse(text); } catch (e) { page.upNews = { error: "The check didn't work." }; } } }
	}

	SettingCard {
		title: "awl updates"
		lit: page.flash === title
		about: !page.up ? "Looking…"
			: page.up.how === "package" ? `awl ${page.up.version.replace(/-\d+$/, "")}`
			: page.up.how === "copy" ? `Your own copy of awl (${page.up.dir.replace(/^\/home\/[^/]+/, "~")}), at ${page.up.version}`
			: "This copy of awl can't update itself"
		help: "New versions of awl come from its page on GitHub. Checking asks GitHub what's new (it needs the internet). awl does that by itself once each time you log in, and tells you only when there is something; turn that off here to check only with the button. Nothing is downloaded or installed until you press Update. Updating opens awl's terminal: installed awl is built again from GitHub and installed (you give your password there), and your own copy gets the new changes with git."
		side: PillButton {
			visible: page.up !== null && page.up.how !== "other"
			height: 34
			text: upCheck.running ? "Checking…" : "Check for updates"
			icon: "restart"
			enabled: !upCheck.running
			onClicked: { page.upNews = null; upCheck.running = true; }
		}
		Column {
			width: parent.width
			spacing: 10
			visible: page.up !== null && page.up.how !== "other"
			Row {
				spacing: 10
				Toggle { on: Settings.updateCheck; onToggled: on => Settings.set("updateCheck", on) }
				Text { anchors.verticalCenter: parent.verticalCenter; text: "Look for updates when I log in"; color: Theme.textDim; font.pixelSize: 13 }
			}
			Text {
				visible: page.upNews !== null
				width: parent.width
				wrapMode: Text.Wrap
				text: !page.upNews ? "" : page.upNews.error ? page.upNews.error
					: page.upNews.behind === 0 ? "You have the newest awl."
					: page.upNews.behind === 1 ? "1 change is new:" : `${page.upNews.behind} changes are new${page.upNews.behind > page.upNews.changes.length ? " (the latest ones):" : ":"}`
				color: page.upNews?.error ? Theme.warning : Theme.text
				font.pixelSize: 13
			}
			Repeater {
				model: page.upNews?.changes ?? []
				Text {
					required property string modelData
					width: parent.width
					leftPadding: 12
					wrapMode: Text.Wrap
					text: "• " + modelData
					color: Theme.textDim
					font.pixelSize: 13
				}
			}
			Text {
				visible: (page.upNews?.behind ?? 0) > 0 && (page.up?.changed || !!page.upNews?.note)
				width: parent.width
				wrapMode: Text.Wrap
				text: page.up?.changed ? "Your copy has changes that aren't committed: commit them first, or git keeps the update from going in." : (page.upNews?.note ?? "")
				color: Theme.warning
				font.pixelSize: 12
			}
			PillButton {
				visible: (page.upNews?.behind ?? 0) > 0
				height: 34
				text: "Update"
				icon: "download"
				strong: true
				onClicked: Quickshell.execDetached({ command: ["qs", "-p", Quickshell.shellPath("Terminal.qml")], environment: { AWL_RUN: page.upNews.command } })
			}
		}
	}

	SettingCard {
		title: "Tutorial mode"
		lit: page.flash === title
		about: "The tour awl gives the first time it starts: opening apps, the dock, volume and brightness, the side panel, installing apps and the top panel"
		side: PillButton { text: "Start the tour"; icon: "play"; onClicked: Quickshell.execDetached(["qs", "-c", "awl", "ipc", "call", "tutorial", "start"]) }
	}

	SettingCard {
		title: "Reset awl"
		lit: page.flash === title
		about: "Its settings back to how they were when awl was installed"
		help: "Goes back to default: the look, island, sounds, power and the rest of Settings, hotkeys, keyboard, mouse and touchpad, ducking, Clipper's and Audio Labs' settings, and pictures you gave apps. Stays: your files and Files Plus' tags, notes, accounts, vaults and their keys, wallpapers, Audio Labs' voices, the clipboard, Lex and Flare. Nothing is deleted: the old settings are kept, and Undo puts them back. It asks for your password, your finger (if one is set up) and a code from an authenticator app on your phone, which works with no internet. Lost the phone? The recovery code you wrote down at setup works once instead, and then you set the app up again."
		side: PillButton {
			visible: page.step === ""
			text: page.rs?.auth ? "Reset…" : "Set up…"
			icon: page.rs?.auth ? "history" : ""
			tone: page.rs?.auth ? Theme.warning : Theme.text
			enabled: page.rs !== null // which steps there are: known first
			onClicked: page.resetBegin(page.rs.auth ? "reset" : "setup")
		}
		Column {
			width: parent.width
			spacing: 10
			Text {
				visible: page.step === ""
				width: parent.width
				wrapMode: Text.Wrap
				text: page.rs?.auth ? "Your files, notes, accounts, vaults and wallpapers stay. Your old settings are kept, so it can be undone."
					: "First set up an authenticator app on your phone (Google Authenticator, Aegis, 2FAS or any other). Resetting asks for its code, and it works with no internet."
				color: Theme.textDim
				font.pixelSize: 12
			}
			Row {
				visible: page.step === "" && (page.rs?.auth ?? false)
				spacing: 10
				PillButton { text: "Change authenticator"; onClicked: page.resetBegin("change") }
				PillButton {
					visible: (page.rs?.backups.length ?? 0) > 0
					text: "Undo the last reset"
					icon: "undo"
					onClicked: page.resetBegin("undo")
				}
			}
			Text {
				visible: page.step === "" && (page.rs?.backups.length ?? 0) > 0
				text: page.rs?.backups.length ? "Last reset " + page.when(page.rs.backups[0].when) + (page.rs.auth ? "" : ". Set up an authenticator to undo it.") : ""
				color: Theme.textDim
				font.pixelSize: 12
			}
			// where you are: 1 Password · 2 Finger · 3 Code
			Text {
				visible: page.step !== "" && page.step !== "done"
				text: page.steps.map((s, i) => {
					const at = page.step === "working" ? page.steps.length - 1 : page.steps.indexOf(page.step);
					return (i < at ? "✓ " : (i + 1) + "  ") + (i === at ? "<b>" + page.stepNames[s] + "</b>" : page.stepNames[s]);
				}).join("&nbsp;&nbsp;·&nbsp;&nbsp;")
				textFormat: Text.StyledText
				color: Theme.text
				font.pixelSize: 13
			}
			// 1 · your password
			Text {
				visible: page.step === "password"
				text: ({ reset: "Your password first:", undo: "Your password, to put your settings from before the reset back:",
					setup: "Your password, to set up the authenticator:", change: "Your password, to change the authenticator:" })[page.task] ?? ""
				color: Theme.textDim
				font.pixelSize: 12
			}
			Row {
				visible: page.step === "password"
				spacing: 8
				Field {
					id: rsPassword
					width: 260
					hint: "Your password"
					hidden: true
					onAccepted: if (text !== "" && !pass.active) { page.typed = text; pass.start(); }
				}
				PillButton {
					text: pass.active ? "Checking…" : "Next"
					strong: true
					enabled: rsPassword.text !== "" && !pass.active
					onClicked: { page.typed = rsPassword.text; pass.start(); }
				}
			}
			// 2 · your finger
			Text {
				visible: page.step === "finger"
				text: "Now touch the fingerprint reader."
				color: Theme.text
				font.pixelSize: 13
			}
			// 3 · the code
			Text {
				visible: page.step === "code"
				width: parent.width
				wrapMode: Text.Wrap
				text: (page.task === "change" ? "The code your authenticator app shows for awl now (the one you're replacing)."
					: "The 6-digit code your authenticator app shows for awl.")
					+ " Lost your phone? Type your recovery code instead: it works once, and the app is then forgotten, so you set it up again."
				color: Theme.textDim
				font.pixelSize: 12
			}
			Row {
				visible: page.step === "code"
				spacing: 8
				Field { id: rsCode; width: 220; hint: "Code, or recovery code"; onAccepted: page.codeGiven() }
				PillButton {
					text: ({ reset: "Reset awl", undo: "Undo the reset", change: "Next" })[page.task] ?? "Next"
					strong: true
					enabled: rsCode.text.trim() !== "" && !rsRun.running
					onClicked: page.codeGiven()
				}
			}
			// the phone: its QR code, then its first code
			Row {
				visible: page.step === "setup"
				width: parent.width
				spacing: 18
				Rectangle {
					width: 172; height: 172; radius: 14
					color: "white"
					Image {
						anchors.centerIn: parent
						width: 156; height: 156
						source: page.fresh?.qr ? "file://" + page.fresh.qr : ""
						cache: false
						smooth: false
						fillMode: Image.PreserveAspectFit
					}
					Text { visible: !page.fresh?.qr; anchors.centerIn: parent; text: rsRun.running ? "Making…" : "No QR code:\ntype the key"; horizontalAlignment: Text.AlignHCenter; color: "#555"; font.pixelSize: 12 }
				}
				Column {
					width: parent.width - 172 - 18
					spacing: 8
					Text {
						width: parent.width
						wrapMode: Text.Wrap
						text: "In your authenticator app, add an account and scan this. Or type the key:"
						color: Theme.textDim
						font.pixelSize: 12
					}
					Text {
						width: parent.width
						wrapMode: Text.Wrap
						text: page.fresh?.key ?? ""
						color: Theme.text
						font { pixelSize: 14; family: "monospace"; weight: Font.DemiBold }
					}
					Text {
						width: parent.width
						wrapMode: Text.Wrap
						text: "Then type the code it shows for awl:"
						color: Theme.textDim
						font.pixelSize: 12
					}
					Row {
						spacing: 8
						Field { id: rsFirst; width: 140; hint: "6-digit code"; onAccepted: if (text.trim() !== "") rsRun.go(["auth-confirm", text.trim()]) }
						PillButton {
							text: rsRun.running ? "Checking…" : "Confirm"
							strong: true
							enabled: rsFirst.text.trim() !== "" && !rsRun.running && page.fresh !== null
							onClicked: rsRun.go(["auth-confirm", rsFirst.text.trim()])
						}
					}
				}
			}
			// the recovery code: once, to write down
			Column {
				visible: page.step === "recovery"
				width: parent.width
				spacing: 10
				Text {
					width: parent.width
					wrapMode: Text.Wrap
					text: "Set up. Now write this recovery code down and keep it somewhere safe, away from this PC. If your phone is lost, it does what the app's code does, once. It isn't shown again."
					color: Theme.text
					font.pixelSize: 13
				}
				Text { text: page.recovery; color: Theme.text; font { pixelSize: 24; family: "monospace"; weight: Font.DemiBold; letterSpacing: 1 } }
				Row {
					spacing: 8
					PillButton { text: copiedCode.running ? "Copied" : "Copy"; icon: copiedCode.running ? "check" : ""; onClicked: { Quickshell.execDetached(["wl-copy", page.recovery]); copiedCode.restart(); } }
					PillButton { text: "I've written it down"; strong: true; onClicked: page.resetCancel() }
				}
				Timer { id: copiedCode; interval: 1600 }
			}
			Text {
				visible: page.step === "working"
				text: page.task === "undo" ? "Putting your settings back. awl starts again…" : "Resetting. awl starts again…"
				color: Theme.text
				font.pixelSize: 13
			}
			Text {
				visible: page.step === "done"
				width: parent.width
				wrapMode: Text.Wrap
				text: page.task === "undo" ? "Done: your settings from before the reset are back. Settings closes in a moment."
					: "Done: awl is back to default. Your old settings are kept: Undo, here, puts them back. Settings closes in a moment."
				color: Theme.text
				font.pixelSize: 13
			}
			Text {
				visible: page.rsNote !== ""
				width: parent.width
				wrapMode: Text.Wrap
				text: page.rsNote
				color: Theme.warning
				font.pixelSize: 12
			}
			Row {
				visible: page.step !== "" && page.step !== "working" && page.step !== "done" && page.step !== "recovery"
				spacing: 8
				PillButton { visible: page.step === "finger" && page.rsNote !== ""; text: "Try again"; onClicked: { page.rsNote = ""; finger.start(); } }
				PillButton { text: "Cancel"; onClicked: page.resetCancel() }
			}
		}
	}
}
