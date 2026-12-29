import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import QtQuick

// Task Manager: what's running, as the apps people know, with how much of the processor and memory
// each takes; switch to one, or end it. Performance says what each part of awl does and costs, and
// switches it off (PartsReport.qml). scripts/tasks.py reads
// the programs and ends them; only your own programs can be ended, and never the desktop itself.
AwlWindow {
	id: root
	canSplit: true
	title: "Task Manager"

	property int page: 0
	property var sample: ({ cpu: 0, cores: 1, memory: { used: 0, total: 1 }, groups: [] })
	property string sortBy: "memory" // or "cpu", "name"
	property var open: ({})           // rows showing their programs, by name
	property var asked: ({})          // rows that were asked to end: when, to offer Force end
	property string note: ""          // what just happened
	property string sure: ""          // the row whose End was clicked once (the list is remade every sample)
	Timer { id: unsure; interval: 4000; onTriggered: root.sure = "" }

	readonly property var kinds: [
		{ id: "app", name: "Apps" },
		{ id: "background", name: "Background" },
		{ id: "awl", name: "awl" },
		{ id: "system", name: "The system" }
	]
	function key(g: var): string { return g.kind + ":" + g.name + (g.kind === "background" || g.kind === "system" ? ":" + g.id : ""); }
	readonly property var rows: {
		const want = field.text.trim().toLowerCase();
		const list = sample.groups.filter(g => !want || g.name.toLowerCase().includes(want) || g.procs.some(p => p.name.toLowerCase().includes(want) || String(p.pid) === want));
		const order = sortBy === "cpu" ? (a, b) => b.cpu - a.cpu || b.memory - a.memory
			: sortBy === "name" ? (a, b) => a.name.localeCompare(b.name) : (a, b) => b.memory - a.memory;
		const out = [];
		for (const k of kinds) {
			const these = list.filter(g => g.kind === k.id).sort(order);
			if (!these.length) continue;
			out.push({ heading: true, name: k.name, count: these.length });
			for (const g of these) {
				out.push(g);
				if (open[key(g)]) for (const p of g.procs) out.push({ proc: true, group: g, p: p });
			}
		}
		return out;
	}

	function mb(bytes: real): string {
		return bytes >= 1e9 ? (bytes / 1e9).toFixed(1) + " GB" : bytes >= 1e6 ? Math.round(bytes / 1e6) + " MB" : Math.max(0, Math.round(bytes / 1e3)) + " KB";
	}
	function percent(v: real): string { return v < 0.1 ? "0%" : v < 10 ? v.toFixed(1) + "%" : Math.round(v) + "%"; }
	function end(g: var, force: bool): void {
		const pids = g.proc ? [g.p.pid] : g.roots ?? [g.id];
		tell({ k: "end", pids: pids, force: force });
		if (!g.proc) { const a = Object.assign({}, asked); a[key(g)] = Date.now(); asked = a; }
	}
	function switchTo(g: var): void {
		if (!g.window) return;
		Quickshell.execDetached(["hyprctl", "dispatch", `hl.dsp.focus({ window = "address:${g.window}" })`]);
	}
	function tell(m: var): void { if (engine.running) engine.write(JSON.stringify(m) + "\n"); }

	Process {
		id: engine
		running: true
		stdinEnabled: true
		command: ["python3", Quickshell.shellPath("scripts/tasks.py"), "serve"]
		stdout: SplitParser {
			onRead: line => {
				let m;
				try { m = JSON.parse(line); } catch (e) { return; }
				if (m.t === "tasks") root.sample = m;
				else if (m.t === "ended") {
					root.note = m.refused.length && !m.pids.length ? "That can't be ended from here: it's part of the system, or not yours."
						: m.force ? "Ended." : "Asked it to close.";
					quiet.restart();
				}
			}
		}
	}
	Timer { id: quiet; interval: 4000; onTriggered: root.note = "" }
	// out of sight (minimized), it looks less often
	readonly property bool seen: root.Window.window ? root.Window.window.visible && root.Window.window.active || hover.hovered : true
	HoverHandler { id: hover }
	onSeenChanged: tell({ k: seen ? "watch" : "rest" })
	onPageChanged: tell({ k: "report", on: page === 1 })

	// ---- the top: tabs, and the whole computer at a glance
	Item {
		id: top
		anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 24; rightMargin: 24 }
		height: 60
		Tabs {
			id: tabs
			anchors.centerIn: parent
			width: tabs.tabs.length * 120 // Tabs draws 120 a tab
			tabs: [{ name: "Apps", icon: "grid" }, { name: "Performance", icon: "gauge" }]
			current: root.page
			onCurrentChanged: root.page = current
		}
		Column {
			anchors { left: parent.left; verticalCenter: parent.verticalCenter }
			width: Math.max(0, (top.width - tabs.width) / 2 - 24)
			visible: width > 90
			spacing: 2
			Text { width: parent.width; elide: Text.ElideRight; text: "Processor " + root.percent(root.sample.cpu); color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
			Text {
				width: parent.width
				elide: Text.ElideRight
				text: "Memory " + root.mb(root.sample.memory.used) + " of " + root.mb(root.sample.memory.total)
				color: Theme.textDim
				font.pixelSize: 12
			}
		}
		Field {
			id: field
			visible: root.page === 0
			anchors { right: parent.right; verticalCenter: parent.verticalCenter }
			width: Math.max(110, Math.min(230, (top.width - tabs.width) / 2 - 24))
			height: 36
			hint: "Find an app"
			icon: "search"
		}
	}

	// ---- Apps
	Item {
		id: appsPage
		visible: root.page === 0
		// the numbers' right edges: room for the buttons after them, the rest for the name
		readonly property real memX: width - Math.max(150, Math.min(220, width * 0.2))
		readonly property real cpuX: memX - Math.max(90, Math.min(130, width * 0.13))
		anchors { left: parent.left; right: parent.right; top: top.bottom; bottom: parent.bottom; leftMargin: 20; rightMargin: 20; bottomMargin: 16; topMargin: 6 }

		// column headings, which sort
		Item {
			id: heads
			width: parent.width
			height: 30
			component Head: Text {
				id: head
				property string by
				color: root.sortBy === by ? Theme.text : Theme.textDim
				font { pixelSize: 12; weight: Font.DemiBold }
				MouseArea { anchors.fill: parent; anchors.margins: -6; cursorShape: Qt.PointingHandCursor; onClicked: root.sortBy = head.by }
			}
			Head { x: 68; anchors.verticalCenter: parent.verticalCenter; text: "Name"; by: "name" }
			Head { x: appsPage.cpuX - width; anchors.verticalCenter: parent.verticalCenter; text: "Processor" + (root.sortBy === "cpu" ? " ↓" : ""); by: "cpu" }
			Head { x: appsPage.memX - width; anchors.verticalCenter: parent.verticalCenter; text: "Memory" + (root.sortBy === "memory" ? " ↓" : ""); by: "memory" }
		}
		Text {
			visible: root.note !== ""
			anchors { right: parent.right; verticalCenter: heads.verticalCenter }
			text: root.note
			color: Theme.textDim
			font.pixelSize: 12
		}

		ListView {
			id: list
			anchors { left: parent.left; right: parent.right; top: heads.bottom; bottom: parent.bottom }
			clip: true
			spacing: 2
			boundsBehavior: Flickable.StopAtBounds
			model: ScriptModel { values: root.rows }
			delegate: Item {
				id: row
				required property var modelData
				readonly property bool heading: modelData.heading === true
				readonly property bool proc: modelData.proc === true
				readonly property var g: proc ? modelData.group : modelData
				readonly property string k: heading ? "" : root.key(g)
				readonly property bool asked: !heading && !proc && root.asked[k] !== undefined && Date.now() - root.asked[k] > 3000
				readonly property bool sure: !heading && root.sure === (proc ? "p:" + modelData.p.pid : k)
				width: list.width
				height: heading ? 34 : proc ? 34 : 50

				Text {
					visible: row.heading
					x: 8
					anchors.bottom: parent.bottom
					anchors.bottomMargin: 6
					text: row.heading ? row.modelData.name + " (" + row.modelData.count + ")" : ""
					color: Theme.textDim
					font { pixelSize: 12; weight: Font.DemiBold; letterSpacing: 0.4 }
				}
				Rectangle {
					visible: !row.heading
					anchors.fill: parent
					radius: 14
					color: Qt.alpha(Theme.text, over.containsMouse ? 0.09 : row.proc ? 0.02 : 0.045)
				}
				MouseArea {
					id: over
					visible: !row.heading
					anchors.fill: parent
					hoverEnabled: true
					cursorShape: row.proc ? Qt.ArrowCursor : Qt.PointingHandCursor
					onClicked: {
						if (row.proc) return;
						const o = Object.assign({}, root.open);
						if (o[row.k]) delete o[row.k]; else o[row.k] = true;
						root.open = o;
					}
					onDoubleClicked: if (!row.proc) root.switchTo(row.g)
				}
				// the app: an arrow when it has several programs, its picture and name
				Icon {
					visible: !row.heading && !row.proc && row.g.procs.length > 1
					x: 10
					anchors.verticalCenter: parent.verticalCenter
					name: root.open[row.k] ? "down" : "right"
					size: 14
					color: Theme.textDim
				}
				Item {
					id: pic
					visible: !row.heading && !row.proc
					x: 28
					anchors.verticalCenter: parent.verticalCenter
					width: 28
					height: 28
					readonly property string image: row.heading || row.proc ? "" : Apps.icon(row.g.icon || "")
					IconImage { anchors.fill: parent; source: pic.image; visible: pic.image !== "" }
					Rectangle {
						visible: pic.image === ""
						anchors.fill: parent
						radius: 9
						color: Qt.alpha(Theme.text, 0.12)
						Text { anchors.centerIn: parent; text: row.heading ? "" : (row.g.name || "?").charAt(0).toUpperCase(); color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
					}
				}
				Column {
					visible: !row.heading
					x: row.proc ? 66 : 68
					anchors.verticalCenter: parent.verticalCenter
					width: appsPage.cpuX - 70 - x
					spacing: 1
					Text {
						width: parent.width
						elide: Text.ElideRight
						text: row.heading ? "" : row.proc ? row.modelData.p.name + "  ·  " + row.modelData.p.pid : row.g.name
						color: row.proc ? Theme.textDim : Theme.text
						font { pixelSize: row.proc ? 12 : 14; weight: row.proc ? Font.Normal : Font.DemiBold }
					}
					Text {
						visible: !row.proc && !row.heading
						width: parent.width
						elide: Text.ElideRight
						text: row.heading || row.proc ? "" : (row.asked ? "Not closing? Use Force end." : row.g.title ? row.g.title
							: row.g.procs.length > 1 ? row.g.procs.length + " programs" : "")
						color: row.asked ? Theme.warning : Theme.textDim
						font.pixelSize: 11
					}
				}
				Text {
					visible: !row.heading
					x: appsPage.cpuX - width
					anchors.verticalCenter: parent.verticalCenter
					text: row.heading ? "" : root.percent(row.proc ? row.modelData.p.cpu : row.g.cpu)
					color: Theme.text
					font { pixelSize: 13; family: "monospace" }
				}
				Text {
					visible: !row.heading
					x: appsPage.memX - width
					anchors.verticalCenter: parent.verticalCenter
					text: row.heading ? "" : root.mb(row.proc ? row.modelData.p.memory : row.g.memory)
					color: Theme.text
					font { pixelSize: 13; family: "monospace" }
				}
				// switch to it, and end it (a second click to be sure)
				Row {
					visible: !row.heading && (over.containsMouse || row.sure || row.asked || goHit.containsMouse || endHit.containsMouse)
					anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
					spacing: 6
					Rectangle {
						visible: !row.proc && !row.heading && row.g.window !== ""
						width: goText.width + 24; height: 30; radius: 15
						color: Qt.alpha(Theme.text, goHit.containsMouse ? 0.18 : 0.1)
						Text { id: goText; anchors.centerIn: parent; text: "Switch to"; color: Theme.text; font.pixelSize: 12 }
						MouseArea { id: goHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.switchTo(row.g) }
					}
					Rectangle {
						readonly property bool can: !row.heading && row.g.endable
						visible: can
						width: endText.width + 24; height: 30; radius: 15
						color: row.sure || row.asked ? Qt.alpha(Theme.danger, endHit.containsMouse ? 0.45 : 0.3) : Qt.alpha(Theme.text, endHit.containsMouse ? 0.18 : 0.1)
						Text {
							id: endText
							anchors.centerIn: parent
							text: row.asked ? "Force end" : row.sure ? "Sure? Click again" : "End"
							color: row.sure || row.asked ? Theme.danger : Theme.text
							font.pixelSize: 12
						}
						MouseArea {
							id: endHit
							anchors.fill: parent
							hoverEnabled: true
							cursorShape: Qt.PointingHandCursor
							onClicked: {
								if (row.asked) { root.end(row.proc ? row.modelData : row.g, true); return; }
								if (!row.sure) { root.sure = row.proc ? "p:" + row.modelData.p.pid : row.k; unsure.restart(); return; }
								root.sure = "";
								root.end(row.proc ? row.modelData : row.g, false);
							}
						}
						Tip { visible: endHit.containsMouse && !row.sure && !row.asked; text: row.proc ? "Ends this program" : "Closes the app and everything it started. Unsaved work may be lost." }
					}
				}
			}
			Text {
				visible: root.rows.length === 0
				anchors.centerIn: parent
				text: field.text ? "Nothing running called “" + field.text + "”" : "Looking…"
				color: Theme.textDim
				font.pixelSize: 14
			}
		}
	}

	// ---- Performance: what every part of awl costs, each with its switch
	PartsReport {
		visible: root.page === 1
		shown: root.page === 1
		sample: root.sample
		note: root.note
		onEnd: pids => root.tell({ k: "end", pids: pids, force: false })
		anchors { left: parent.left; right: parent.right; top: top.bottom; bottom: parent.bottom; leftMargin: 20; rightMargin: 20; bottomMargin: 16; topMargin: 6 }
	}
}
