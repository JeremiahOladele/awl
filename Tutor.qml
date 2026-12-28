pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick

// The tour of awl's basics (Tutorial.qml draws it): shown by itself the first time awl starts, and
// again from Settings › About this PC › Tutorial mode (qs -c awl ipc call tutorial start).
// A step that asks you to do something moves on by itself once you have; the others have Next.
// What only Frame knows (the dock's name plate, the volume strip, the side panel's tab, the top
// panel) it tells here, for the first screen.
Singleton {
	id: root
	property bool on: false
	property int step: 0
	readonly property var current: on ? steps[step] : null

	// ---- told by Frame.qml
	property bool plateOpen: false    // the dock's name plate opened up (live picture, what it uses)
	property bool controlsOpen: false // volume and brightness, out of the right edge
	property bool dashOpen: false     // the top panel
	property bool commanding: false   // ">" typed in the start menu: awl's tools
	property int sideTab: 0           // the side panel's tab: 0 notifications, 1 system
	// where things are, in Frame's units, for the card to go beside: { menu, plate, controls, side, dash }
	property var rects: ({})
	// the thing a step names to click (its `mark`), found in the first screen's Frame: name → () => Item
	property var finders: ({})
	property var frameCanvas: null
	readonly property bool sideOpen: Ui.sideScreen !== ""
	readonly property bool menuOpen: Ui.menuScreen !== ""
	readonly property bool appPointed: Ui.app !== null && Ui.app.key !== undefined
	function has(appId: string): bool { return ToplevelManager.toplevels.values.some(w => w.appId === appId); }
	readonly property bool terminalOpen: has("awl-terminal")
	readonly property bool storeOpen: has("awl-store")
	readonly property bool configOpen: has("awl-config")
	readonly property bool statusOpen: Ui.statusScreen !== ""

	// where: where the card sits (c middle, b beside the start menu, l beside the dock, lb beside the
	// dock's bottom, r middle while the right side is in use, t under the top panel, br beside the
	// status menu)
	// spot: the edge pulsing where to go (b, l, lb, r, t, br the bottom right corner, rt where the mic
	// and camera dots show; "" none)
	// done: the step is done (none: Next). enter: run as the step starts.
	readonly property var steps: [
		{ where: "c", spot: "", title: "Welcome to awl",
			text: "This short tour shows you the basics: opening apps, the dock, volume and brightness, the side panel, installing apps and a few extras. It takes about three minutes.\n\nYou can leave it at any time, and take it again from Settings › About this PC › Tutorial mode.",
			next: "Start the tour" },
		{ where: "b", spot: "b", title: "Open the start menu",
			text: "Tap the Super key (the one with the Windows logo), or push your cursor against the middle of the bottom edge of the screen.",
			done: () => root.menuOpen },
		{ where: "b", spot: "b", mark: "menu.field", markWhen: () => root.menuOpen, title: "Open the Terminal",
			text: "Type “terminal”. Then press Enter, or click Terminal in the list.\n\nThis is how you open any app, file or setting: start typing its name.",
			done: () => root.terminalOpen },
		{ where: "l", spot: "l", title: "This is your dock",
			text: "Down the left edge. Each small pill is a group of apps: open apps, pinned, favourites, recent and background apps.\n\nThe top one, with the house, is Home: every app you have open. Your Terminal is there now." },
		{ where: "l", spot: "l", title: "Point at an app",
			text: "Rest your cursor on the Terminal's icon in the dock. Its name and what it's doing slide out beside it.",
			done: () => root.appPointed },
		{ where: "l", spot: "l", title: "See more",
			text: "Now move your cursor onto that name. It opens up: a live picture of the window, and how much processor, memory and graphics it uses.\n\nScroll for its other windows, or click the picture to go to it.",
			done: () => root.plateOpen },
		{ where: "r", spot: "r", title: "Volume and brightness",
			text: "Push your cursor against the middle of the right edge of the screen. Volume and brightness slide out: drag them, or scroll on them.\n\nClick the speaker to see every app's sound, side by side.",
			done: () => root.controlsOpen },
		{ where: "r", spot: "r", title: "The side panel",
			text: "With volume and brightness out, drag them towards the middle of the screen. The side panel comes with them.",
			enter: () => root.sendSamples(),
			done: () => root.sideOpen },
		{ where: "r", spot: "", title: "Notifications",
			text: "Messages from your apps gather here. We sent you two examples.\n\nClose one with its ×, or clear them all at once." },
		{ where: "r", spot: "r", mark: "side.System", markWhen: () => root.sideOpen && root.sideTab !== 1, title: "System",
			text: "Open the System tab at the top of the side panel. Here are Wi-Fi, Bluetooth, the battery and more: click Wi-Fi to pick a network, or Bluetooth to connect headphones.",
			done: () => root.sideOpen && root.sideTab === 1 },
		{ where: "lb", spot: "lb", title: "The small pills",
			text: "Under the clock at the bottom of the dock: your network, Bluetooth and battery.\n\nClick one to switch it on or off, or to open its page. Scroll on it to change the volume and brightness. Right-click to choose what's shown." },
		{ where: "b", spot: "b", mark: "menu.field", markWhen: () => root.menuOpen, title: "Install apps",
			text: "Open the start menu again and type “installer”. awl's Installer finds apps and installs them for you.\n\nOpen it now; you don't need to install anything.",
			done: () => root.storeOpen },
		{ where: "b", spot: "b", mark: "menu.field", markWhen: () => root.menuOpen, title: "awl's tools",
			text: "In the start menu, type “>”. Instead of apps, it lists awl's own tools: a calculator, unit and file converters, your clipboard and emoji, compressing files, a quick web search, changing the wallpaper, and Config.\n\nType more after the “>” to narrow them down, like “>wall”.",
			done: () => root.commanding || Ui.menuPage !== "" },
		{ where: "l", spot: "l", title: "Close apps",
			text: "Point at an app in the dock, move onto its name, and press Close. Or press Super+C to close the window in front.\n\nClose the Installer and the Terminal.",
			done: () => !root.terminalOpen && !root.storeOpen },
		{ where: "t", spot: "t", title: "The top panel",
			text: "Push your cursor against the middle of the top edge. The top panel drops down: what's playing, your tools, the weather and more, each in its own tab.",
			done: () => root.dashOpen },
		{ where: "t", spot: "t", mark: "dash.face", markWhen: () => root.dashOpen, title: "Your picture",
			text: "In the top panel's Dashboard tab, click the circle with your first letter (or your picture) to pick a photo of you. It shows there, on the lock screen and when you log in." },
		{ where: "br", spot: "br", title: "The status menu",
			text: "Push your cursor into the bottom right corner and drag up. The status menu has quick switches: keep awake, autosave, gaming mode, the clean mic and recording, plus your workspaces and the recording while there is one.",
			done: () => root.statusOpen },
		{ where: "r", spot: "rt", title: "Mic and camera dots",
			text: "When an app listens to your microphone, an orange dot shows at the right edge, up here; a green one when an app uses the camera.\n\nPoint at them to see which app it is and where it's connected on the internet. They can't be turned off, so nothing can listen without you seeing it." },
		{ where: "b", spot: "b", mark: "menu.field", markWhen: () => root.menuOpen, title: "Config",
			text: "Open the start menu and type “config”. Config changes how awl looks and works: its size, the glass, animations, the island, hotkeys, the lock screen, lyrics, Clipper and Lex, the voice assistant.",
			done: () => root.configOpen },
		{ where: "c", spot: "", title: "That's the basics",
			text: "Two more things to find:\n• Drag down from the right of the top edge: your password vault and mail.\n• Super+/ shows every key awl has.\n\nTake this tour again from Settings › About this PC › Tutorial mode.",
			next: "Finish" }
	]
	readonly property bool doneNow: current?.done ? current.done() : false
	readonly property bool waits: current?.done !== undefined // moves on by itself

	function start(): void {
		step = 0;
		on = true;
	}
	function stop(): void {
		console.log("tour: left at step " + step);
		on = false;
		seen();
	}
	// why: said in the shell's log, so a step that moved on by itself can be told from a press
	function next(why: string): void {
		console.log("tour: step " + step + " (" + (current?.title ?? "") + ") → " + (step + 1) + ": " + (why || "?"));
		if (step >= steps.length - 1) { stop(); return; }
		step++;
		steps[step].enter?.();
		Qt.callLater(root.arm);
	}
	function back(): void { if (step > 0) step--; Qt.callLater(root.arm); }

	// done: a moment to see it worked, then on, only if it's still the same step and still done
	// (a step that was done as it began counts too: the Terminal was already open)
	function arm(): void { if (on && doneNow) { after.forStep = step; after.restart(); } }
	onDoneNowChanged: if (doneNow) arm()
	Timer {
		id: after
		property int forStep: -1
		interval: 900
		onTriggered: if (root.on && root.step === forStep && root.doneNow) root.next("done: " + root.current.title)
	}

	function sendSamples(): void {
		Quickshell.execDetached(["notify-send", "-a", "awl", "-i", "dialog-information", "Welcome to awl", "This is an example notification. Close it with its ×."]);
		Quickshell.execDetached(["notify-send", "-a", "Tour", "-i", "emblem-default", "Notifications gather here", "Like a download finishing, or a message from a friend."]);
	}

	// ---- the first start: shown once (tutorial.json says it was)
	readonly property string file: Settings.folder + "/tutorial.json"
	function seen(): void { saved.setText(JSON.stringify({ seen: true }) + "\n"); }
	FileView {
		id: saved
		path: root.file
		printErrors: false
		onLoadFailed: error => { if (error === FileViewError.FileNotFound && Quickshell.env("AWL_NO_TOUR") !== "1") firstStart.start(); }
	}
	Timer { id: firstStart; interval: 6000; onTriggered: if (!root.on) root.start() }
	onOnChanged: if (on) console.log("tour: started")
}
