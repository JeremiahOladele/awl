pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Clipper's settings (~/.config/awl/clipper.json), shared by the shell, Clipper's review window and
// Config. scripts/clipper.py reads the same file each time it records.
Singleton {
	id: root
	readonly property var defaults: ({ fps: 60, kbps: 0, cursor: true, format: "png", replay: true, replaySeconds: 30, replayFps: 30, replayMic: false, discordMB: 20,
		mic: false, sound: true, quality: "native", presets: [], pictures: "~/Pictures/Clipper", videos: "~/Videos/Clipper",
		// kept out of recordings (the recorder takes what is on the screen, so they're kept off it then)
		hideIsland: false, hideNotes: true, hideMicPopup: false, hideRecDot: false,
		// the Record tab's camera, put into recordings: on, shape (box, rounded, circle), its width as a
		// share of what is recorded, and where its middle is (shares across and down)
		camOn: false, camShape: "rounded", camSize: 0.25, camX: 0.5, camY: 0.5 })
	property var s: Object.assign({}, defaults)
	function get(key: string): var { return s[key] ?? defaults[key]; }
	function set(key: string, value: var): void {
		const next = Object.assign({}, s);
		next[key] = value;
		s = next;
		file.setText(JSON.stringify(s, null, 1) + "\n");
	}
	FileView {
		id: file
		path: Quickshell.env("HOME") + "/.config/awl/clipper.json"
		watchChanges: true
		printErrors: false
		blockLoading: true
		onFileChanged: reload()
		onLoaded: { try { root.s = Object.assign({}, root.defaults, JSON.parse(text())); } catch (e) {} }
	}

	// The qualities to pick from: each height up to the screen's own, then Discord, then your presets.
	function heights(screenHeight: int): var {
		return [144, 240, 360, 480, 720, 1080, 1440, 2160, 2880, 4320].filter(h => h < screenHeight);
	}
	function qualities(screenHeight: int): var {
		const out = heights(screenHeight).map(h => ({ key: String(h), name: h + "p", about: "" }));
		out.push({ key: "native", name: screenHeight + "p", about: "Your screen's own" });
		out.push({ key: "discord", name: "Discord", about: `Kept under ${get("discordMB")} MB to send` });
		for (const p of get("presets")) out.push({ key: "preset:" + p.id, name: p.name, about: (p.height ? p.height + "p" : "Screen") + " · " + p.fps + " fps" + (p.kbps ? " · " + (p.kbps / 1000).toFixed(1) + " Mb/s" : "") });
		return out;
	}
	function qualityName(key: string, screenHeight: int): string {
		return qualities(screenHeight).find(q => q.key === key)?.name ?? (screenHeight + "p");
	}
}
