import Quickshell
import Quickshell.Io
import QtQuick

// Keyboard and touchpad: keyboard layouts (Alt + Shift switches between them), how soon and how fast
// a held key repeats, pointer speed, scrolling speed and direction, tap to click, and the touchpad off while
// typing. Kept in ~/.config/awl/input.lua, which hyprland.lua reads; applied at once (awl_input()).
SettingsPage {
	id: page
	property var layouts: []
	property bool adding: false
	readonly property var mine: Settings.kbLayouts.split(",").filter(l => l)
	function nameOf(id: string): string { return (layouts.find(l => l.id === id)?.name) ?? id.toUpperCase(); }
	readonly property var matches: {
		const want = layoutField.text.trim().toLowerCase();
		if (!want) return [];
		return layouts.filter(l => !mine.includes(l.id) && (l.name.toLowerCase().includes(want) || l.id === want)).slice(0, 6);
	}
	SysCall { id: info; onAnswered: m => page.layouts = m.layouts ?? [] }
	onShowingChanged: if (showing && !layouts.length) info.go(["layouts"], "")

	// ---- written for Hyprland, and applied
	readonly property string lua: {
		const several = mine.length > 1;
		return "-- Settings › Keyboard (awl): read by hyprland.lua. Changed there, not here.\nreturn {\n"
			+ `    kb_layout = "${mine.join(",") || "us"}",\n`
			+ `    kb_options = "${several ? "grp:alt_shift_toggle" : ""}",\n`
			+ `    repeat_rate = ${Math.round(Settings.kbRepeatRate)},\n`
			+ `    repeat_delay = ${Math.round(Settings.kbRepeatDelay)},\n`
			+ `    sensitivity = ${Settings.pointerSpeed.toFixed(2)},\n`
			+ `    natural_scroll = ${Settings.mouseNatural},\n`
			+ `    scroll_factor = ${Settings.mouseScroll.toFixed(2)},\n`
			+ "    touchpad = {\n"
			+ `        natural_scroll = ${Settings.touchNatural},\n`
			+ `        scroll_factor = ${Settings.touchScroll.toFixed(2)},\n`
			+ `        tap_to_click = ${Settings.touchTap},\n`
			+ `        disable_while_typing = ${Settings.touchTyping},\n`
			+ "    },\n}\n";
	}
	property bool loaded: false
	FileView { id: file; path: Quickshell.env("HOME") + "/.config/awl/input.lua"; printErrors: false }
	Timer { interval: 600; running: true; onTriggered: page.loaded = true } // the settings have loaded
	onLuaChanged: if (loaded) apply.restart()
	Timer {
		id: apply
		interval: 400
		onTriggered: {
			file.setText(page.lua);
			Quickshell.execDetached(["hyprctl", "eval", "awl_input()"]);
		}
	}

	SettingCard {
		title: "Keyboard layout"
		lit: page.flash === title
		about: page.mine.length > 1 ? "Alt + Shift switches between them." : "Add another to type in more than one language."
		side: PillButton {
			visible: !page.adding
			height: 34
			text: "Add"
			icon: "plus"
			onClicked: { page.adding = true; layoutField.text = ""; Qt.callLater(() => layoutField.take()); }
		}
		Column {
			width: parent.width
			spacing: 6
			Flow {
				width: parent.width
				spacing: 8
				Repeater {
					model: page.mine
					PillButton {
						required property var modelData
						required property int index
						height: 34
						strong: index === 0
						text: page.nameOf(modelData) + (page.mine.length > 1 ? "  ✕" : "")
						onClicked: if (page.mine.length > 1) Settings.set("kbLayouts", page.mine.filter(l => l !== modelData).join(","))
					}
				}
			}
			Row {
				visible: page.adding
				spacing: 8
				Field { id: layoutField; width: 280; height: 38; icon: "search"; hint: "A language, like French"; onAccepted: if (page.matches.length) { Settings.set("kbLayouts", page.mine.concat([page.matches[0].id]).join(",")); page.adding = false; } }
				PillButton { height: 38; text: "Done"; onClicked: page.adding = false }
			}
			Repeater {
				model: page.adding ? page.matches : []
				Rectangle {
					required property var modelData
					width: parent.width
					height: 38
					radius: 12
					color: Qt.alpha(Theme.text, pick.containsMouse ? 0.1 : 0.04)
					Text { x: 14; anchors.verticalCenter: parent.verticalCenter; text: parent.modelData.name; color: Theme.text; font.pixelSize: 13 }
					MouseArea {
						id: pick
						anchors.fill: parent
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onClicked: { Settings.set("kbLayouts", page.mine.concat([parent.modelData.id]).join(",")); page.adding = false; }
					}
				}
			}
		}
	}
	SettingRow {
		setting: "kbRepeatDelay"
		title: "Repeat delay"
		about: "How long a key is held before it starts repeating."
		from: 200
		to: 1000
		step: 50
		format: v => Math.round(v) + " ms"
	}
	SettingRow {
		setting: "kbRepeatRate"
		title: "Repeat speed"
		about: "How fast a held key repeats."
		from: 10
		to: 60
		step: 1
		format: v => Math.round(v) + " a second"
	}
	SettingRow {
		setting: "pointerSpeed"
		title: "Pointer speed"
		about: "For the mouse and the touchpad."
		from: -1
		to: 1
		step: 0.05
		format: v => Math.abs(v) < 0.025 ? "Normal" : (v > 0 ? "+" : "") + Math.round(v * 100) + "%"
	}
	SettingRow {
		setting: "touchScroll"
		title: "Touchpad scroll speed"
		about: "How far the page moves for the same swipe of two fingers."
		from: 0.3
		to: 4
		step: 0.1
		format: v => Math.abs(v - 1) < 0.05 ? "Normal" : "×" + v.toFixed(1)
	}
	SettingRow {
		setting: "mouseScroll"
		title: "Mouse scroll speed"
		about: "How far the page moves for each notch of a mouse wheel."
		from: 0.3
		to: 4
		step: 0.1
		format: v => Math.abs(v - 1) < 0.05 ? "Normal" : "×" + v.toFixed(1)
	}
	SettingCard {
		title: "Tap to click"
		lit: page.flash === title
		about: "Tapping the touchpad clicks, without pressing it down."
		side: Toggle { on: Settings.touchTap; onToggled: on => Settings.set("touchTap", on) }
	}
	SettingCard {
		title: "Natural scrolling on the touchpad"
		lit: page.flash === title
		about: Settings.touchNatural ? "Two fingers up moves the page up, like a phone." : "Two fingers up scrolls down the page, the usual way on a computer."
		side: Toggle { on: Settings.touchNatural; onToggled: on => Settings.set("touchNatural", on) }
	}
	SettingCard {
		title: "Natural scrolling with a mouse"
		lit: page.flash === title
		about: "The mouse wheel scrolls the other way round."
		side: Toggle { on: Settings.mouseNatural; onToggled: on => Settings.set("mouseNatural", on) }
	}
	SettingCard {
		title: "Touchpad off while typing"
		lit: page.flash === title
		about: "A palm brushing the touchpad while you type doesn't move the pointer."
		side: Toggle { on: Settings.touchTyping; onToggled: on => Settings.set("touchTyping", on) }
	}
}
