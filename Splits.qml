pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import QtQuick

// Split screen, as hyprland.lua keeps it (search there for "Split screen"): several splits of up to
// four apps each. This reads them ($XDG_RUNTIME_DIR/awl-split.json) for the dock and the picker,
// and asks for changes. The picker (SplitPicker.qml) comes up when an app's maximize button is held,
// or with Super+Alt+F, for the window in front.
Singleton {
	id: root
	readonly property int most: 4
	property var list: [] // [{ id, shown, apps: [{ address, pid, class, title }] }]

	FileView {
		path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/awl-split.json"
		watchChanges: true
		printErrors: false
		onFileChanged: reload()
		onLoaded: {
			try { root.list = JSON.parse(text()); } catch (e) { root.list = []; }
		}
		onLoadFailed: root.list = []
	}

	function bare(address: string): string { return String(address).replace(/^0x/, ""); }
	// the split a window is in, or null
	function of(address: string): var {
		const a = bare(address);
		return list.find(s => s.apps.some(app => bare(app.address) === a)) ?? null;
	}

	// ---- the picker ----
	property bool picking: false
	property string target: "" // the window it is for
	property string targetApp: ""
	property string screen: ""
	// hyprland.lua says which window it is for in $XDG_RUNTIME_DIR/awl-split-pick
	// Read once it has loaded: straight after reload() it still gives what it held before (the
	// window picked last time), which made the first try act on the wrong window
	FileView {
		id: asked
		path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/awl-split-pick"
		printErrors: false
		property bool wanted: false
		onLoaded: if (wanted) { wanted = false; root.picked(text()); }
		onLoadFailed: wanted = false
	}
	function pick(): void {
		asked.wanted = true;
		asked.reload();
	}
	function picked(said: string): void {
		const lines = said.split("\n");
		if (!lines[0]) return;
		target = bare(lines[0]);
		screen = lines[1] || Hyprland.focusedMonitor?.name || "";
		targetApp = lines[2] || "";
		picking = true;
	}
	function close(): void { picking = false; }

	function call(lua: string): void { Quickshell.execDetached(["hyprctl", "eval", lua]); }
	// joins split `id` (0: a new one; -1: out of its split)
	function join(id: int): void {
		if (target !== "") call(`awl_split(${id}, "0x${target}")`);
		picking = false;
	}
	function show(id: int): void { call(`awl_split_show(${id})`); }
	function end(id: int): void { call(`awl_split_end(${id})`); }

	// Where each of n apps goes, in a box of w by h with gap g between: the same as hyprland.lua
	function places(n: int, w: real, h: real, g: real): var {
		const lw = (w - g) / 2, rx = lw + g, rw = w - lw - g, th = (h - g) / 2, by = th + g, bh = h - th - g;
		if (n <= 1) return [Qt.rect(0, 0, lw, h)];
		if (n === 2) return [Qt.rect(0, 0, lw, h), Qt.rect(rx, 0, rw, h)];
		if (n === 3) return [Qt.rect(0, 0, lw, h), Qt.rect(rx, 0, rw, th), Qt.rect(rx, by, rw, bh)];
		return [Qt.rect(0, 0, lw, th), Qt.rect(rx, 0, rw, th), Qt.rect(rx, by, rw, bh), Qt.rect(0, by, lw, bh)];
	}
	function name(cls: string): string {
		const e = Apps.find(cls);
		return e?.name || Apps.nameOf(cls) || "App";
	}
}
