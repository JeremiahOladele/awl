import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Services.Pipewire
import QtQuick
import QtQuick.Effects

// A plate that slides out of the dock beside what the cursor is on. `glass` is the shape the border
// grows to hold it. For an app, the cursor can move over onto the plate, which then opens up to show
// a live picture of one of its windows (scroll for the others, click to go there), what the app
// uses, and a button to close that window.
Item {
	id: root
	// Clear like the border it grows out of; on liquid glass a soft shadow keeps it readable, as on the dock
	layer.enabled: Theme.liquid && reach > 0
	layer.textureSize: Qt.size(width * Screen.devicePixelRatio, height * Screen.devicePixelRatio)
	layer.effect: MultiEffect {
		shadowEnabled: true
		shadowColor: Theme.light ? Qt.rgba(1, 1, 1, 0.7) : Qt.rgba(0, 0, 0, 0.75)
		shadowBlur: 0.5
		shadowVerticalOffset: 1
	}
	// { title, detail, y } or null to hide. Apps add { key, windows } or { key, tray }.
	property var hint: null
	property var shown: ({ title: "", detail: "", y: 0 })
	property real reach: 0 // 0 = inside the dock, 1 = fully out
	readonly property bool hovered: over.hovered && reach > 0

	readonly property bool isApp: shown.key !== undefined
	readonly property bool running: isApp && (shown.tray !== undefined || (shown.windows?.length ?? 0) > 0)
	property bool opened: false // shows the gauges
	onOpenedChanged: if (opened) Hyprland.refreshToplevels() // its windows' process ids, for its sound
	readonly property Region region: Region { item: root.reach > 0 && root.isApp ? root : null }

	// Its windows that are still open, and the one shown
	readonly property var windows: (shown.windows ?? []).filter(w => ToplevelManager.toplevels.values.includes(w))
	property int pick: 0
	readonly property var picked: windows[Math.min(pick, windows.length - 1)] ?? null
	function choose(step: int): void {
		if (windows.length > 1) pick = (pick + step + windows.length) % windows.length;
	}

	readonly property real wide: 300
	readonly property real preview: windows.length > 0 ? 153 + (windows.length > 1 ? 16 : 0) + 10 : 0
	property real full: opened ? wide : Math.max(text.implicitWidth, 60) + 30
	property real tall: opened ? 13 + text.implicitHeight + 10 + preview + 3 * 18 + 14 : text.implicitHeight + 20
	readonly property real tip: Theme.dock - 30 + (full + 30) * reach
	readonly property rect glass: reach <= 0 ? Qt.rect(0, 0, 0, 0)
		: Qt.rect(-Theme.rounding, y, tip + Theme.rounding, height)

	onHintChanged: {
		if (hint) {
			away.stop();
			// On the way over to an app's plate the cursor can brush past other icons.
			if (reach > 0 && isApp && hint.key !== shown.key) next.restart();
			else show();
		} else {
			next.stop();
			if (!hovered) away.restart();
		}
	}
	onHoveredChanged: {
		if (hovered) {
			away.stop();
			next.stop();
			if (running) opened = true;
		} else if (!hint) away.restart();
		else if (hint.key !== shown.key) show();
	}
	function show(): void {
		if (hint.key !== shown.key) {
			opened = false;
			pick = Math.max(0, (hint.windows ?? []).findIndex(w => w.activated));
		}
		shown = hint;
		reach = 1;
	}
	function hide(): void {
		reach = 0;
		opened = false;
	}
	Timer { id: next; interval: 130; onTriggered: if (root.hint && !root.hovered) root.show() }
	// The grace is what bridges the gap between icon and plate.
	Timer { id: away; interval: root.isApp ? 320 : 140; onTriggered: root.hide() }

	x: Theme.dock
	// Near the ends of the dock it stays on the screen.
	y: Math.max(Theme.sides.t + 4, Math.min(parent.height - Theme.sides.b - 4 - height, shown.y - height / 2))
	width: Math.max(0, tip - Theme.dock)
	height: tall
	clip: true
	visible: reach > 0

	Behavior on reach { NumberAnimation { duration: Theme.ms(340); easing.type: Easing.OutCubic } }
	Behavior on full { enabled: root.reach > 0; NumberAnimation { duration: Theme.ms(260); easing.type: Easing.OutCubic } }
	Behavior on tall { enabled: root.reach > 0; NumberAnimation { duration: Theme.ms(260); easing.type: Easing.OutCubic } }
	Behavior on y { enabled: root.reach > 0; NumberAnimation { duration: Theme.ms(240); easing.type: Easing.OutCubic } }
	HoverHandler { id: over }

	// ---- Its sound: a speaker to mute and unmute it, while it plays ----
	// An app's streams are found by its process ids, or by name: apps in a sandbox (Flatpak) report
	// other process ids, but name their app id.
	readonly property var sounds: {
		if (!isApp || windows.length === 0) return [];
		const all = Array.from(Hyprland.toplevels.values);
		const pids = windows.map(w => all.find(t => t.wayland === w)?.lastIpcObject?.pid).filter(p => p);
		const names = [];
		for (const w of windows) {
			const id = String(w.appId || "").toLowerCase();
			if (id) names.push(id, id.split(".").pop());
		}
		return root.playback.filter(n => {
			const p = n.properties;
			if (pids.includes(Number(p["application.process.id"]))) return true;
			return [p["pipewire.access.portal.app_id"], p["application.id"], p["application.process.binary"], p["application.name"]]
				.some(v => v && names.includes(String(v).toLowerCase()));
		});
	}
	// Every app's playback streams are tracked, not just this app's: a stream's properties are empty
	// until it's tracked, so tracking only the ones picked by their properties fed back into the pick
	// (a binding loop), and Quickshell taking streams up and letting them go over and over crashed it.
	readonly property var playback: Pipewire.nodes.values.filter(n => n.isStream && n.isSink)
	PwObjectTracker { objects: root.isApp && root.windows.length > 0 ? root.playback : [] }
	readonly property bool playing: sounds.length > 0
	readonly property bool muted: playing && sounds.every(n => n.audio?.muted)
	function toggleMute(): void {
		const to = !muted;
		for (const n of sounds) if (n.audio) n.audio.muted = to;
	}

	// ---- What the app uses ----
	property var usage: null
	readonly property var watched: {
		if (!opened || !running) return null;
		if (shown.tray) return ["tray", shown.tray.id, String(shown.tray.twin)];
		const all = Array.from(Hyprland.toplevels.values);
		const found = shown.windows.map(w => all.find(t => t.wayland === w)?.address?.replace(/^0x/, "")).filter(a => a);
		return found.length ? ["window", ...found] : null;
	}
	onWatchedChanged: {
		const same = JSON.stringify(watched) === JSON.stringify(meter.about);
		if (same && meter.running) return;
		meter.running = false;
		meter.about = watched;
		usage = null;
		if (!watched) return;
		meter.command = ["python3", Quickshell.shellPath("scripts/app-usage.py"), ...watched];
		meter.running = true;
	}
	Process {
		id: meter
		property var about: null
		stdout: SplitParser { onRead: line => root.usage = JSON.parse(line) }
	}

	// Closes the window shown; a background app with no windows quits.
	function close(): void {
		if (shown.tray) {
			shown.tray.stop();
			return hide();
		}
		const gone = picked;
		gone?.close();
		const rest = windows.filter(w => w !== gone);
		if (rest.length === 0) return hide();
		pick = Math.min(pick, rest.length - 1);
		shown = Object.assign({}, shown, { windows: rest, detail: rest.length === 1 ? "Open" : `${rest.length} windows` });
	}
	function go(): void {
		if (!picked) return;
		Windows.focus(picked, true);
		hide();
	}
	// scrolling picks the next or last window, like the dots. On top of everything (z) so the
	// preview's and dots' click areas below don't take the scroll first; it takes no clicks.
	Item {
		anchors.fill: parent
		z: 100
		property real rolled: 0 // a touchpad scrolls in small steps: one window per notch's worth
		WheelHandler {
			enabled: root.opened && root.windows.length > 1
			acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
			onWheel: e => {
				const d = e.angleDelta.y !== 0 ? e.angleDelta.y : e.angleDelta.x;
				parent.rolled += d;
				while (Math.abs(parent.rolled) >= 120) {
					root.choose(parent.rolled > 0 ? -1 : 1);
					parent.rolled -= parent.rolled > 0 ? 120 : -120;
				}
				e.accepted = true;
			}
		}
	}

	Column {
		id: text
		x: 14
		y: root.opened ? 13 : (root.height - height) / 2
		opacity: Math.max(0, root.reach * 2 - 1)
		spacing: 1
		Text {
			width: Math.min(implicitWidth, root.opened ? (root.playing ? 154 : 190) : 300)
			elide: Text.ElideRight
			text: root.shown.title
			textFormat: Text.PlainText
			color: Theme.text
			font { pixelSize: 15; weight: Font.DemiBold }
		}
		Text {
			width: Math.min(implicitWidth, root.opened ? 226 : 300)
			elide: Text.ElideRight
			text: root.opened && root.picked ? (root.picked.title || root.shown.detail) : root.shown.detail
			textFormat: Text.PlainText
			color: Theme.textDim
			font.pixelSize: 12
		}
	}

	Item {
		id: more
		width: root.wide
		height: parent.height
		opacity: root.opened ? 1 : 0
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(220) } }

		Rectangle { // its sound on or off; only while it plays
			visible: root.playing
			anchors { right: parent.right; rightMargin: 14 + 30 + 6; top: parent.top; topMargin: 14 }
			width: 30
			height: 30
			radius: 15
			color: Qt.alpha(Theme.text, hush.pressed ? 0.26 : hush.containsMouse ? 0.18 : 0.08)
			Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
			Icon { anchors.centerIn: parent; name: root.muted ? "soundoff" : "sound"; size: 16; color: root.muted ? Theme.danger : Theme.text }
			MouseArea {
				id: hush
				anchors.fill: parent
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				onClicked: root.toggleMute()
			}
		}
		Rectangle { // your own icon for it (scripts/app-icon.py): opens the file picker
			id: ownIcon
			readonly property string app: root.picked?.appId ?? ""
			readonly property bool mine: Apps.hasOwn(app)
			visible: app !== ""
			anchors { right: parent.right; rightMargin: 14 + 36 + (root.playing ? 36 : 0); top: parent.top; topMargin: 14 }
			width: 30
			height: 30
			radius: 15
			color: Qt.alpha(Theme.text, pickIt.pressed ? 0.26 : pickIt.containsMouse ? 0.18 : 0.08)
			Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
			Icon { anchors.centerIn: parent; name: "picture"; size: 16 }
			MouseArea {
				id: pickIt
				anchors.fill: parent
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				onClicked: Apps.pickIcon(ownIcon.app)
			}
			Tip { visible: pickIt.containsMouse; text: ownIcon.mine ? "Pick another icon for it" : "Pick an icon for it" }
			Rectangle { // back to the app's own icon
				visible: ownIcon.mine
				anchors { right: parent.right; rightMargin: -4; top: parent.top; topMargin: -4 }
				width: 16
				height: 16
				radius: 8
				color: unpick.containsMouse ? Theme.danger : Qt.alpha(Theme.text, 0.3)
				Icon { anchors.centerIn: parent; name: "close"; size: 10 }
				MouseArea {
					id: unpick
					anchors { fill: parent; margins: -3 }
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onClicked: Apps.clearIcon(ownIcon.app)
				}
				Tip { visible: unpick.containsMouse; text: "Use its own icon again" }
			}
		}
		Rectangle { // close it
			anchors { right: parent.right; rightMargin: 14; top: parent.top; topMargin: 14 }
			width: 30
			height: 30
			radius: 15
			color: Qt.alpha(Theme.danger, end.pressed ? 0.6 : end.containsMouse ? 0.45 : 0.2)
			Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
			Icon { anchors.centerIn: parent; name: "close"; size: 16 }
			MouseArea {
				id: end
				anchors.fill: parent
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				onClicked: root.close()
			}
		}

		Column {
			x: 14
			y: 13 + text.implicitHeight + 10
			width: parent.width - 28
			spacing: 0

			// The window, live. Click to go to it.
			Rectangle {
				visible: root.windows.length > 0
				width: parent.width
				height: 153
				radius: 12
				color: Qt.alpha(Theme.text, 0.06)
				border { width: look.containsMouse ? 2 : 0; color: Qt.alpha(Theme.text, 0.6) }
				clip: true
				ScreencopyView {
					id: picture
					// Fits inside, keeping its shape
					readonly property real fit: hasContent ? Math.min((parent.width - 8) / sourceSize.width, (parent.height - 8) / sourceSize.height) : 0
					anchors.centerIn: parent
					width: sourceSize.width * fit
					height: sourceSize.height * fit
					captureSource: root.opened ? root.picked : null
					live: true
				}
				// Minimized windows can't be pictured
				Image {
					anchors.centerIn: parent
					visible: !picture.hasContent
					width: 48
					height: 48
					sourceSize: Qt.size(96, 96)
					source: Apps.iconOf(root.picked?.appId ?? "")
				}
				MouseArea {
					id: look
					anchors.fill: parent
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onClicked: root.go()
				}
			}
			// Which of its windows this is; scroll for the others
			Item {
				visible: root.windows.length > 1
				width: parent.width
				height: 16
				Row {
					anchors.centerIn: parent
					spacing: 6
					Repeater {
						model: root.windows.length > 1 ? root.windows.length : 0
						Rectangle {
							required property int index
							width: 6
							height: 6
							radius: 3
							color: index === root.pick ? Theme.text : Qt.alpha(Theme.text, 0.28)
							MouseArea { anchors { fill: parent; margins: -4 } cursorShape: Qt.PointingHandCursor; onClicked: root.pick = parent.index }
						}
					}
				}
			}
			Item { width: 1; height: 10; visible: root.windows.length > 0 }

			// What the whole app uses
			component Bar: Item {
				id: bar
				property string name
				property real value: 0
				property string reading
				width: parent.width
				height: 18
				property real level: value
				Behavior on level { NumberAnimation { duration: Theme.ms(600); easing.type: Easing.OutCubic } }
				Text { anchors.verticalCenter: parent.verticalCenter; text: bar.name; color: Theme.textDim; font.pixelSize: 11 }
				Rectangle {
					x: 52
					anchors.verticalCenter: parent.verticalCenter
					width: parent.width - 52 - 62
					height: 5
					radius: 2.5
					color: Qt.alpha(Theme.text, 0.12)
					Rectangle {
						width: Math.max(height, parent.width * Math.min(1, bar.level))
						height: parent.height
						radius: 2.5
						color: bar.value > 0.85 ? Theme.danger : Theme.text
					}
				}
				Text {
					anchors { right: parent.right; verticalCenter: parent.verticalCenter }
					text: root.usage ? bar.reading : "…"
					color: Theme.text
					font { pixelSize: 11; weight: Font.DemiBold }
				}
			}
			function percent(part: real): string { return part > 0 && part < 0.01 ? "<1%" : Math.round(part * 100) + "%"; }
			Bar { name: "CPU"; value: root.usage?.cpu ?? 0; reading: parent.percent(value) }
			Bar { name: "Memory"; value: root.usage ? root.usage.memory / root.usage.total : 0; reading: Format.size(root.usage?.memory ?? 0) }
			Bar { name: "GPU"; value: root.usage?.gpu ?? 0; reading: parent.percent(value) }
		}
	}
}
