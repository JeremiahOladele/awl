import Quickshell
import QtQuick

// Config › Island: how big the island is, how quick, which way it is turned, where it is, and what
// it shows (Settings.island*). Changing its looks shows it for a moment.
Column {
	id: root
	width: parent.width
	spacing: 12

	function show(): void {
		Quickshell.execDetached(["qs", "-p", Quickshell.shellPath("shell.qml"), "ipc", "call", "island", "demo"]);
	}
	function put(edge: string): void {
		Settings.set("islandEdge", edge);
		Settings.set("islandAt", 0.5);
		show();
	}

	readonly property string where: {
		const e = Settings.islandEdge;
		if (!e) return `Free: ${Math.round(Settings.islandX * 100)}% across the screen, ${Math.round(Settings.islandY * 100)}% down.`;
		const name = ({ t: "top", b: "bottom", l: "left", r: "right" })[e];
		const a = Settings.islandAt;
		const along = Math.abs(a - 0.5) < 0.01 ? "in the middle"
			: `${Math.round(a * 100)}% of the way ${e === "t" || e === "b" ? "across" : "down"}`;
		return `On the ${name} border, ${along}.`;
	}

	SettingCard {
		title: "The island"
		about: "What's playing and notifications show in it, over every app but the one the music plays in."
		side: PillButton { height: 34; text: "Show it"; icon: "eye"; onClicked: root.show() }
	}

	SettingRow {
		setting: "islandSize"
		title: "Size"
		about: "How big the island is."
		from: 0.7
		to: 1.6
		step: 0.05
	}

	SettingRow {
		setting: "islandSpeed"
		title: "Animation speed"
		about: "How quickly it comes, grows and goes, on top of awl's own animation speed. Higher is quicker."
		from: 0.25
		to: 3
		step: 0.05
	}

	SettingCard {
		id: turn
		title: "Turned"
		readonly property var choices: [
			{ id: "auto", name: "With its border", about: "Level on the top and bottom borders; on the left and right ones it turns to lie along them." },
			{ id: "0", name: "Level", about: "Always level, wherever it is." },
			{ id: "90", name: "Quarter right", about: "Turned a quarter to the right: reads from top to bottom." },
			{ id: "270", name: "Quarter left", about: "Turned a quarter to the left: reads from bottom to top." }
		]
		about: (choices.find(c => c.id === Settings.islandTurn) ?? choices[0]).about
		Flow {
			width: parent.width
			spacing: 10
			Repeater {
				model: turn.choices
				PillButton {
					required property var modelData
					text: modelData.name
					strong: Settings.islandTurn === modelData.id
					onClicked: Settings.set("islandTurn", modelData.id)
				}
			}
		}
	}

	SettingCard {
		title: "Where"
		about: root.where
		help: "Drag the island to move it. Near a border it holds on to that border; anywhere else it floats. Either way it snaps to a grid of places, shown while you drag. Hold Ctrl while dragging to put it exactly where you let go."
		Column {
			width: parent.width
			spacing: 10
			Text {
				width: parent.width
				wrapMode: Text.Wrap
				text: "Drag it to move it; hold Ctrl while dragging for no grid. Or put it in the middle of a border:"
				color: Theme.textDim
				font.pixelSize: 13
			}
			Flow {
				width: parent.width
				spacing: 10
				Repeater {
					model: [{ edge: "t", name: "Top" }, { edge: "b", name: "Bottom" }, { edge: "l", name: "Left" }, { edge: "r", name: "Right" }]
					PillButton {
						required property var modelData
						text: modelData.name
						strong: Settings.islandEdge === modelData.edge && Math.abs(Settings.islandAt - 0.5) < 0.01
						onClicked: root.put(modelData.edge)
					}
				}
			}
		}
	}

	SettingCard {
		title: "What's playing"
		about: Settings.islandMedia ? "Music and videos playing in apps show, with back, pause and forward." : "Off: only notifications show."
		side: Toggle { on: Settings.islandMedia; onToggled: on => Settings.set("islandMedia", on) }
	}
	SettingCard {
		title: "Notifications"
		about: Settings.islandNotes ? "New notifications show for a moment." : "Off: they only go to the side panel's Notifications."
		side: Toggle { on: Settings.islandNotes; onToggled: on => Settings.set("islandNotes", on) }
	}
}
