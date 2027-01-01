//@ pragma IconTheme breeze-dark
//@ pragma UseQApplication
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import QtQuick

ShellRoot {
	id: root
	// Quickshell's own "Config reloaded" notice comes up every time one of awl's files changes, and a
	// burst of changes can leave one stuck on screen. Only a reload that failed is worth a notice.
	Connections {
		target: Quickshell
		function onReloadCompleted(): void { Quickshell.inhibitReloadPopup(); }
	}

	Variants {
		model: Quickshell.screens

		// Displays (things that stick out of the border) go inside Frame.
		Frame {
			required property ShellScreen modelData
			screen: modelData
		}
	}

	// The tour of the basics (Tutor.qml): by itself on the first start; Settings › About this PC starts it again
	Tutorial {}
	IpcHandler {
		target: "tutorial"
		function start(): void { Tutor.start(); }
		function stop(): void { Tutor.stop(); }
	}

	// Lets awl's separate windows open apps through the shell.
	IpcHandler {
		target: "awl"
		function open(id: string): void { Apps.launch(Apps.find(id)); }
	}
	// Flare has a page for the side panel ("Send to sidebar") and nothing here is listening
	IpcHandler {
		target: "voice" // Lex (Voice.qml): say does what the words say, as if heard; Config › Voice's box
		function say(words: string): void { Voice.doText(words); }
		function listen(): void { Voice.press(); }
		function stop(): void { Voice.release(); }
		function freshCleanMic(): void { Voice.freshCleanMic(); } // Audio Labs' "Start it fresh"
	}
	IpcHandler {
		target: "flare"
		function connect(): void { FlareLink.call(); }
	}
	// qs -p ~/.config/quickshell/awl/shell.qml ipc call mode gaming
	IpcHandler {
		target: "mode"
		function gaming(): void { Mode.toggleGaming(); }
		function awake(on: bool): void { Mode.setAwake(on); }
		function status(): void { Ui.statusScreen = root.here; }
	}
	// qs -p ~/.config/quickshell/awl/shell.qml ipc call pocket vault   (or mail, or close)
	IpcHandler {
		target: "pocket"
		function vault(): void { Ui.pocketTab = 0; Ui.pocketScreen = root.here; }
		function mail(): void { Ui.pocketTab = 1; Ui.pocketScreen = root.here; }
		function close(): void { Ui.pocketScreen = ""; }
	}
	// qs -p ~/.config/quickshell/awl/shell.qml ipc call wallpaper use <id>
	IpcHandler {
		target: "wallpaper"
		function use(id: string): void { Wallpapers.use(id); }
		function pick(): void { Ui.openMenu(root.here, "wallpaper"); }
		function close(): void { Ui.closeMenu(); }
	}
	// qs -p ~/.config/quickshell/awl/shell.qml ipc call clipper open
	// qs -p ~/.config/quickshell/awl/shell.qml ipc call compress start <file>   (open: without starting)
	IpcHandler {
		target: "compress"
		function open(path: string): void { Compress.open(path, false); Ui.openMenu(root.here, "compress"); }
		function start(path: string): void { Compress.open(path, true); Ui.openMenu(root.here, "compress"); }
	}
	// qs -p ~/.config/quickshell/awl/shell.qml ipc call convert open <file>   (or: page files|units|money)
	IpcHandler {
		target: "convert"
		function open(path: string): void { Convert.open(path); Ui.openMenu(root.here, "convert"); }
		function page(tab: string): void { Convert.tab = Math.max(0, ["files", "units", "money"].indexOf(tab)); Ui.openMenu(root.here, "convert"); }
	}
	// qs -p ~/.config/quickshell/awl/shell.qml ipc call search find <words>   (or: page, to open it as it was)
	// qs -p ~/.config/quickshell/awl/shell.qml ipc call island demo
	IpcHandler {
		target: "island"
		function demo(): void { Ui.islandDemo(); }
	}
	IpcHandler {
		target: "search"
		function find(words: string): void { Search.find(words); Ui.openMenu(root.here, "search"); }
		function page(): void { Ui.openMenu(root.here, "search"); }
	}
	// The hidden browser quick search reads Google with: started once things have settled after login
	Timer { running: true; interval: 20000; onTriggered: Search.warm() }
	// qs -p ~/.config/quickshell/awl/shell.qml ipc call clipboard open   (or: tab clipboard|emoji|symbols|kaomoji)
	IpcHandler {
		target: "clipboard"
		function open(): void { Ui.openMenu(root.here, "clipboard"); }
		function tab(name: string): void { Clipboard.tab = Math.max(0, ["clipboard", "emoji", "symbols", "kaomoji"].indexOf(name)); Ui.openMenu(root.here, "clipboard"); }
	}
	// qs -p ~/.config/quickshell/awl/shell.qml ipc call mixer duck <pid> true
	IpcHandler {
		target: "mixer"
		function duck(pid: int, on: bool): void { Duck.duck(pid, on); }
		// the switch in the bar: leaves the other sounds alone for as long as this call or game lasts
		function leave(): string { Duck.toggleLetBe(); return Duck.leaving ? "left alone" : "lowered as usual"; }
	}
	IpcHandler {
		target: "accounts"
		// From Flare: an address an app sent it, held until you say (Accounts.qml)
		function ask(req: string, url: string): void { Accounts.ask(req, url); }
		function refresh(): void { Accounts.refresh(); } // from Settings, when an account is added or removed
	}
	IpcHandler {
		target: "clipper"
		function open(): void { Clipper.toggle(root.here); }
		function app(): void { Quickshell.execDetached(["python3", Quickshell.shellPath("scripts/clipper.py"), "app"]); } // Clipper's app window (Print opens the bar)
		function clip(): void { Clipper.clip(); }
		function stop(): void { Clipper.stop("asked over IPC: the Record tab's Stop button, or a command"); }
		function shot(): void { Clipper.kind = "picture"; Clipper.area = "screen"; Clipper.still = ""; Clipper.screen = root.here; Clipper.capture(); }
		function record(): void { Clipper.kind = "video"; Clipper.area = "screen"; Clipper.still = ""; Clipper.screen = root.here; Clipper.capture(); }
		// From Clipper's app window: the bar for a box or window, already on a picture or a recording
		function pick(kind: string): void { Clipper.toggle(root.here); if (kind === "video") Clipper.kind = "video"; }
		// What Clipper is doing, so its app window knows when to come back
		function state(): string { return Clipper.open || Clipper.holding ? "picking" : Clipper.recording ? "recording" : Clipper.busy ? "busy" : "idle"; }
		// Clipper's Record tab: record a box of a screen (w 0 = all of it), with the sound from a source ("" = the usual)
		function recordArea(output: string, x: real, y: real, w: real, h: real, audio: string): void { Clipper.recordArea(output, x, y, w, h, audio); }
		function pause(): void { if (Clipper.recording) Clipper.pause(); }
		function recording(): string { return JSON.stringify({ recording: Clipper.recording, paused: Clipper.paused, seconds: Clipper.seconds, size: Clipper.size, busy: Clipper.busy, name: Clipper.recName, path: Clipper.lastPath, error: Clipper.lastError }); }
	}

	Switcher { id: switcher }
	Permission {}
	AccountsAsk {} // "may this app sign you in?" (Accounts.qml)
	WalletAsk {} // "open your wallet" after a fingerprint login (scripts/wallet.py)
	SplitPicker {}
	LockScreen {}
	Idle { id: idle }
	Power { id: power; idle: idle; here: root.here }
	GamePower { low: power.low; saving: power.saving }
	NewYear { id: newYear; free: idle.screensOn && !Lock.locked && !Mode.gaming } // fireworks as the year turns
	IpcHandler {
		target: "newyear"
		function now(): void { const d = new Date(); newYear.show(d.getFullYear() + (d.getMonth() > 5 ? 1 : 0)); }
		function page(on: bool): void { Party.preview = on; } // the side panel's, any day
	}
	// qs -p ~/.config/quickshell/awl/shell.qml ipc call lock now
	IpcHandler {
		target: "lock"
		function now(): void { Lock.lock(); }
		function locked(): bool { return Lock.locked; }
	}
	// the screen locking locks the Vault too (the top-right panel, Keeper.qml)
	Connections {
		target: Lock
		function onLockedChanged() { if (Lock.locked) { Ui.pocketScreen = ""; Keeper.lock(); } }
	}

	Component.onCompleted: {
		Apps.shell = true;
		Windows.ordered; // starts keeping track of which window was used last
		Settings.start();
		Wallpapers.start();
		Clipboard.start(); // keeps what is copied, for Super+V
		Workspaces.refresh(); // and autosave carries on if it was on
		Drives.start(); // drives plugged in: opened, with a notice
		NightLight.start(); // the screen warmer, if it was left on
		Vaults.start(); // vaults lock with the screen, and when their key drive is pulled out
		Updates.start(); // a newer awl, looked for once per login, with a notice
		Duck.start(); // sounds that overlap: the others lowered (Settings › Sound)
		fitHyprland();
	}

	// Hyprland's gaps and rounded corners follow awl's size. See awl_scale in hyprland.lua.
	function fitHyprland(): void {
		Quickshell.execDetached(["hyprctl", "eval", `if awl_scale then awl_scale(${Theme.scale}, "${Theme.styles[Theme.style]}") end if awl_gaming then awl_gaming(${Mode.blurOff}) end`]);
	}
	Connections {
		target: Mode
		function onBlurOffChanged() { root.fitHyprland(); }
	}
	Connections {
		target: Theme
		function onScaleChanged() { root.fitHyprland(); }
		function onStyleChanged() { root.fitHyprland(); }
	}
	Connections {
		target: Hyprland
		function onRawEvent(event) { if (event.name === "configreloaded") root.fitHyprland(); }
	}

	// Using the dock while the start menu is open closes the menu.
	Connections {
		target: ToplevelManager
		// (not the compressor: it stays beside the windows, so a file can be dragged in from one)
		function onActiveToplevelChanged() { if (ToplevelManager.activeToplevel && !["compress", "convert", "search", "calc"].includes(Ui.menuPage)) Ui.closeMenu(); }
	}

	// The wallpaper page makes way for the file window, and comes back after it.
	readonly property string here: Hyprland.focusedMonitor?.name ?? Quickshell.screens[0].name
	Connections {
		target: Wallpapers
		function onFinished() { if (!Ui.menuScreen) Ui.openMenu(root.here, "wallpaper"); }
	}

	// Keys are bound to these in hyprland.lua.
	component Key: GlobalShortcut { appid: "awl" }
	Key {
		name: "menu"
		onReleased: {
			if (Ui.keySheet !== "") { Ui.keySheet = ""; return; } // tapping Super closes the key sheet
			if (!switcher.open) Ui.menuScreen ? Ui.closeMenu() : Ui.openMenu(root.here, "");
		}
	}
	Key { name: "clipper"; onPressed: Clipper.toggle(root.here) }
	Key {
		name: "clipboard"
		onPressed: if (Ui.menuScreen && Ui.menuPage === "clipboard") Ui.closeMenu(); else Ui.openMenu(root.here, "clipboard")
	}
	Key { name: "gaming"; onPressed: Mode.toggleGaming() }
	Key { name: "lock"; onPressed: Lock.lock() }
	Key { name: "power-button"; onPressed: power.button() }
	Key { name: "split"; onPressed: Splits.pick() } // Super+Alt+F, or an app's maximize button held
	Key { name: "clipper-clip"; onPressed: Clipper.clip() }
	Key { name: "switch-next"; onPressed: { Ui.closeMenu(); switcher.step(1); } }
	Key { name: "switch-back"; onPressed: { Ui.closeMenu(); switcher.step(-1); } }
	Key { name: "switch-cancel"; onPressed: switcher.cancel() }
	Key { name: "layout"; onPressed: Hyprland.refreshToplevels() } // hyprland.lua moved or resized a window
	// hyprland.lua: the cursor rests against a screen edge over a full screen window
	Key { name: "edge-l"; onPressed: Ui.edgePushed = "l" }
	Key { name: "edge-t"; onPressed: Ui.edgePushed = "t" }
	Key { name: "edge-r"; onPressed: Ui.edgePushed = "r" }
	Key { name: "edge-b"; onPressed: Ui.edgePushed = "b" }
	Key { name: "edge-near-l"; onPressed: Ui.edgePushed = "near-l" }
	Key { name: "edge-near-t"; onPressed: Ui.edgePushed = "near-t" }
	Key { name: "edge-near-r"; onPressed: Ui.edgePushed = "near-r" }
	Key { name: "edge-near-b"; onPressed: Ui.edgePushed = "near-b" }
	Key { name: "edge-none"; onPressed: Ui.edgePushed = "" }
	Key { name: "full-on"; onPressed: Ui.hyprFull = true }
	Key { name: "full-off"; onPressed: Ui.hyprFull = false }
	Key { name: "switch-choose"; onReleased: switcher.choose(switcher.list[switcher.selected]) }
	Key { name: "ctrl"; onPressed: Ui.ctrl = true; onReleased: Ui.ctrl = false } // the island: held, it moves freely
	// Lex (Voice.qml): Super+Space held is listening. Letting go of Space with or without Super stops it
	Key { name: "lex"; onPressed: { Ui.keySheet = ""; Voice.press(); } onReleased: Voice.release() }
	// What Super does (KeySheet.qml): Super+/ shows the keys that go with Super; Super+/ again, or
	// tapping Super ("menu", above), closes it
	Key {
		name: "key-sheet"
		onPressed: {
			if (Ui.keySheet !== "") { Ui.keySheet = ""; return; }
			if (Lock.locked) return;
			Ui.closeMenu();
			Ui.keySheet = root.here;
		}
	}
	// Files being dragged out of Files Plus: every screen a little darker until they're dropped
	property bool dragging: false
	Timer { id: dragGone; interval: 30000; onTriggered: root.dragging = false } // never left on if Files Plus doesn't say
	IpcHandler {
		target: "drag"
		function on(yes: bool): void { root.dragging = yes; if (yes) dragGone.restart(); }
	}
	Variants {
		model: Quickshell.screens
		DragDim { required property ShellScreen modelData; screen: modelData; on: root.dragging }
	}
	// What is using the mic and camera, on every screen. Always: it has no setting (Privacy.qml)
	Variants {
		model: Quickshell.screens
		PrivacyDots {}
	}
}
