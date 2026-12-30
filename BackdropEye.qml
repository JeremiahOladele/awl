import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import QtQuick

// Looks at what is behind awl's panels on one screen while any is out, for Backdrop.qml. It lays out a
// tiny picture of the screen, the wallpaper with the windows on it in their places, and reads how
// bright it is under each panel. Not a picture of the screen itself: the panels would be in that, and
// Hyprland says "the screen is being shared" for it, which hides the mic and camera dots.
// It looks as a panel comes out, when windows change, and once a second for what moves.
Item {
	id: root
	required property ShellScreen screen
	property var panels: [] // what's out: rects, in shares of the screen
	property rect dock: Qt.rect(0, 0, 0, 0) // the dock, when it shows, the same way
	readonly property bool looking: panels.length > 0
	readonly property int across: 96
	readonly property int down: Math.max(1, Math.round(96 * screen.height / Math.max(1, screen.width)))
	width: across
	height: down
	x: -width - 100 // off the screen: only read
	property var seen: [] // how bright each spot is, 0 to 1, in halves of `across` and `down`
	// What it was seen with: the same windows and wallpaper as last time look the same, near enough to
	// go by until the new picture is in
	property string seenWith: ""
	readonly property string scenery: windows.map(t => t.address).join() + "|" + (Wallpapers.current?.id ?? "")

	onLookingChanged: {
		if (looking) {
			if (seenWith === scenery) judge();
			return;
		}
		Backdrop.brightness = -1;
		Backdrop.thicker = 0;
		if (Backdrop.picture === held) Backdrop.picture = null;
	}
	Component.onDestruction: if (Backdrop.picture === held) { Backdrop.picture = null; Backdrop.brightness = -1; Backdrop.thicker = 0; }
	onPanelsChanged: if (looking && seenWith === scenery && !again.running) again.start() // as it comes out, more is under it
	Timer { id: again; interval: 50; onTriggered: root.judge() }

	// ---- The picture ----
	readonly property var windows: {
		if (!looking) return [];
		const w = screen.width, h = screen.height;
		const box = t => { const o = t.lastIpcObject; return o?.at && o?.size ? Qt.rect(o.at[0] - screen.x, o.at[1] - screen.y, o.size[0], o.size[1]) : Qt.rect(0, 0, 0, 0); };
		const rank = t => { const o = t.lastIpcObject; return (o?.fullscreen ? 2e6 : o?.floating ? 1e6 : 0) - (o?.focusHistoryID ?? 0); };
		const all = (Hyprland.monitorFor(screen)?.activeWorkspace?.toplevels.values ?? []).filter(t => t.wayland).map(t => ({ t: t, b: box(t), r: rank(t) }))
			.filter(o => o.b.width > 0 && o.b.x < w && o.b.x + o.b.width > 0 && o.b.y < h && o.b.y + o.b.height > 0).sort((a, b) => a.r - b.r);
		// none under one that covers them (awl's own are see-through)
		for (let i = all.length - 1; i > 0; i--) {
			const b = all[i].b, own = String(all[i].t.lastIpcObject?.class ?? "").startsWith("awl-");
			if (!own && all.slice(0, i).every(o => b.x <= Math.max(0, o.b.x) && b.y <= Math.max(0, o.b.y) && b.x + b.width >= Math.min(w, o.b.x + o.b.width) && b.y + b.height >= Math.min(h, o.b.y + o.b.height))) return all.slice(i).map(o => o.t);
		}
		return all.map(o => o.t);
	}
	onWindowsChanged: if (looking) soon.restart()
	Item {
		id: scene
		width: root.across
		height: root.down
		clip: true
		Rectangle { anchors.fill: parent; color: "black" }
		Image {
			anchors.fill: parent
			readonly property var w: Wallpapers.current
			source: root.looking && w ? "file://" + (w.picture || w.still || w.thumb || "") : ""
			sourceSize.width: 384
			mipmap: true
			fillMode: Image.PreserveAspectCrop
			onStatusChanged: if (status === Image.Ready) soon.restart()
		}
		Repeater {
			id: shots
			model: ScriptModel { values: root.windows }
			ScreencopyView {
				id: shot
				required property var modelData
				readonly property var o: modelData.lastIpcObject
				readonly property real k: root.across / root.screen.width
				z: root.windows.indexOf(modelData)
				x: ((o?.at?.[0] ?? 0) - root.screen.x) * k
				y: ((o?.at?.[1] ?? 0) - root.screen.y) * k
				width: (o?.size?.[0] ?? 0) * k
				height: (o?.size?.[1] ?? 0) * k
				captureSource: modelData.wayland
				onHasContentChanged: if (hasContent) soon.restart()
			}
		}
	}
	Timer { // new pictures of the windows, then a look
		interval: 1000
		repeat: true
		running: root.looking
		onTriggered: {
			for (let i = 0; i < shots.count; i++) { const s = shots.itemAt(i); if (s?.hasContent) s.captureFrame(); }
			later.restart();
		}
	}
	Timer { id: later; interval: 60; onTriggered: root.look() }
	Timer { id: soon; interval: 16; onTriggered: root.look() }

	// ---- Reading it ----
	property var kept: null // the grab, for as long as its picture shows
	function look(): void {
		if (!looking) return;
		// not before every window's picture is in, or the wallpaper would answer for them
		for (let i = 0; i < shots.count; i++) if (!shots.itemAt(i)?.hasContent && !overdue.done) { if (!overdue.running) overdue.start(); return; }
		scene.grabToImage(got => {
			if (!root.looking) return;
			held.source = got.url;
			root.kept = got;
		}, Qt.size(across, down));
	}
	Timer { id: overdue; property bool done: false; interval: 300; onTriggered: { done = true; root.look(); done = false; } } // one never came
	Image {
		id: held
		width: root.across
		height: root.down
		cache: false
		onStatusChanged: if (status === Image.Ready) { pad.read(); Backdrop.picture = held; }
	}
	Canvas {
		id: pad
		width: root.across
		height: root.down
		renderStrategy: Canvas.Immediate
		renderTarget: Canvas.Image
		onAvailableChanged: if (available && held.status === Image.Ready) read()
		function read(): void {
			const ctx = available ? getContext("2d") : null;
			if (!ctx) return;
			ctx.clearRect(0, 0, width, height);
			ctx.drawImage(held, 0, 0, width, height);
			const d = ctx.getImageData(0, 0, width, height).data, w = Math.floor(width / 2), h = Math.floor(height / 2), out = [];
			for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
				let sum = 0;
				for (const at of [0, 4, width * 4, width * 4 + 4]) {
					const i = (y * 2 * width + x * 2) * 4 + at;
					sum += 0.299 * d[i] + 0.587 * d[i + 1] + 0.114 * d[i + 2];
				}
				out.push(sum / 1020);
			}
			root.seen = out;
			root.seenWith = root.scenery;
			root.judge();
		}
	}
	// The spots under these, dark to bright
	function under(rects: var): var {
		const w = Math.floor(across / 2), h = Math.floor(down / 2), out = [];
		for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
			const px = (x + 0.5) / w, py = (y + 0.5) / h;
			if (rects.some(r => px >= r.x && px < r.x + r.width && py >= r.y && py < r.y + r.height)) out.push(seen[y * w + x]);
		}
		return out.sort((a, b) => a - b);
	}
	function judge(): void {
		if (!looking || !seen.length || seenWith !== scenery) return;
		const spots = under(panels);
		if (!spots.length) return;
		const mean = spots.reduce((a, b) => a + b, 0) / spots.length;
		// a small change isn't one: the writing shouldn't go back and forth
		if (Backdrop.brightness < 0 || Math.abs(mean - Backdrop.brightness) > 0.06) Backdrop.brightness = mean;
		// How strong the glass must be for the writing to show on the least fitting spots, a few left out
		const light = Theme.light, base = Theme.base, own = 0.299 * base.r + 0.587 * base.g + 0.114 * base.b;
		const need = at => {
			if (!at.length) return 0;
			const worst = at[Math.floor((at.length - 1) * (light ? 0.1 : 0.9))], goal = light ? 0.58 : 0.5;
			if (light ? worst >= goal : worst <= goal) return 0;
			return Math.min(0.75, Math.abs(worst - goal) / Math.max(0.05, Math.abs(worst - own)));
		};
		let most = need(spots);
		// the dock lies on the wallpaper, and was right for it: only if the writing changed
		if (dock.width > 0 && light !== Theme.lightAlone) most = Math.max(most, need(under([dock])));
		if (Math.abs(most - Backdrop.thicker) > 0.03) Backdrop.thicker = most;
	}
}
