import Quickshell
import QtQuick

// Display: each screen's resolution, refresh rate, size and rotation; how a second screen or
// projector is used; casting to a wireless display; screen sharing. A change is kept only if you
// say so within 15 seconds, so a screen that goes blank comes back by itself.
SettingsPage {
	id: page
	property var got: null
	property int pick: 0
	readonly property var screens: got?.screens ?? []
	readonly property var shown: screens[pick] ?? null
	readonly property var main: screens.find(s => s.internal) ?? screens[0] ?? null
	readonly property var others: screens.filter(s => s !== main)
	property var draft: null // { w, h, hz, scale, transform } of the screen picked, as chosen here
	property var before: null // what to go back to
	property int remaining: 0
	property string problem: ""

	function look(): void { info.go(["displays"], ""); }
	function reset(): void {
		draft = shown ? { w: shown.w, h: shown.h, hz: shown.hz, scale: shown.scale, transform: shown.transform } : null;
	}
	property bool fresh: true // take what the screens are now as the choices, after a change or at first
	onPickChanged: reset()
	function configOf(s: var): var {
		return { output: s.name, mode: `${s.w}x${s.h}@${s.hz}`, position: `${s.x}x${s.y}`, scale: s.scale, transform: s.transform, mirror: s.mirror, disabled: s.disabled };
	}
	function send(list: var): void {
		before = screens.map(configOf);
		problem = "";
		act.go(["display-set", JSON.stringify(list)], "");
	}
	function applyDraft(): void {
		send(screens.map(s => s === shown ? Object.assign(configOf(s), { mode: `${draft.w}x${draft.h}@${draft.hz}`, scale: draft.scale, transform: draft.transform }) : configOf(s)));
	}
	// How a second screen is used
	readonly property string projection: !main || others.length === 0 ? ""
		: main.disabled ? "second" : others.every(s => s.disabled) ? "only"
		: others.every(s => s.mirror === main.name) ? "duplicate" : "extend"
	function project(how: string): void {
		const preferred = s => s.modes.length ? `${s.modes[0].w}x${s.modes[0].h}@${s.modes[0].hz}` : "preferred";
		const on = s => Object.assign(configOf(s), { disabled: false, mirror: "", mode: s.disabled ? preferred(s) : configOf(s).mode });
		send(screens.map(s => {
			if (s === main) return how === "second" ? { output: s.name, disabled: true } : Object.assign(on(s), { position: "0x0" });
			if (how === "only") return { output: s.name, disabled: true };
			if (how === "duplicate") return Object.assign(on(s), { mirror: main.name, position: "auto" });
			return Object.assign(on(s), { position: how === "second" ? "0x0" : "auto-right" });
		}));
	}

	SysCall {
		id: info
		onAnswered: m => {
			const name = page.shown?.name;
			page.got = m;
			const again = page.screens.findIndex(s => s.name === name);
			page.pick = again >= 0 ? again : 0;
			if (page.fresh || page.draft === null) page.reset();
			page.fresh = false;
		}
	}
	SysCall {
		id: act
		onAnswered: m => {
			if (!m.ok) { page.problem = m.error; page.before = null; }
			else if (page.before) { page.remaining = 15; count.restart(); }
			page.fresh = true;
			page.look();
		}
	}
	SysCall { id: undo; onAnswered: m => { page.fresh = true; page.look(); } }
	Timer {
		id: count
		interval: 1000
		repeat: true
		onTriggered: {
			page.remaining--;
			if (page.remaining <= 0) page.goBack();
		}
	}
	function keep(): void { count.stop(); before = null; }
	function goBack(): void {
		count.stop();
		if (before) undo.go(["display-set", JSON.stringify(before)], "");
		before = null;
	}
	onShowingChanged: if (showing) look()
	Timer { interval: 3000; repeat: true; running: page.showing && !page.before && !act.running; onTriggered: page.look() }

	// Keep or go back, after a change
	overlay: Rectangle {
		width: parent.width
		height: page.before && count.running ? 64 : 0
		visible: height > 0
		radius: 20
		color: Qt.rgba(Theme.tint.r, Theme.tint.g, Theme.tint.b, 0.96)
		border { width: 1.5; color: Qt.alpha(Theme.slider, 0.9) }
		Text {
			anchors { left: parent.left; leftMargin: 22; verticalCenter: parent.verticalCenter }
			text: `Keep these display settings? Going back in ${page.remaining} s.`
			color: Theme.text
			font.pixelSize: 14
		}
		Row {
			anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
			spacing: 8
			PillButton { text: "Go back"; onClicked: page.goBack() }
			PillButton { text: "Keep"; strong: true; onClicked: page.keep() }
		}
	}

	SettingCard {
		title: "Screens"
		lit: page.flash === title
		about: !page.got ? "Looking…" : page.got.ok === false ? page.got.error
			: page.screens.length > 1 ? "Pick a screen to change it." : page.shown ? page.shown.label : ""
		Column {
			width: parent.width
			spacing: 14
			// Where the screens are, to pick one
			Item {
				id: map
				visible: page.screens.length > 1
				width: parent.width
				height: 130
				readonly property var live: page.screens.filter(s => !s.disabled)
				readonly property real minX: Math.min(...live.map(s => s.x), 0)
				readonly property real minY: Math.min(...live.map(s => s.y), 0)
				readonly property real spanX: Math.max(...live.map(s => s.x + s.w / s.scale), 1) - minX
				readonly property real spanY: Math.max(...live.map(s => s.y + s.h / s.scale), 1) - minY
				readonly property real k: Math.min((width - 20) / spanX, (height - 10) / spanY)
				Repeater {
					model: page.screens
					Rectangle {
						required property var modelData
						required property int index
						visible: !modelData.disabled
						x: 10 + (modelData.x - map.minX) * map.k + ((map.width - 20) - map.spanX * map.k) / 2
						y: 5 + (modelData.y - map.minY) * map.k
						width: modelData.w / modelData.scale * map.k - 4
						height: modelData.h / modelData.scale * map.k - 4
						radius: 8
						color: Qt.alpha(Theme.text, page.pick === index ? 0.24 : 0.1)
						border { width: page.pick === index ? 2 : 1; color: Qt.alpha(Theme.text, page.pick === index ? 0.6 : 0.2) }
						Text { anchors.centerIn: parent; text: index + 1; color: Theme.text; font { pixelSize: 20; weight: Font.DemiBold } }
						MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: page.pick = index }
					}
				}
			}
			Text {
				visible: page.screens.length > 1 && page.shown !== null
				text: page.shown ? `${page.pick + 1}. ${page.shown.label}${page.shown.internal ? " (built in)" : ""}` : ""
				color: Theme.text
				font { pixelSize: 14; weight: Font.DemiBold }
			}
			Text {
				visible: page.shown?.disabled ?? false
				text: "This screen is off. Turn it on under Project."
				color: Theme.textDim
				font.pixelSize: 13
			}
			Column {
				width: parent.width
				spacing: 14
				visible: page.draft !== null && !(page.shown?.disabled ?? true)
				component Choices: Column {
					id: choices
					property string label
					property var options: [] // { text, value }
					property var value
					signal chose(var value)
					width: parent.width
					spacing: 6
					Text { text: choices.label; color: Theme.textDim; font.pixelSize: 13 }
					Flow {
						width: parent.width
						spacing: 6
						Repeater {
							model: choices.options
							PillButton {
								required property var modelData
								height: 32
								text: modelData.text
								strong: typeof choices.value === "number" ? Math.abs(modelData.value - choices.value) < 0.01
									: JSON.stringify(modelData.value) === JSON.stringify(choices.value)
								onClicked: choices.chose(modelData.value)
							}
						}
					}
				}
				Choices {
					label: "Resolution"
					readonly property var sizes: {
						const seen = new Set(), list = [];
						for (const m of page.shown?.modes ?? []) {
							const key = m.w + "x" + m.h;
							if (!seen.has(key)) { seen.add(key); list.push({ text: `${m.w} × ${m.h}`, value: [m.w, m.h] }); }
						}
						return list.sort((a, b) => b.value[0] * b.value[1] - a.value[0] * a.value[1]);
					}
					options: sizes
					value: page.draft ? [page.draft.w, page.draft.h] : null
					onChose: v => {
						const rates = (page.shown.modes ?? []).filter(m => m.w === v[0] && m.h === v[1]).map(m => m.hz);
						page.draft = Object.assign({}, page.draft, { w: v[0], h: v[1], hz: rates.includes(page.draft.hz) ? page.draft.hz : Math.max(...rates) });
					}
				}
				Choices {
					label: "Refresh rate"
					options: (page.shown?.modes ?? []).filter(m => page.draft && m.w === page.draft.w && m.h === page.draft.h)
						.map(m => m.hz).filter((hz, i, all) => all.indexOf(hz) === i).sort((a, b) => b - a)
						.map(hz => ({ text: Math.round(hz * 100) / 100 + " Hz", value: hz }))
					value: page.draft?.hz
					onChose: v => page.draft = Object.assign({}, page.draft, { hz: v })
				}
				Choices {
					label: "Size of everything"
					options: [1, 1.25, 1.5, 1.6, 1.75, 2].concat(page.shown && ![1, 1.25, 1.5, 1.6, 1.75, 2].some(s => Math.abs(s - page.shown.scale) < 0.01) ? [page.shown.scale] : [])
						.sort((a, b) => a - b).map(s => ({ text: Math.round(s * 100) + "%", value: s }))
					value: page.draft?.scale
					onChose: v => page.draft = Object.assign({}, page.draft, { scale: v })
				}
				Choices {
					label: "Rotation"
					options: [{ text: "Normal", value: 0 }, { text: "Left", value: 1 }, { text: "Upside down", value: 2 }, { text: "Right", value: 3 }]
					value: page.draft?.transform
					onChose: v => page.draft = Object.assign({}, page.draft, { transform: v })
				}
				Row {
					spacing: 8
					readonly property bool changed: page.draft !== null && page.shown !== null
						&& (page.draft.w !== page.shown.w || page.draft.h !== page.shown.h || Math.abs(page.draft.hz - page.shown.hz) > 0.05
							|| page.draft.scale !== page.shown.scale || page.draft.transform !== page.shown.transform)
					visible: changed
					PillButton { text: "Apply"; strong: true; enabled: !act.running && !page.before; onClicked: page.applyDraft() }
					PillButton { text: "Cancel"; onClicked: page.reset() }
				}
			}
			Text { visible: page.problem !== ""; width: parent.width; wrapMode: Text.Wrap; text: page.problem; color: Theme.warning; font.pixelSize: 12 }
		}
	}

	SettingCard {
		title: "Night light"
		lit: page.flash === title
		about: Settings.nightLight ? "On: the screen is warmer, with less blue light, easier on the eyes at night. It stays on until you turn it off."
			: "Makes the screen warmer, with less blue light, for the evening. It only comes on when you turn it on."
		side: Toggle { on: Settings.nightLight; onToggled: on => Settings.set("nightLight", on) }
	}
	SettingRow {
		visible: Settings.nightLight
		setting: "nightWarmth"
		title: "Night light warmth"
		about: "Further left is warmer."
		from: 2500
		to: 6000
		step: 100
		format: v => (v < 3200 ? "Very warm" : v < 4200 ? "Warm" : v < 5200 ? "A little warm" : "Barely") + " · " + Math.round(v) + " K"
	}

	SettingCard {
		title: "Project"
		lit: page.flash === title
		about: page.others.length ? "How a second screen or projector is used." : "Connect a second screen or a projector to choose how it is used."
		Grid {
			columns: 2
			spacing: 8
			width: parent.width
			Repeater {
				model: [
					{ id: "only", name: "This screen only", about: "The other screen stays dark" },
					{ id: "duplicate", name: "Duplicate", about: "The same on both, for presenting" },
					{ id: "extend", name: "Extend", about: "One big desk across both" },
					{ id: "second", name: "Second screen only", about: "This one goes dark" }
				]
				Rectangle {
					id: way
					required property var modelData
					readonly property bool current: page.projection === modelData.id
					width: (parent.width - 8) / 2
					height: 62
					radius: 16
					opacity: page.others.length ? 1 : 0.45
					color: Qt.alpha(current ? Theme.slider : Theme.text, current ? 0.35 : over.containsMouse && page.others.length ? 0.12 : 0.07)
					border { width: current ? 1.5 : 0; color: Theme.slider }
					Column {
						x: 16
						anchors.verticalCenter: parent.verticalCenter
						Text { text: way.modelData.name; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
						Text { text: way.modelData.about; color: Theme.textDim; font.pixelSize: 12 }
					}
					MouseArea {
						id: over
						anchors.fill: parent
						enabled: page.others.length > 0 && !way.current && !act.running && !page.before
						hoverEnabled: true
						cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
						onClicked: page.project(way.modelData.id)
					}
				}
			}
		}
	}

	SettingCard {
		title: "Cast to a wireless display"
		lit: page.flash === title
		about: page.got?.cast ? "Shows your screen on a TV or adapter that supports Miracast, using Network Displays."
			: "To cast to a TV or Miracast adapter, this computer needs the Network Displays app."
		PillButton {
			text: page.got?.cast ? "Open Network Displays" : "Get Network Displays"
			icon: page.got?.cast ? "cast" : "download2"
			strong: true
			onClicked: {
				if (page.got?.cast) Quickshell.execDetached(["sh", "-c", "command -v gnome-network-displays >/dev/null && exec gnome-network-displays || exec flatpak run org.gnome.NetworkDisplays"]);
				else Quickshell.execDetached({ command: ["qs", "-p", Quickshell.shellPath("Store.qml")], environment: { AWL_SHOW: "org.gnome.NetworkDisplays" } });
			}
		}
	}

	SettingCard {
		title: "Screen sharing"
		lit: page.flash === title
		about: page.got?.share ? "Apps can share and record your screen, like in calls or OBS. Each time, you choose what they get to see."
			: "Apps can't share your screen yet: the xdg-desktop-portal-hyprland package is missing."
		Row {
			spacing: 8
			Icon { name: page.got?.share ? "check" : "alert"; size: 18; color: page.got?.share ? Theme.good : Theme.warning }
			Text { text: page.got?.share ? "Ready" : "Not set up"; color: Theme.text; font.pixelSize: 13 }
		}
	}
}
