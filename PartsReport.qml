import Quickshell
import Quickshell.Widgets
import QtQuick

// Task Manager's Performance tab: what every part of awl does, what it costs right now (graphics,
// processor, memory), and a switch for those that can be off. scripts/tasks.py measures (its
// "report"); a part drawn by the shell itself can't be told apart from it, and says so.
Item {
	id: root
	property bool shown: false
	property var sample: ({ cpu: 0, memory: { used: 0, total: 1 } })
	property string note: ""
	signal end(pids: var) // asks programs to close
	readonly property var report: sample.report ?? null

	// ---- the parts, in words. on: is it switched on; set: switches it (parts without one stay on)
	readonly property var words: ({
		wallpaper: { name: "Moving wallpaper", icon: "picture", about: () => "Draws your wallpaper's moving scene. Off: a still picture of it.",
			on: () => Settings.wallMoving, set: on => Settings.set("wallMoving", on), always: () => Settings.wallMoving ? false : true },
		hyprland: { name: "Putting it all on screen (Hyprland)", icon: "screen", about: () => "Draws every window and awl onto your screen, again each time something moves. "
			+ (root.moves ? "Your wallpaper moves 30 times a second: with that off, this drops too." : Settings.glassBlur ? "Most of that is the glass blur, below." : "The more there is moving, the more it costs.") },
		blur: { name: "Blur behind the glass", icon: "drop", about: () => "Softens what's behind awl's border and panels. It rests by itself over full screen apps, and in gaming mode.", within: "In Hyprland's number",
			on: () => Settings.glassBlur, set: on => Settings.set("glassBlur", on), always: () => true },
		shell: { name: "awl itself", icon: "window", about: () => "The border, dock, island, start menu, panels and notifications." },
		lyrics: { name: "Desktop lyrics", icon: "lyrics", about: () => "The words of the song playing, " + (Settings.lyricsOver ? "over your apps." : "on your wallpaper."), within: "In awl itself's number",
			on: () => Settings.desktopLyrics, set: on => Settings.set("desktopLyrics", on), always: () => true },
		cleanmic: { name: "Clean mic", icon: "mic", about: () => "Takes noise and this computer's own sound out of your microphone, all the time it's on.",
			on: () => Settings.cleanMic, set: on => Settings.set("cleanMic", on), always: () => true },
		callecho: { name: "Take my echo out of calls", icon: "speaker", about: () => "Waits for a call, then takes your own returning voice out of it.",
			on: () => Settings.callEcho, set: on => Settings.set("callEcho", on), always: () => true },
		duck: { name: "Lowering sounds that overlap", icon: "soundoff", about: () => "Turns music down while a call, a video or a game plays.",
			on: () => Settings.duckAuto, set: on => Settings.set("duckAuto", on), always: () => true },
		lex: { name: Settings.voiceName || "Lex", icon: "spark", about: () => "Voice commands: listens for its name, or while you hold Super+Space.",
			on: () => Settings.voiceOn, set: on => Settings.set("voiceOn", on), always: () => true },
		lexbrain: { name: "Lex's brain (Ollama)", icon: "spark", about: () => "The model that works out what you meant. It starts again when it's needed.", stop: "Stop" },
		replay: { name: "Instant replay (Clipper)", icon: "rewind", about: () => "Records the screen all the time, to keep the last seconds ready to clip.",
			on: () => ClipSettings.get("replay"), set: on => ClipSettings.set("replay", on), always: () => true },
		recording: { name: "Recording the screen (Clipper)", icon: "record", about: () => "A recording is being made now. Stop it from Clipper or the status menu." },
		clipboard: { name: "Clipboard history", icon: "paste", about: () => "Keeps what you copy, for Super+V. Off: nothing new is kept; what's there stays.",
			on: () => Settings.clipHistory, set: on => Settings.set("clipHistory", on), always: () => true },
		files: { name: "Files Plus, keeping its list", icon: "folder", about: () => "Watches your folders so searching, tags and Free up space are quick. Stopped, it starts again with Files Plus or your next login.", stop: "Stop" },
		search: { name: "Quick search", icon: "search", about: () => "A hidden browser kept ready for the start menu's search. Stopped, it starts again when you search.", stop: "Stop" },
		awake: { name: "Keep awake", icon: "coffee", about: () => "Keeps the computer from dimming and sleeping. It costs nothing itself, but the battery lasts less.",
			always: () => true, on: () => root.has("awake"), set: on => Quickshell.execDetached(["qs", "-c", "awl", "ipc", "call", "mode", "awake", on ? "true" : "false"]) },
		privacy: { name: "Microphone and camera dots", icon: "eye", about: () => "Shows when an app listens or watches. Always on, so nothing can do it unseen." },
		helpers: { name: "Small helpers", icon: "gear", about: () => "Drives you plug in, locking before sleep, the lid and power button, Clipper waiting for you." },
		others: { name: "Your other apps", icon: "grid", about: () => {
			const top = (root.costs.others?.top ?? []).filter(t => t.gpu + t.cpu >= 0.5);
			return top.length ? "Busiest: " + top.map(t => t.name + (t.gpu >= 0.5 ? " " + root.percent(t.gpu) + " graphics" : " " + root.percent(t.cpu) + " processor")).join(", ") + ". The Apps tab has them all."
				: "Nothing much going on in them. The Apps tab has them all."; } },
		system: { name: "The system", icon: "cpu", about: () => "Linux's own services: sound, network, sign-in and the like." }
	})
	function wordsFor(id: string): var {
		if (id.startsWith("app:")) {
			const name = id.slice(4);
			return name === "Task Manager" ? { name: name, icon: "gauge", about: () => "This window. It only measures while this tab shows." }
				: name === "Flare" ? { name: name, icon: "globe", about: () => "awl's browser, with its open tabs and any music it plays.", stop: "Close" }
				: { name: name, icon: "window", about: () => "An awl app you have open.", stop: "Close" };
		}
		return words[id] ?? { name: id, icon: "gear", about: () => "" };
	}

	// ---- what they cost: each number is the middle ground of the last few samples, so they don't jump
	property var past: ({}) // id → its last samples
	property var costs: ({})
	property var before: ({}) // id → what it cost when it was last on
	readonly property bool moves: (costs.wallpaper?.gpu ?? 0) > 1
	function has(id: string): bool { return !!report && report.parts.some(p => p.id === id); }
	onReportChanged: {
		if (!report) return;
		const p2 = {}, c = {}, b = Object.assign({}, before);
		for (const p of report.parts) {
			const list = (past[p.id] ?? []).concat([p]).slice(-3);
			p2[p.id] = list;
			const mean = k => list.reduce((s, x) => s + x[k], 0) / list.length;
			c[p.id] = Object.assign({}, p, { cpu: mean("cpu"), gpu: mean("gpu"), memory: p.memory });
			b[p.id] = c[p.id];
		}
		past = p2;
		costs = c;
		before = b;
		if (!hover.hovered || !order.length) arrange();
		else settleRows();
	}
	property string sortBy: "gpu"
	onSortByChanged: arrange()
	// The rows' order, kept while the cursor is over them: nothing moves from under a click
	property var order: []
	HoverHandler { id: hover; target: list }
	function arrange(): void {
		const ids = Object.keys(costs);
		const known = Object.keys(words);
		const by = (a, b) => (costs[b]?.[sortBy] ?? 0) - (costs[a]?.[sortBy] ?? 0) || (costs[b]?.memory ?? 0) - (costs[a]?.memory ?? 0) || known.indexOf(a) - known.indexOf(b);
		const rest = ["others", "system"];
		const isOn = id => { const w = wordsFor(id); return !w.on || w.on(); };
		// switched on without a program of its own (the lyrics, the blur), and switched off: listed too
		const extra = known.filter(id => !ids.includes(id) && words[id].always?.());
		const on = ids.filter(id => !rest.includes(id) && isOn(id)).sort(by).concat(extra.filter(id => isOn(id) && id !== "blur"));
		if (extra.includes("blur") && isOn("blur")) on.splice(on.indexOf("hyprland") + 1, 0, "blur"); // beside what it's part of
		const off = ids.filter(id => !rest.includes(id) && !isOn(id)).concat(extra.filter(id => !isOn(id)));
		order = ["#On now"].concat(on, off.length ? ["#Switched off"].concat(off) : [], ["#Everything else"], rest.filter(id => ids.includes(id)));
	}
	// while the cursor is there: only what's gone goes, and what's new comes at its end
	function settleRows(): void {
		const now = Object.keys(costs);
		const keep = order.filter(id => id.startsWith("#") || now.includes(id) || words[id]?.on);
		const fresh = now.filter(id => !order.includes(id));
		if (keep.length !== order.length || fresh.length) {
			const at = Math.max(1, keep.findIndex((id, i) => i > 0 && id.startsWith("#")));
			order = keep.slice(0, at).concat(fresh, keep.slice(at));
		}
	}

	function mb(bytes: real): string { return bytes >= 1e9 ? (bytes / 1e9).toFixed(1) + " GB" : Math.max(0, Math.round(bytes / 1e6)) + " MB"; }
	function percent(v: real): string { return v < 0.1 ? "0%" : v < 10 ? v.toFixed(1) + "%" : Math.round(v) + "%"; }
	function sum(key: string, theirs: bool): real {
		let s = 0;
		for (const id in costs) if (["others", "system"].includes(id) === theirs) s += costs[id][key];
		return s;
	}

	// ---- the whole computer: how much of it is awl's
	component Total: Rectangle {
		id: total
		property string icon
		property string title
		property string reading
		property string about
		property real awl: 0   // shares of the whole, 0 to 1
		property real rest: 0
		width: (root.width - 20) / 3
		height: 104
		radius: 18
		color: Qt.alpha(Theme.text, 0.06)
		Icon { id: mark; x: 16; y: 15; name: total.icon; size: 18 }
		Text { anchors { left: mark.right; leftMargin: 9; verticalCenter: mark.verticalCenter } text: total.title; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
		Text { anchors { right: parent.right; rightMargin: 16; verticalCenter: mark.verticalCenter } text: total.reading; color: Theme.text; font { pixelSize: 20; weight: Font.Bold } }
		Rectangle {
			id: track
			anchors { left: parent.left; right: parent.right; margins: 16 }
			y: 50
			height: 8
			radius: 4
			color: Qt.alpha(Theme.text, 0.12)
			clip: true
			Rectangle {
				width: track.width * Math.min(1, total.awl + total.rest); height: parent.height; radius: 4
				color: Qt.alpha(Theme.text, 0.4)
				Behavior on width { NumberAnimation { duration: Theme.ms(500); easing.type: Easing.OutCubic } }
			}
			Rectangle {
				width: track.width * Math.min(1, total.awl); height: parent.height; radius: 4
				color: Theme.slider
				Behavior on width { NumberAnimation { duration: Theme.ms(500); easing.type: Easing.OutCubic } }
			}
		}
		Text { anchors { left: parent.left; right: parent.right; margins: 16 } y: 66; wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight; text: total.about; color: Theme.textDim; font.pixelSize: 12 }
	}
	Row {
		id: totals
		spacing: 10
		Total {
			icon: "screen"
			title: "Graphics"
			readonly property var g: root.report
			reading: !g ? "…" : g.gpu === null ? "–" : root.percent(g.gpu)
			awl: root.sum("gpu", false) / 100
			rest: root.sum("gpu", true) / 100
			// a chip running slowly to save power is "busy" for longer with the same work
			readonly property bool slow: !!g && g.clock && g.maxClock && g.clock < g.maxClock * 0.6
			about: !g ? "Measuring…" : `awl and the desktop: ${root.percent(root.sum("gpu", false))}` + (g.clock ? ` · ${g.clock} of ${g.maxClock} MHz` + (slow ? ", so it has room left" : "") : "")
		}
		Total {
			icon: "cpu"
			title: "Processor"
			reading: root.percent(root.sample.cpu)
			awl: root.sum("cpu", false) / 100
			rest: root.sum("cpu", true) / 100
			about: root.report ? `awl and the desktop: ${root.percent(root.sum("cpu", false))}` : "Measuring…"
		}
		Total {
			icon: "memory"
			title: "Memory"
			reading: root.mb(root.sample.memory.used)
			awl: root.sum("memory", false) / root.sample.memory.total
			rest: Math.max(0, root.sample.memory.used / root.sample.memory.total - awl)
			about: root.report ? `awl and the desktop: ${root.mb(root.sum("memory", false))} · of ${root.mb(root.sample.memory.total)}` : "Measuring…"
		}
	}

	// ---- the list
	readonly property real endW: 86 // the switches' and buttons' room
	readonly property real memX: width - endW - 24
	readonly property real cpuX: memX - 92
	readonly property real gpuX: cpuX - 92
	Item {
		id: heads
		anchors { left: parent.left; right: parent.right; top: totals.bottom; topMargin: 8 }
		height: 28
		component Head: Text {
			id: head
			property string by
			readonly property bool mine: root.sortBy === by
			anchors.verticalCenter: parent.verticalCenter
			color: mine ? Theme.text : Theme.textDim
			font { pixelSize: 12; weight: Font.DemiBold }
			MouseArea { anchors.fill: parent; anchors.margins: -6; cursorShape: Qt.PointingHandCursor; onClicked: root.sortBy = head.by }
		}
		Text { x: 8; anchors.verticalCenter: parent.verticalCenter; text: root.note; color: Theme.textDim; font.pixelSize: 12 }
		Head { x: root.gpuX - width; text: "Graphics" + (mine ? " ↓" : ""); by: "gpu" }
		Head { x: root.cpuX - width; text: "Processor" + (mine ? " ↓" : ""); by: "cpu" }
		Head { x: root.memX - width; text: "Memory" + (mine ? " ↓" : ""); by: "memory" }
	}
	property string sure: "" // the row whose button was clicked once
	Timer { id: unsure; interval: 4000; onTriggered: root.sure = "" }
	ListView {
		id: list
		anchors { left: parent.left; right: parent.right; top: heads.bottom; bottom: parent.bottom }
		clip: true
		spacing: 3
		boundsBehavior: Flickable.StopAtBounds
		model: ScriptModel { values: root.order }
		delegate: Item {
			id: row
			required property string modelData
			readonly property bool heading: modelData.startsWith("#")
			readonly property var w: heading ? ({ name: "", icon: "", about: () => "" }) : root.wordsFor(modelData)
			readonly property bool on: !w.on || w.on()
			readonly property var cost: root.costs[modelData] ?? null
			readonly property var was: !on && !cost ? root.before[modelData] ?? null : null
			readonly property bool own: modelData !== "others" && modelData !== "system"
			width: list.width
			height: heading ? 32 : Math.max(54, lines.height + 18)

			Text {
				visible: row.heading
				x: 8
				anchors { bottom: parent.bottom; bottomMargin: 6 }
				text: row.modelData.slice(1)
				color: Theme.textDim
				font { pixelSize: 12; weight: Font.DemiBold; letterSpacing: 0.4 }
			}
			Rectangle {
				visible: !row.heading
				anchors.fill: parent
				radius: 14
				color: Qt.alpha(Theme.text, 0.045)
				Rectangle { // its share of the column it's sorted by, faintly behind it
					readonly property real share: !row.cost ? 0 : root.sortBy === "memory" ? row.cost.memory / root.sample.memory.total : row.cost[root.sortBy] / 100
					width: Math.min(1, share) * parent.width
					height: parent.height
					radius: 14
					visible: width > 14
					color: Qt.alpha(row.own ? Theme.slider : Theme.text, row.own ? 0.22 : 0.08)
					Behavior on width { NumberAnimation { duration: Theme.ms(500); easing.type: Easing.OutCubic } }
				}
			}
			Icon {
				visible: !row.heading
				x: 18
				anchors.verticalCenter: parent.verticalCenter
				name: row.w.icon
				size: 20
				opacity: row.on ? 1 : 0.5
			}
			Column {
				id: lines
				visible: !row.heading
				x: 54
				anchors.verticalCenter: parent.verticalCenter
				width: root.gpuX - 76 - x
				spacing: 2
				Text { width: parent.width; elide: Text.ElideRight; text: row.w.name; color: row.on ? Theme.text : Theme.textDim; font { pixelSize: 14; weight: Font.DemiBold } }
				Text {
					width: parent.width
					wrapMode: Text.Wrap
					text: row.w.about() + (row.was && (row.was.gpu >= 0.5 || row.was.cpu >= 0.5) ? " It used " + [row.was.gpu >= 0.5 ? root.percent(row.was.gpu) + " of the graphics" : "", row.was.cpu >= 0.5 ? root.percent(row.was.cpu) + " of the processor" : ""].filter(t => t).join(" and ") + "." : "")
					color: Theme.textDim
					font.pixelSize: 12
				}
			}
			component Amount: Text {
				visible: !row.heading && row.cost !== null
				anchors.verticalCenter: parent?.verticalCenter
				color: Theme.text
				font { pixelSize: 13; family: "monospace" }
			}
			Amount { x: root.gpuX - width; text: root.report?.gpu === null ? "–" : root.percent(row.cost?.gpu ?? 0); font.bold: (row.cost?.gpu ?? 0) >= 10 }
			Amount { x: root.cpuX - width; text: root.percent(row.cost?.cpu ?? 0); font.bold: (row.cost?.cpu ?? 0) >= 10 }
			Amount { x: root.memX - width; text: root.mb(row.cost?.memory ?? 0) }
			Text {
				visible: !row.heading && row.cost === null
				x: root.memX - width
				anchors.verticalCenter: parent.verticalCenter
				text: !row.on ? "Off" : row.w.within ? row.w.within : row.w.on ? "Not running" : ""
				color: Theme.textDim
				font.pixelSize: 12
			}
			Toggle {
				visible: !row.heading && !!row.w.set
				anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
				on: row.on
				onToggled: on => row.w.set(on)
			}
			Rectangle { // what has no switch, but can be stopped
				visible: !row.heading && !!row.w.stop && row.cost !== null
				readonly property bool sure: root.sure === row.modelData
				anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
				width: stopText.width + 24; height: 30; radius: 15
				color: sure ? Qt.alpha(Theme.danger, stopHit.containsMouse ? 0.45 : 0.3) : Qt.alpha(Theme.text, stopHit.containsMouse ? 0.2 : 0.12)
				Text { id: stopText; anchors.centerIn: parent; text: parent.sure ? "Sure?" : row.w.stop ?? ""; color: parent.sure ? Theme.danger : Theme.text; font.pixelSize: 12 }
				MouseArea {
					id: stopHit
					anchors.fill: parent
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onClicked: {
						if (!parent.sure) { root.sure = row.modelData; unsure.restart(); return; }
						root.sure = "";
						root.end(row.cost.pids);
					}
				}
				Tip { visible: stopHit.containsMouse && !parent.sure; text: row.w.stop === "Close" ? "Closes it. Unsaved work may be lost." : "Stops it for now" }
			}
		}
		Text { visible: !root.report; anchors.centerIn: parent; text: "Measuring…"; color: Theme.textDim; font.pixelSize: 14 }
	}
}
