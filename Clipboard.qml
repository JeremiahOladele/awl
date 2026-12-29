pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import QtQuick

// The clipboard (Super+V, start menu › Clipboard), like Windows' Win+V: what was copied, and emoji,
// symbols and kaomoji. scripts/clipboard.py keeps the history while the shell runs. Picking something
// puts it on the clipboard and pastes it into the window that was in front (Ctrl+V, or Ctrl+Shift+V
// in a terminal). ClipboardPanel.qml is what it looks like.
Singleton {
	id: root
	readonly property string script: Quickshell.shellPath("scripts/clipboard.py")
	readonly property string home: Quickshell.env("HOME")
	readonly property string dataDir: (Quickshell.env("XDG_DATA_HOME") || home + "/.local/share") + "/awl/clipboard"
	readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || home + "/.local/state") + "/awl"

	property int tab: 0  // 0 clipboard, 1 emoji, 2 symbols, 3 kaomoji

	property string note: ""
	function say(text: string): void { note = text; quiet.restart(); }
	Timer { id: quiet; interval: 3000; onTriggered: root.note = "" }

	// ---------------------------------------------------------------- the history
	property bool started: false
	readonly property bool keeping: started && Settings.clipHistory // off: nothing new is kept, what was stays
	function start(): void { started = true; }
	onKeepingChanged: keeper.running = keeping
	Process {
		id: keeper
		command: ["python3", root.script, "watch"]
		stdinEnabled: true
		stdout: SplitParser { onRead: line => { if (line.includes('"changed"')) history.reload(); } }
		onExited: if (root.keeping) again.start()
	}
	Timer { id: again; interval: 3000; onTriggered: if (root.keeping) keeper.running = true }
	function send(m: var): void {
		if (keeper.running) keeper.write(JSON.stringify(m) + "\n");
		else if (!keeping) say("The clipboard's history is off: turn it on in Task Manager › Performance.");
	}

	property var items: []
	FileView {
		id: history
		path: root.dataDir + "/history.json"
		printErrors: false
		onLoaded: { try { root.items = JSON.parse(text()); } catch (e) {} }
	}
	// Pinned ones first, then the newest
	readonly property var sorted: items.filter(i => i.pinned).concat(items.filter(i => !i.pinned))
	function blob(item: var): string { return "file://" + dataDir + "/" + item.blob; }

	function pin(item: var): void { send({ do: "pin", id: item.id, on: !item.pinned }); }
	function remove(item: var): void { send({ do: "delete", id: item.id }); }
	function clearAll(): void { send({ do: "clear" }); }

	// ---------------------------------------------------------------- pasting
	// The window that was in front when the clipboard opened: where things get pasted
	property string target: ""
	property bool targetTerminal: false
	readonly property var terminals: ["alacritty", "kitty", "foot", "footclient", "org.wezfurlong.wezterm", "com.mitchellh.ghostty",
		"org.kde.konsole", "konsole", "gnome-terminal-server", "org.gnome.Console", "xterm", "awl-terminal", "terminator", "tilix"]
	function aim(): void {
		// The start menu has the keyboard by now, so Hyprland has no window in front: the last one used it is
		const w = ToplevelManager.activeToplevel ?? Windows.ordered[0] ?? null;
		const h = w ? Hyprland.toplevels.values.find(t => t.wayland === w) : null;
		const address = h && !Windows.isMinimized(w) ? String(h.address ?? "") : "";
		target = address ? (address.startsWith("0x") ? address : "0x" + address) : "";
		targetTerminal = terminals.includes(String(w?.appId ?? "").toLowerCase());
	}
	function sendPaste(): void {
		if (!target) return;
		const mods = targetTerminal ? "CTRL SHIFT" : "CTRL";
		Quickshell.execDetached(["hyprctl", "dispatch", `hl.dsp.send_shortcut({ mods = "${mods}", key = "V", window = "address:${target}" })`]);
	}
	Timer { id: pasteSoon; interval: 140; onTriggered: root.sendPaste() }

	// Something from the history: on the clipboard, then into the window (copyOnly: just on the clipboard)
	function use(item: var, copyOnly: bool): void {
		send({ do: "copy", id: item.id });
		if (copyOnly || !target) { say(item.kind === "image" ? "Picture copied" : item.kind === "files" ? "Files copied" : "Copied"); return; }
		Ui.closeMenu();
		pasteSoon.restart();
	}
	// An emoji, symbol or kaomoji: typed into the window, the clipboard left as it was
	function insert(text: string, copyOnly: bool): void {
		used(text);
		if (copyOnly || !target) {
			send({ do: "text", text: text });
			say("Copied " + text);
			return;
		}
		// The start menu holds the keyboard while it is open, so it closes first
		Ui.closeMenu();
		send({ do: "text", text: text, restore: true });
		pasteSoon.restart();
	}

	// ---------------------------------------------------------------- emoji, symbols, kaomoji
	function json(path: string): var {
		const f = Qt.createQmlObject('import Quickshell.Io; FileView { blockLoading: true; printErrors: false }', root);
		f.path = Quickshell.shellPath(path);
		let v = null;
		try { v = JSON.parse(f.text()); } catch (e) {}
		f.destroy();
		return v;
	}
	property var emojiData: null
	property var symbolData: null
	property var kaomojiData: null
	function loadPickers(): void {
		if (!emojiData) emojiData = json("data/emoji.json") ?? { categories: [], emoji: [] };
		if (!symbolData) symbolData = json("data/symbols.json") ?? [];
		if (!kaomojiData) kaomojiData = json("data/kaomoji.json") ?? [];
	}

	// Skin tone for the emoji that have them: 0 none, 1–5 light to dark
	property int tone: 0
	readonly property var tones: ["", "\u{1F3FB}", "\u{1F3FC}", "\u{1F3FD}", "\u{1F3FE}", "\u{1F3FF}"]
	function toned(e: var): string {
		if (!e.t || tone === 0) return e.e;
		const first = String.fromCodePoint(e.e.codePointAt(0));
		let rest = e.e.slice(first.length);
		if (rest.startsWith("\uFE0F")) rest = rest.slice(1);
		return first + tones[tone] + rest;
	}

	function untoned(text: string): string {
		let s = text;
		for (const t of tones.slice(1)) s = s.split(t).join("");
		return s;
	}

	// The ones used lately, shown first
	property var recent: []
	function used(text: string): void {
		recent = [text].concat(recent.filter(r => r !== text)).slice(0, 24);
		remember();
	}
	FileView {
		id: picks
		path: root.stateDir + "/clipboard.json"
		printErrors: false
		blockLoading: true
		onLoaded: {
			let m; try { m = JSON.parse(text()); } catch (e) { return; }
			root.recent = m.recent ?? [];
			root.tone = m.tone ?? 0;
			root.tab = m.tab ?? 0;
		}
	}
	function remember(): void { saveLater.restart(); }
	onToneChanged: remember()
	onTabChanged: remember()
	Timer {
		id: saveLater
		interval: 800
		onTriggered: Quickshell.execDetached(["sh", "-c", 'mkdir -p "$(dirname "$1")" && printf "%s" "$2" > "$1"', "sh", picks.path,
			JSON.stringify({ recent: root.recent, tone: root.tone, tab: root.tab })])
	}

	// ---------------------------------------------------------------- words
	function ago(ms: real): string {
		const s = (Date.now() - ms) / 1000;
		if (s < 45) return "just now";
		if (s < 3600) return Math.round(s / 60) + " min ago";
		if (s < 86400) return Math.round(s / 3600) + " h ago";
		const d = new Date(ms);
		return s < 7 * 86400 ? d.toLocaleDateString(Qt.locale(), "dddd") : d.toLocaleDateString(Qt.locale(), "d MMM");
	}
	function nameOf(path: string): string { return path.slice(path.lastIndexOf("/") + 1); }
}
