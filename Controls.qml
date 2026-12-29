import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import Quickshell.Hyprland
import QtQuick

// Volume and brightness. Slides out of the middle of the right border when the cursor is pressed
// against the screen edge there. `glass` is the shape the border grows to hold it. A click on the
// speaker knob opens the mixer: every sound channel, side by side.
Item {
	id: root
	property bool touched: false // cursor is against the middle of the screen edge
	property bool near: false    // cursor is on the border beside the sliders
	property bool dragging: false // a slider in the mixer is held
	readonly property bool held: volume.pressed || light.pressed || dragging || pull.pressed
	property bool blocked: false // the side panel is out: stay in the border
	signal pulled // dragged out to the left: open the side panel
	onBlockedChanged: if (blocked) { open = false; mixer = false; }
	property bool mixer: false
	onOpenChanged: if (!open) mixer = false
	readonly property bool hovered: over.hovered

	property bool open: false
	property real reach: open ? 1 : 0
	Behavior on reach { NumberAnimation { duration: Theme.ms(340); easing.type: Easing.OutCubic } }
	readonly property rect glass: reach <= 0 ? Qt.rect(0, 0, 0, 0)
		: Qt.rect(parent.width - tip, y, tip + Theme.rounding, height)
	readonly property real tip: 2 + (Theme.border + width - 2) * reach
	readonly property Region region: Region { item: root.reach > 0 ? root : null }

	// A brief touch is ignored; leaving has a little grace.
	readonly property bool wanted: !blocked && (touched || (open && (near || hovered || held)))
	onWantedChanged: wait.restart()
	Timer {
		id: wait
		interval: root.wanted ? 120 : 500
		onTriggered: root.open = root.wanted
	}

	x: parent.width - Theme.border - width
	width: mixer ? 340 : 70
	// Never shorter than the sliders: the cursor that opened it stays on it.
	height: Math.max(sliders.height, mixer ? board.height : 0) + 36
	Behavior on width { NumberAnimation { duration: Theme.ms(300); easing.type: Easing.OutCubic } }
	Behavior on height { NumberAnimation { duration: Theme.ms(300); easing.type: Easing.OutCubic } }
	clip: true
	visible: reach > 0
	HoverHandler { id: over }

	// ---- Volume ----
	readonly property var sink: Pipewire.defaultAudioSink
	readonly property var audio: sink?.ready ? sink.audio : null
	PwObjectTracker { objects: root.sink ? [root.sink] : [] }
	// What apps are playing. The shell's own (wallpaper videos) and Wallpaper Engine's go under Wallpaper.
	function own(n: var): bool {
		const p = n.properties;
		if (n.name === "linux-wallpaperengine" || n.name === "awl_call_out") return true; // (the second: a call after voice/call-echo.py, its app has its own strip)
		// awl's apps (Notes, Files Plus, Clipper) run as quickshell too, but name their sound
		const app = String(p["application.name"] ?? "").toLowerCase();
		if (app && !["quickshell", "qs"].includes(app)) return false;
		return [n.name, app, p["application.process.binary"]].some(name => ["quickshell", "qs"].includes(String(name ?? "").toLowerCase()));
	}
	readonly property var playing: Pipewire.nodes.values.filter(n => n.isStream && n.audio !== null
		&& n.properties["media.class"] === "Stream/Output/Audio" && !own(n))
	PwObjectTracker { objects: root.mixer ? Pipewire.nodes.values.filter(n => n.isStream) : [] }
	// One strip per app, not per stream: Minecraft (Java) opens several at once. By process, else by name.
	readonly property var apps: {
		const groups = [], at = {};
		for (const n of playing) {
			const p = n.properties;
			const k = String(p["application.process.id"] ?? "") || String(p["application.name"] ?? n.name);
			if (!(k in at)) { at[k] = groups.length; groups.push({ key: k, nodes: [] }); }
			groups[at[k]].nodes.push(n);
		}
		return groups;
	}
	// A stream named after its program ("Java", "OpenAL Soft") goes by its app's window instead
	function appName(n: var): string {
		const p = n.properties;
		const name = p["application.name"] || n.description || p["application.process.binary"] || "";
		if (name && !["java", "openal soft", "python", "python3", "wine", "wine64-preloader", "alsa plug-in [java]"].includes(String(name).toLowerCase())) return name;
		const pid = Number(p["application.process.id"] ?? 0);
		const t = pid ? Hyprland.toplevels.values.find(t => t.lastIpcObject?.pid === pid) : null;
		const cls = t?.lastIpcObject?.class ?? "";
		return cls ? (Apps.find(cls)?.name || Apps.nameOf(cls)) : name || "App";
	}

	// ---- Brightness ----
	property int now: 0
	property int max: 0
	property int wish: -1 // set next, once the last change has gone through
	property bool noLight: false // no backlight to change (a desktop's screen): its slider stays hidden
	function setLight(value: real): void {
		wish = Math.round(max * Math.max(0.01, value)); // never fully dark
		now = wish;
		if (!lamp.running) push();
	}
	function push(): void {
		lamp.command = [Quickshell.shellPath("scripts/brightness.sh")].concat(wish >= 0 ? [String(wish)] : []);
		wish = -1;
		lamp.running = true;
	}
	Process {
		id: lamp
		stdout: StdioCollector {
			onStreamFinished: {
				const [now, max] = text.trim().split(" ").map(Number);
				if (!(max > 0)) return;
				root.max = max;
				if (root.wish < 0 && !light.pressed) root.now = now;
			}
		}
		onExited: code => {
			if (code !== 0 && root.max <= 0) { root.noLight = true; return; }
			if (root.wish >= 0) root.push();
		}
	}
	// Keeps up with the brightness keys while the sliders are out.
	Timer {
		running: root.open
		repeat: true
		triggeredOnStart: true
		interval: 400
		onTriggered: if (!lamp.running && !root.noLight) root.push()
	}

	// Pressed anywhere on the section (the sliders too) and dragged out to the left, it pulls out the side panel
	MouseArea {
		id: pull
		anchors.fill: parent
		enabled: !root.mixer
		hoverEnabled: true
		cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
		property real fromX: 0
		onPressed: mouse => fromX = mouse.x
		onPositionChanged: mouse => { if (pressed && fromX - mouse.x > 24) root.pulled(); }
	}
	Column {
		id: sliders
		x: 35 - width / 2 + (1 - root.reach) * 30
		anchors.verticalCenter: parent.verticalCenter
		opacity: root.mixer ? 0 : Math.max(0, root.reach * 2 - 1)
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(160) } }
		spacing: 18

		Slider {
			id: volume
			usable: root.audio !== null
			value: Math.min(1, root.audio?.volume ?? 0)
			onMoved: value => {
				root.audio.volume = value;
				if (value > 0) root.audio.muted = false;
			}
			onTapped: root.mixer = true
			onPulled: root.pulled()
			VolumeIcon { anchors.centerIn: parent; level: root.audio?.muted ? 0 : volume.value }
			// The knob opens more
			Rectangle {
				anchors { right: parent.left; rightMargin: 4; verticalCenter: parent.verticalCenter }
				width: 14
				height: 14
				radius: 7
				color: Theme.slider
				opacity: volume.knobHovered && !volume.pressed ? 1 : 0
				Behavior on opacity { NumberAnimation { duration: Theme.ms(140) } }
				Icon { anchors.centerIn: parent; name: "left"; size: 12; stroke: 2.4; color: Theme.ink }
			}
		}
		Slider {
			id: light
			visible: !root.noLight
			usable: root.max > 0
			value: root.max > 0 ? root.now / root.max : 0
			onMoved: value => root.setLight(value)
			onPulled: root.pulled()
			SunIcon { anchors.centerIn: parent; level: light.value }
		}
	}

	// ---- Mixer ----
	component Channel: Item {
		id: channel
		property string name
		property real value: 0
		property bool usable: true
		property bool silent: false
		default property alias icon: badge.data
		signal moved(value: real)
		signal iconClicked
		width: board.width
		height: 46
		Item {
			id: badge
			width: 28
			height: 28
			anchors.verticalCenter: parent.verticalCenter
			opacity: channel.silent ? 0.45 : 1
			MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: channel.iconClicked() }
		}
		Text {
			x: 40
			width: parent.width - 40 - 46
			elide: Text.ElideRight
			text: channel.name
			textFormat: Text.PlainText
			color: Theme.textDim
			font.pixelSize: 12
		}
		LineSlider {
			x: 40
			y: 20
			width: parent.width - 40 - 46
			usable: channel.usable
			value: channel.value
			onMoved: v => channel.moved(v)
			onPressedChanged: root.dragging = pressed
		}
		Text {
			anchors { right: parent.right; bottom: parent.bottom; bottomMargin: 4 }
			text: channel.usable ? Math.round(channel.value * 100) + "%" : ""
			color: Theme.text
			font { pixelSize: 12; weight: Font.DemiBold }
		}
	}
	Column {
		id: board
		x: 18 + (1 - root.reach) * 30
		width: 340 - 36
		anchors.verticalCenter: parent.verticalCenter
		opacity: root.mixer ? Math.max(0, root.reach * 2 - 1) : 0
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(220) } }
		spacing: 6

		Item { // back to the two sliders
			width: parent.width
			height: 30
			Text { anchors.verticalCenter: parent.verticalCenter; text: "Sound"; color: Theme.text; font { pixelSize: 16; weight: Font.DemiBold } }
			Rectangle {
				anchors { right: parent.right; verticalCenter: parent.verticalCenter }
				width: 28
				height: 28
				radius: 14
				color: Qt.alpha(Theme.text, back.containsMouse ? 0.16 : 0.08)
				Icon { anchors.centerIn: parent; name: "close"; size: 15 }
				MouseArea { id: back; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.mixer = false }
			}
		}
		Channel {
			name: "Everything"
			usable: root.audio !== null
			silent: root.audio?.muted ?? false
			value: Math.min(1, root.audio?.volume ?? 0)
			onMoved: v => { root.audio.volume = v; if (v > 0) root.audio.muted = false; }
			onIconClicked: if (root.audio) root.audio.muted = !root.audio.muted
			VolumeIcon { anchors.centerIn: parent; color: Theme.text; level: root.audio?.muted ? 0 : Math.min(1, root.audio?.volume ?? 0) }
		}
		Channel {
			name: "Wallpaper"
			value: Engine.level
			silent: Settings.sound <= 0
			onMoved: v => Engine.setLevel(Math.round(v * 100) / 100)
			Icon { anchors.centerIn: parent; name: "picture"; size: 22 }
		}
		Repeater {
			model: root.apps
			Channel {
				id: app
				required property var modelData
				readonly property var nodes: modelData.nodes
				readonly property var first: nodes[0]
				readonly property string binary: first.properties["application.process.binary"] ?? ""
				readonly property string art: Apps.icon(first.properties["application.icon-name"] || binary)
				name: root.appName(first)
				usable: nodes.every(n => n.ready)
				silent: nodes.every(n => n.audio?.muted ?? false)
				value: Math.min(1, Math.max(...nodes.map(n => n.audio?.volume ?? 0)))
				onMoved: v => { for (const n of nodes) { n.audio.volume = v; Duck.byHand(n, v); if (v > 0) n.audio.muted = false; } }
				onIconClicked: { const to = !silent; for (const n of nodes) n.audio.muted = to; }
				Image {
					anchors.centerIn: parent
					width: 22
					height: 22
					sourceSize: Qt.size(44, 44)
					source: app.art
					visible: app.art !== ""
				}
				Icon { anchors.centerIn: parent; visible: app.art === ""; name: "play"; size: 20 }
			}
		}
		Text {
			visible: root.apps.length === 0
			width: parent.width
			leftPadding: 40
			text: "Apps show up here while they play sound."
			color: Qt.alpha(Theme.textDim, 0.8)
			font.pixelSize: 12
			bottomPadding: 4
		}
		Channel {
			name: "Brightness"
			visible: !root.noLight
			usable: root.max > 0
			value: root.max > 0 ? root.now / root.max : 0
			onMoved: v => root.setLight(v)
			SunIcon { anchors.centerIn: parent; level: parent.parent.value; color: Theme.text }
		}
	}
}
