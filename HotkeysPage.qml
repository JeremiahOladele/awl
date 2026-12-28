import Quickshell
import Quickshell.Io
import QtQuick

// Config › Hotkeys: every key the shell binds in hyprland.lua, grouped, each one changeable. The list
// comes from Hyprland itself ($XDG_RUNTIME_DIR/awl-keys.json, written on every load); a change is kept
// in ~/.config/awl/keys.lua and Hyprland reloads to use it. Tapping Super alone (the start menu) stays.
Column {
	id: root
	width: parent.width
	spacing: 12
	property bool showing: false // the tab is open

	// ------------------------------------------------------------ the keys, as Hyprland has them
	property var keys: []
	FileView {
		id: listFile
		path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/awl-keys.json"
		watchChanges: true
		printErrors: false
		onFileChanged: reload()
		onLoaded: { try { root.keys = JSON.parse(text()); } catch (e) { root.keys = []; } root.saving = false; }
		onLoadFailed: root.keys = []
	}
	readonly property var groups: {
		const out = [];
		for (const k of keys) {
			let g = out.find(x => x.name === k.group);
			if (!g) out.push(g = { name: k.group, keys: [] });
			g.keys.push(k);
		}
		return out;
	}
	readonly property bool changedAny: keys.some(k => k.now !== k.usual)

	// ------------------------------------------------------------ keeping a change
	FileView {
		id: changesFile
		path: Quickshell.env("HOME") + "/.config/awl/keys.lua"
		printErrors: false
		blockWrites: true
	}
	property bool saving: false
	// Writes what differs from the usual keys, then has Hyprland load it.
	function keep(changes: var): void {
		const now = {};
		for (const k of keys) now[k.id] = k.now;
		Object.assign(now, changes);
		const lines = ["-- Hotkeys changed in awl's Config (Hotkeys). false: no key.", "return {"];
		for (const k of keys) if (now[k.id] !== k.usual)
			lines.push(`    ["${k.id}"] = ${now[k.id] ? JSON.stringify(now[k.id]) : "false"},`);
		lines.push("}");
		changesFile.setText(lines.join("\n") + "\n");
		saving = true;
		reloadSoon.restart();
	}
	Timer { id: reloadSoon; interval: 200; onTriggered: Quickshell.execDetached(["hyprctl", "reload"]) }
	Timer { interval: 4000; running: root.saving; onTriggered: { root.saving = false; listFile.reload(); } }

	// ------------------------------------------------------------ listening for a new key
	property string listening: ""   // the id of the key being changed
	property string held: ""        // the modifiers held so far, shown while listening
	property string clash: ""       // what the new key was already doing
	function listen(id: string): void {
		Quickshell.execDetached(["hyprctl", "dispatch", "awl_keys_off"]); // so the keys pressed don't also act
		listening = id;
		held = "";
		catcher.forceActiveFocus();
		giveUp.restart();
	}
	function stopListening(): void {
		if (!listening) return;
		listening = "";
		held = "";
		giveUp.stop();
		Quickshell.execDetached(["hyprctl", "dispatch", "awl_keys_on"]);
	}
	Timer { id: giveUp; interval: 20000; onTriggered: root.stopListening() } // never leaves the keys off for long
	Component.onDestruction: stopListening()
	onShowingChanged: if (!showing) stopListening()

	function mods(m: int): var {
		const out = [];
		if (m & Qt.MetaModifier) out.push("SUPER");
		if (m & Qt.ControlModifier) out.push("CTRL");
		if (m & Qt.AltModifier) out.push("ALT");
		if (m & Qt.ShiftModifier) out.push("SHIFT");
		return out;
	}
	readonly property var named: ({
		[Qt.Key_Tab]: "Tab", [Qt.Key_Backtab]: "Tab", [Qt.Key_Escape]: "Escape", [Qt.Key_Return]: "Return", [Qt.Key_Enter]: "KP_Enter",
		[Qt.Key_Space]: "space", [Qt.Key_Backspace]: "BackSpace", [Qt.Key_Delete]: "Delete", [Qt.Key_Insert]: "Insert",
		[Qt.Key_Home]: "Home", [Qt.Key_End]: "End", [Qt.Key_PageUp]: "Prior", [Qt.Key_PageDown]: "Next",
		[Qt.Key_Left]: "left", [Qt.Key_Right]: "right", [Qt.Key_Up]: "up", [Qt.Key_Down]: "down",
		[Qt.Key_Print]: "Print", [Qt.Key_Pause]: "Pause", [Qt.Key_Comma]: "comma", [Qt.Key_Period]: "period",
		[Qt.Key_Slash]: "slash", [Qt.Key_Semicolon]: "semicolon", [Qt.Key_Apostrophe]: "apostrophe",
		[Qt.Key_BracketLeft]: "bracketleft", [Qt.Key_BracketRight]: "bracketright", [Qt.Key_Backslash]: "backslash",
		[Qt.Key_Minus]: "minus", [Qt.Key_Equal]: "equal", [Qt.Key_QuoteLeft]: "grave",
		[Qt.Key_VolumeUp]: "XF86AudioRaiseVolume", [Qt.Key_VolumeDown]: "XF86AudioLowerVolume", [Qt.Key_VolumeMute]: "XF86AudioMute",
		[Qt.Key_MicMute]: "XF86AudioMicMute", [Qt.Key_MonBrightnessUp]: "XF86MonBrightnessUp", [Qt.Key_MonBrightnessDown]: "XF86MonBrightnessDown",
		[Qt.Key_MediaNext]: "XF86AudioNext", [Qt.Key_MediaPrevious]: "XF86AudioPrev", [Qt.Key_MediaPlay]: "XF86AudioPlay",
		[Qt.Key_MediaPause]: "XF86AudioPause", [Qt.Key_MediaTogglePlayPause]: "XF86AudioPlay", [Qt.Key_LaunchA]: "XF86LaunchA",
		[Qt.Key_Calculator]: "XF86Calculator", [Qt.Key_Explorer]: "XF86Explorer", [Qt.Key_HomePage]: "XF86HomePage"
	})
	// A key press as Hyprland writes it: "SUPER + SHIFT + E"
	function combo(event: var): string {
		const k = event.key, m = mods(event.modifiers);
		let name = "";
		if (k >= Qt.Key_A && k <= Qt.Key_Z) name = String.fromCharCode(k);
		else if (k >= Qt.Key_0 && k <= Qt.Key_9 && !(event.modifiers & Qt.ShiftModifier)) name = String.fromCharCode(k);
		else if (k >= Qt.Key_F1 && k <= Qt.Key_F35) name = "F" + (k - Qt.Key_F1 + 1);
		else if (named[k] && !(event.modifiers & Qt.ShiftModifier && k >= Qt.Key_Comma && k <= Qt.Key_QuoteLeft)) name = named[k];
		else name = "code:" + event.nativeScanCode; // anything else: the key's own number, which Hyprland takes too
		return m.concat([name]).join(" + ");
	}
	function isModifier(k: int): bool { return [Qt.Key_Meta, Qt.Key_Super_L, Qt.Key_Super_R, Qt.Key_Control, Qt.Key_Alt, Qt.Key_Shift, Qt.Key_AltGr].includes(k); }
	function choose(c: string): void {
		const id = listening;
		stopListening();
		const other = keys.find(k => k.id !== id && k.now === c);
		const changes = {};
		changes[id] = c;
		if (other) changes[other.id] = ""; // a key does one thing: the other one gives it up
		clash = other ? `${pretty(c).join(" + ")} was “${other.label}”: that one has no key now.` : "";
		keep(changes);
	}
	Item {
		id: catcher
		focus: false
		Keys.onPressed: event => {
			if (!root.listening) return;
			event.accepted = true;
			if (event.key === Qt.Key_Escape && !event.modifiers) { root.stopListening(); return; }
			if (root.isModifier(event.key)) { root.held = root.mods(event.modifiers).join(" + "); return; }
			const row = root.keys.find(k => k.id === root.listening);
			if (row && row.usual.includes("mouse")) return; // mouse keys change by their modifiers only (below)
			root.choose(root.combo(event));
		}
		Keys.onReleased: event => { if (root.listening) { root.held = root.mods(event.modifiers).join(" + "); event.accepted = true; } }
	}

	// How a key is shown: SUPER + mouse:272 -> ["Super", "Left drag"]
	function pretty(c: string): var {
		if (!c) return [];
		const words = { SUPER: "Super", CTRL: "Ctrl", CONTROL: "Ctrl", ALT: "Alt", SHIFT: "Shift", "mouse:272": "Left drag", "mouse:273": "Right drag",
			mouse_down: "Scroll down", mouse_up: "Scroll up", left: "←", right: "→", up: "↑", down: "↓", Prior: "Page up", Next: "Page down",
			space: "Space", Return: "Enter", Escape: "Esc", comma: ",", period: ".", slash: "/", semicolon: ";", apostrophe: "'", minus: "-",
			equal: "=", grave: "`", bracketleft: "[", bracketright: "]", backslash: "\\", BackSpace: "Backspace",
			XF86AudioRaiseVolume: "Volume up key", XF86AudioLowerVolume: "Volume down key", XF86AudioMute: "Mute key",
			XF86AudioMicMute: "Mic mute key", XF86MonBrightnessUp: "Brightness up key", XF86MonBrightnessDown: "Brightness down key",
			XF86AudioNext: "Next track key", XF86AudioPrev: "Previous track key", XF86AudioPlay: "Play key", XF86AudioPause: "Pause key",
			XF86LaunchA: "Mouse's desktop button" };
		return c.split("+").map(w => w.trim()).filter(w => w).map(w => words[w] ?? (w.startsWith("code:") ? "Key " + w.slice(5) : w));
	}

	// ------------------------------------------------------------ the page
	component Card: Rectangle {
		default property alias content: inner.data
		width: root.width
		height: inner.height + 36
		radius: 20
		color: Qt.alpha(Theme.text, 0.065)
		Column { id: inner; x: 22; y: 18; width: parent.width - 44; spacing: 10 }
	}
	component Cap: Rectangle { // one key, drawn as a key
		property string text
		width: Math.max(28, capText.width + 16)
		height: 26
		radius: 7
		color: Qt.alpha(Theme.text, 0.1)
		border { width: 1; color: Qt.alpha(Theme.text, 0.16) }
		Text { id: capText; anchors.centerIn: parent; text: parent.text; color: Theme.text; font.pixelSize: 12 }
	}

	Card {
		Item {
			width: parent.width
			height: Math.max(spotWords.height, spotSwitch.height)
			Column {
				id: spotWords
				width: parent.width - spotSwitch.width - 20
				spacing: 4
				Text { text: "Start menu from the bottom of the screen"; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
				Text { width: parent.width; wrapMode: Text.Wrap; text: "Push the cursor against the middle of the bottom edge and hold it there a moment."; color: Theme.textDim; font.pixelSize: 12 }
			}
			Toggle { id: spotSwitch; anchors { right: parent.right; verticalCenter: parent.verticalCenter } on: Settings.menuSpot; onToggled: on => Settings.set("menuSpot", on) }
		}
	}

	Card {
		Text { text: "Hotkeys"; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
		Text {
			width: parent.width
			wrapMode: Text.Wrap
			text: root.keys.length
				? "Click a key to change it, then press the new keys together. Esc stops listening. Tapping Super alone always opens the start menu."
				: "The hotkeys can be changed while awl runs in Hyprland. Log in to Hyprland and open this again."
			color: Theme.textDim
			font.pixelSize: 12
		}
		Text { visible: root.clash !== ""; width: parent.width; wrapMode: Text.Wrap; text: root.clash; color: Theme.warning; font.pixelSize: 12 }
		Row {
			visible: root.changedAny
			spacing: 8
			PillButton { height: 30; text: "All back to the usual keys"; icon: "undo"; onClicked: { const c = {}; for (const k of root.keys) c[k.id] = k.usual; root.clash = ""; root.keep(c); } }
		}
	}

	Repeater {
		model: root.groups
		Card {
			id: group
			required property var modelData
			Text { text: group.modelData.name; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
			Repeater {
				model: group.modelData.keys
				Rectangle {
					id: line
					required property var modelData
					readonly property bool hearing: root.listening === modelData.id
					readonly property bool mouse: modelData.usual.includes("mouse")
					width: parent.width
					height: hearing && mouse ? 76 : 40
					radius: 10
					color: Qt.alpha(Theme.text, hearing ? 0.1 : over.containsMouse ? 0.05 : 0)
					border { width: hearing ? 1 : 0; color: Theme.slider }
					MouseArea { id: over; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: line.hearing ? root.stopListening() : root.listen(line.modelData.id) }
					Text {
						x: 12
						y: 12
						width: parent.width - keysRow.width - 40
						elide: Text.ElideRight
						text: line.modelData.label
						color: Theme.text
						font.pixelSize: 13
					}
					Row {
						id: keysRow
						anchors { right: parent.right; rightMargin: 10 }
						y: 7
						spacing: 4
						// While listening: what is held so far
						Text {
							visible: line.hearing && !line.mouse
							anchors.verticalCenter: parent.verticalCenter
							text: root.held ? root.pretty(root.held).join(" + ") + " + …" : "Press the new keys…"
							color: Theme.slider
							font.pixelSize: 12
						}
						Repeater { model: line.hearing && !line.mouse ? [] : root.pretty(line.modelData.now); Cap { required property var modelData; text: modelData } }
						Text { visible: !line.hearing && line.modelData.now === ""; anchors.verticalCenter: parent.verticalCenter; text: "No key"; color: Theme.textDim; font.pixelSize: 12 }
						Text { visible: line.modelData.bad; anchors.verticalCenter: parent.verticalCenter; text: "Hyprland didn't take this key"; color: Theme.danger; font.pixelSize: 11 }
						// Changed: back to the usual one
						Rectangle {
							visible: !line.hearing && line.modelData.now !== line.modelData.usual
							anchors.verticalCenter: parent.verticalCenter
							width: 26; height: 26; radius: 13
							color: Qt.alpha(Theme.text, backHit.containsMouse ? 0.14 : 0)
							Icon { anchors.centerIn: parent; name: "undo"; size: 14; color: Theme.textDim }
							MouseArea { id: backHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { const c = {}; c[line.modelData.id] = line.modelData.usual; root.keep(c); } }
						}
						// Listening: no key at all
						PillButton { visible: line.hearing; height: 26; text: "No key"; onClicked: root.choose("") }
					}
					// A mouse key changes by the keys held with it
					Row {
						visible: line.hearing && line.mouse
						x: 12
						y: 42
						spacing: 6
						Text { anchors.verticalCenter: parent.verticalCenter; text: "Held with it:"; color: Theme.textDim; font.pixelSize: 12 }
						Repeater {
							model: ["SUPER", "CTRL", "ALT", "SHIFT"]
							Rectangle {
								required property var modelData
								readonly property var parts: line.modelData.now.split("+").map(w => w.trim())
								readonly property bool on: parts.includes(modelData)
								width: modText.width + 20; height: 26; radius: 13
								color: Qt.alpha(on ? Theme.slider : Theme.text, on ? 0.35 : modHit.containsMouse ? 0.14 : 0.07)
								Text { id: modText; anchors.centerIn: parent; text: root.pretty(modelData)[0]; color: Theme.text; font.pixelSize: 12 }
								MouseArea {
									id: modHit
									anchors.fill: parent
									hoverEnabled: true
									cursorShape: Qt.PointingHandCursor
									onClicked: {
										const button = line.modelData.usual.split("+").map(w => w.trim()).pop();
										const held = ["SUPER", "CTRL", "ALT", "SHIFT"].filter(m => m === modelData ? !parent.on : parent.parts.includes(m));
										root.choose(held.concat([button]).join(" + "));
									}
								}
							}
						}
					}
				}
			}
		}
	}
	Item { width: 1; height: 8 }
}
