import Quickshell
import Quickshell.Io
import QtQuick

// What Super does: Super+/ grows this up out of the middle of the bottom border, where the start menu
// opens, with every key that goes with Super (shell.qml shows it). Each row shows the key that goes with
// Super: "E  Open Files Plus". Super+/ again, or tapping Super, closes it. The list is Hyprland's own
// ($XDG_RUNTIME_DIR/awl-keys.json, as Config › Hotkeys shows it), so changed keys show as they are now.
// Workspaces 1 to 10 and the four arrows are one row each. `glass` is the shape it adds to the border.
Item {
	id: root
	property bool open: false

	property real reach: open ? 1 : 0
	Behavior on reach { NumberAnimation { duration: Theme.ms(open ? 300 : 200); easing.type: root.open ? Easing.OutQuint : Easing.InOutCubic } }
	readonly property rect glass: reach <= 0 ? Qt.rect(0, 0, 0, 0)
		: Qt.rect(x, y, width, parent.height - y + Theme.rounding * 2)

	width: Math.min(columns.implicitWidth + 56, parent.width - Theme.dock - 80)
	height: body.implicitHeight + 40
	x: Math.round((parent.width + Theme.sides.l - Theme.sides.r - width) / 2)
	y: parent.height - Theme.sides.b - height * reach
	visible: reach > 0

	property var keys: []
	FileView {
		path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/awl-keys.json"
		watchChanges: true
		printErrors: false
		onFileChanged: reload()
		onLoaded: { try { root.keys = JSON.parse(text()); } catch (e) { root.keys = []; } }
	}

	// One key as it's written on the keyboard
	function nice(k: string): string {
		const t = k.trim();
		const named = { left: "←", right: "→", up: "↑", down: "↓", space: "Space", "return": "Enter", escape: "Esc", tab: "Tab",
			"mouse:272": "Left drag", "mouse:273": "Right drag", "mouse:274": "Middle click", mouse_down: "Scroll down", mouse_up: "Scroll up",
			shift: "Shift", ctrl: "Ctrl", control: "Ctrl", alt: "Alt", print: "Print", delete: "Delete", backspace: "Backspace" };
		return named[t.toLowerCase()] ?? (t.length === 1 ? t.toUpperCase() : t.charAt(0).toUpperCase() + t.slice(1));
	}
	// The groups, each with rows of { keys: ["Shift", "F"], label }
	readonly property var groups: {
		const out = [];
		const rows = {}; // group: rows, in order
		for (const k of keys) {
			const parts = String(k.now || "").split("+").map(p => p.trim()).filter(p => p);
			if (!parts.some(p => p.toUpperCase() === "SUPER")) continue;
			const rest = parts.filter(p => p.toUpperCase() !== "SUPER");
			if (!rest.length) continue;
			if (!rows[k.group]) { rows[k.group] = []; out.push({ name: k.group, rows: rows[k.group] }); }
			rows[k.group].push({ keys: rest.map(nice), label: k.label.replace(/\s*\([^)]*\)$/, ""), id: k.id }); // the keys say "(drag with the left button)"
		}
		for (const g of out) g.rows = fold(g.rows);
		return out;
	}
	// Workspace 1, 2, ... 10 (the same keys but the number): one row "1 … 0"; the four arrows: one row
	function fold(rows: var): var {
		const out = [];
		const runs = {};
		for (const r of rows) {
			const last = r.keys[r.keys.length - 1];
			const num = /^\d$/.test(last) ? r.label.match(/^(.*?)\s*\d+$/) : null;
			const arrow = "←→↑↓".includes(last) && /^Go to the window /.test(r.label);
			const key = num ? "n|" + r.keys.slice(0, -1).join("+") + "|" + num[1] : arrow ? "a|" + r.keys.slice(0, -1).join("+") : "";
			if (!key) { out.push(r); continue; }
			if (!runs[key]) out.push(runs[key] = { run: true, mods: r.keys.slice(0, -1), label: num ? num[1] : "Go to the window that way", ends: [], rows: [] });
			runs[key].ends.push(last);
			runs[key].rows.push(r);
		}
		const folded = [];
		for (const r of out) {
			if (!r.run) folded.push(r);
			else if (r.rows.length < 3) folded.push(...r.rows); // too few to be worth one row
			else folded.push({ keys: r.mods.concat([r.label.startsWith("Go to the window") ? r.ends.join(" ") : r.ends[0] + " … " + r.ends[r.ends.length - 1]]), label: r.label });
		}
		return folded;
	}

	// Darker than plain glass, so small text stays readable over bright windows (as the start menu)
	Rectangle {
		anchors.fill: parent
		topLeftRadius: Theme.rounding
		topRightRadius: Theme.rounding
		color: Theme.shade
		opacity: root.reach
	}

	Column {
		id: body
		x: 28
		y: 22
		spacing: 16
		opacity: root.reach
		Row {
			spacing: 10
			Rectangle {
				width: superWord.implicitWidth + 18
				height: 24
				radius: 7
				color: Qt.alpha(Theme.text, 0.16)
				border { width: 1; color: Qt.alpha(Theme.text, 0.3) }
				Text { id: superWord; anchors.centerIn: parent; text: "Super"; color: Theme.text; font { pixelSize: 12; weight: Font.DemiBold } }
			}
			Text {
				anchors.verticalCenter: parent.verticalCenter
				text: "with any of these.  Super + / or tapping Super closes this."
				color: Theme.textDim
				font.pixelSize: 13
			}
		}
		Row {
			id: columns
			spacing: 34
			Repeater {
				model: root.groups
				Column {
					id: group
					required property var modelData
					spacing: 7
					Text {
						text: group.modelData.name.toUpperCase()
						color: Theme.textDim
						font { pixelSize: 11; weight: Font.DemiBold; letterSpacing: 0.8 }
					}
					Repeater {
						model: group.modelData.rows
						Row {
							id: row
							required property var modelData
							spacing: 10
							Row {
								spacing: 4
								width: 88
								Repeater {
									model: row.modelData.keys
									Rectangle {
										required property string modelData
										width: Math.max(24, cap.implicitWidth + 14)
										height: 22
										radius: 6
										color: Qt.alpha(Theme.text, 0.1)
										border { width: 1; color: Qt.alpha(Theme.text, 0.18) }
										Text { id: cap; anchors.centerIn: parent; text: parent.modelData; color: Theme.text; font { pixelSize: 11; weight: Font.DemiBold } }
									}
								}
							}
							Text {
								anchors.verticalCenter: parent.verticalCenter
								width: 206
								elide: Text.ElideRight
								text: row.modelData.label
								color: Theme.text
								font.pixelSize: 12
							}
						}
					}
				}
			}
		}
	}
}
