import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import QtQuick

// Clipper's sound mixer, in the middle of the Record tab's bottom: a strip for each app playing and
// your mic, like a desk's channels: how loud it is right now (a meter), its fader, and an off switch,
// changed while it records. A click on a strip picks it, for the properties on the right (`chose`).
// scripts/clipper-mix.py does the mixing while this is shown; `source` is what the recording takes
// its sound from ("" = the usual sound, if the mixer isn't running). Levels are kept in
// ~/.config/awl/clipper.json ("mix"): 0 to 2, 1 being as it plays.
Item {
	id: root
	property bool recording: false
	property bool running: visible
	property string picked: ""        // the strip picked: its key
	signal chose(key: string)
	readonly property string source: engine.ready ? "awl_clipper_mix" : ""
	readonly property bool ready: engine.ready
	property var list: []
	property string failed: "" // why the mixer couldn't start (details in $XDG_RUNTIME_DIR/awl-clipper-mix.log)
	function prepare(): void {}
	function done(): void {}
	function level(key: string): var { return (ClipSettings.get("mix") ?? {})[key] ?? { v: 1, off: false }; }
	function put(key: string, v: real, off: bool): void {
		const next = Object.assign({}, ClipSettings.get("mix") ?? {});
		next[key] = { v: Math.round(Math.max(0, Math.min(2, v)) * 100) / 100, off: off };
		ClipSettings.set("mix", next);
	}
	function nameOf(s: var): string { return s.key === "mic" ? (s.clean ? "Your mic (clean)" : "Your mic") : s.name; }
	function find(key: string): var { return list.find(s => s.key === key) ?? null; }

	Process {
		id: engine
		property bool ready: false
		command: ["python3", Quickshell.shellPath("scripts/clipper-mix.py")]
		running: root.running
		stdout: SplitParser {
			onRead: line => {
				let m;
				try { m = JSON.parse(line); } catch (e) { return; }
				if (m.t === "ready") engine.ready = true;
				else if (m.t === "failed") root.failed = m.why ?? "";
				else if (m.t === "sources") root.list = m.list;
			}
		}
		onRunningChanged: if (!running) { ready = false; root.list = []; }
	}

	// The head: what it is, and the mic switch
	Text {
		id: head
		x: 14; y: 10
		text: "Mixer"
		color: Theme.text
		font { pixelSize: 13; weight: Font.DemiBold }
	}
	Text {
		anchors { left: head.right; leftMargin: 8; right: micSwitch.left; rightMargin: 10; baseline: head.baseline }
		text: root.failed ? "The mixer couldn't start, so sound is recorded the usual way" : !engine.ready ? "Getting ready…" : root.recording ? "Changes are recorded as you make them" : "Every sound on the computer, each at its own level"
		elide: Text.ElideRight
		color: Theme.textDim
		font.pixelSize: 11
	}
	Row {
		id: micSwitch
		anchors { right: parent.right; rightMargin: 14; verticalCenter: head.verticalCenter }
		spacing: 8
		Text { text: "Record my mic"; color: Theme.text; font.pixelSize: 12; anchors.verticalCenter: parent.verticalCenter }
		Toggle { on: ClipSettings.get("mic"); onToggled: on => ClipSettings.set("mic", on) }
	}

	ListView {
		id: strips
		anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: parent.bottom; leftMargin: 12; rightMargin: 12; topMargin: 10; bottomMargin: 10 }
		orientation: ListView.Horizontal
		spacing: 8
		clip: true
		boundsBehavior: Flickable.StopAtBounds
		model: ScriptModel { values: root.list; objectProp: "key" }
		delegate: Rectangle {
			id: strip
			required property var modelData
			readonly property var lv: root.level(modelData.key)
			readonly property bool picked: root.picked === modelData.key
			width: 82
			height: strips.height
			radius: 12
			color: picked ? Qt.alpha(Theme.slider, 0.18) : pickHover.containsMouse ? AppLook.raised : AppLook.surface
			border { width: picked ? 1 : 0; color: Qt.alpha(Theme.slider, 0.7) }

			// How loud it is now: the loudest of its streams, through its level, as a meter in dB
			readonly property var nodes: (modelData.nodes ?? []).map(id => Pipewire.nodes.values.find(n => n.id === id)).filter(n => n)
			PwObjectTracker { objects: strip.nodes }
			property var peaks: ({})
			readonly property real raw: { let m = 0; for (const k in peaks) m = Math.max(m, peaks[k]); return m; }
			readonly property real loud: lv.off ? 0 : Math.min(1, raw * lv.v)
			readonly property real meter: loud <= 0.001 ? 0 : Math.max(0, Math.min(1, (20 * Math.log10(loud) + 60) / 60))
			property real shownMeter: meter
			Behavior on shownMeter { NumberAnimation { duration: 140 } }
			Repeater {
				model: strip.nodes
				Item {
					required property var modelData
					required property int index
					PwNodePeakMonitor {
						id: peak
						node: parent.modelData
						enabled: root.visible && root.running
						onPeakChanged: { const p = Object.assign({}, strip.peaks); p[parent.index] = peak.peak; strip.peaks = p; }
					}
				}
			}

			MouseArea { id: pickHover; anchors.fill: parent; hoverEnabled: true; onClicked: root.chose(strip.modelData.key) }

			Icon {
				id: mark
				anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 8 }
				name: strip.modelData.key === "mic" ? "mic" : "sound"
				size: 15
			}
			Text {
				id: label
				anchors { left: parent.left; right: parent.right; top: mark.bottom; topMargin: 3; leftMargin: 6; rightMargin: 6 }
				horizontalAlignment: Text.AlignHCenter
				text: root.nameOf(strip.modelData)
				elide: Text.ElideRight
				color: Theme.text
				font.pixelSize: 11
			}

			// The meter and the fader, side by side
			Item {
				id: desk
				anchors { top: label.bottom; bottom: offButton.top; horizontalCenter: parent.horizontalCenter; topMargin: 8; bottomMargin: 8 }
				width: 40
				// meter: green, then amber, then red near the top
				Rectangle {
					id: meterTrack
					x: 4
					width: 7
					height: parent.height
					radius: 3.5
					color: Qt.alpha(Theme.text, 0.1)
					clip: true
					Rectangle {
						anchors.bottom: parent.bottom
						width: parent.width
						height: parent.height * strip.shownMeter
						radius: 3.5
						gradient: Gradient {
							GradientStop { position: 0; color: "#e5484d" }
							GradientStop { position: 0.15; color: Theme.warning }
							GradientStop { position: 0.35; color: Theme.good }
							GradientStop { position: 1; color: Theme.good }
						}
					}
				}
				// fader: 0 at the bottom, as it plays in the middle (the mark), twice as loud at the top
				Item {
					id: fader
					x: 20
					width: 18
					height: parent.height
					opacity: strip.lv.off ? 0.45 : 1
					readonly property real value: strip.lv.v / 2
					Rectangle { anchors.horizontalCenter: parent.horizontalCenter; width: 4; height: parent.height; radius: 2; color: Qt.alpha(Theme.text, 0.14) }
					Rectangle { // filled up to the knob
						anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom }
						width: 4; height: parent.height * fader.value; radius: 2
						color: Theme.slider
					}
					Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: parent.height / 2; width: 12; height: 1; color: Qt.alpha(Theme.text, 0.4) } // as it plays
					Rectangle { // the knob
						anchors.horizontalCenter: parent.horizontalCenter
						y: (1 - fader.value) * (parent.height - height)
						width: 18; height: 10; radius: 4
						color: Theme.text
						border { width: 1; color: Qt.alpha(Theme.ink, 0.4) }
					}
					MouseArea {
						anchors { fill: parent; margins: -6 }
						cursorShape: Qt.SizeVerCursor
						preventStealing: true
						function at(y: real): real { return Math.max(0, Math.min(1, 1 - (y - 6 - 5) / (fader.height - 10))); }
						onPressed: m => { root.chose(strip.modelData.key); root.put(strip.modelData.key, at(m.y) * 2, false); }
						onPositionChanged: m => { if (pressed) root.put(strip.modelData.key, at(m.y) * 2, false); }
						onDoubleClicked: root.put(strip.modelData.key, 1, false) // back to as it plays
						onWheel: w => root.put(strip.modelData.key, strip.lv.v + (w.angleDelta.y > 0 ? 0.05 : -0.05), false)
					}
				}
			}

			// The level, and a click turns it off or back on
			Rectangle {
				id: offButton
				anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 8 }
				width: parent.width - 16; height: 22; radius: 11
				color: strip.lv.off ? Qt.alpha("#e5484d", 0.3) : offPress.containsMouse ? AppLook.raised : "transparent"
				border { width: 1; color: Qt.alpha(Theme.text, 0.2) }
				Text { anchors.centerIn: parent; text: strip.lv.off ? "Off" : Math.round(strip.lv.v * 100) + "%"; color: Theme.text; font.pixelSize: 11 }
				MouseArea { id: offPress; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.put(strip.modelData.key, strip.lv.v, !strip.lv.off) }
			}
		}
		Text {
			anchors.verticalCenter: parent.verticalCenter
			visible: engine.ready && root.list.length === 0
			width: parent.width
			wrapMode: Text.Wrap
			text: "Nothing is playing. Apps show up here as they play sound" + (ClipSettings.get("mic") ? "." : ", and your mic when Record my mic is on.")
			color: Theme.textDim
			font.pixelSize: 12
		}
	}
}
