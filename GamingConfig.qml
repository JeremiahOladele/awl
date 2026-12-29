import Quickshell.Services.UPower
import QtQuick

// Config › Gaming: gaming mode on or off, and what it does while it's on (Settings.game*, read
// through Mode.qml). None of it changes your other settings: they come back when it's turned off.
Column {
	id: root
	width: parent.width
	spacing: 12

	readonly property var came: ({ gameEdges: true, gameBlur: true, gameWallpaper: true, gameLyrics: true, gameMusic: true, gameNotes: "all",
		gameLex: true, gameReplay: false, gameAwake: true, gamePower: false })
	readonly property bool changed: Object.keys(came).some(k => Settings[k] !== came[k])

	component Head: Text {
		topPadding: 10
		leftPadding: 6
		color: Theme.textDim
		font { pixelSize: 13; weight: Font.DemiBold }
	}
	component Choice: SettingCard {
		id: choice
		property string setting
		property bool usable: true
		side: Toggle { visible: choice.usable; on: Settings[choice.setting]; onToggled: on => Settings.set(choice.setting, on) }
	}

	SettingCard {
		title: "Gaming mode"
		about: (Mode.gaming ? "On now." : "Off now.") + " Super+G switches it anywhere, and so does Gaming in the status menu. What you pick below only counts while it's on."
		side: Toggle { on: Mode.gaming; onToggled: on => Mode.setMode(on ? "gaming" : "regular") }
	}

	Head { text: "Turn off while gaming" }
	Choice { setting: "gameEdges"; title: "Screen edges"; about: "Pushing the cursor against an edge opens nothing, so a game never pulls out a menu." }
	Choice { setting: "gameBlur"; title: "Blur and live glass"; about: "Nothing is blurred behind awl or your windows. This gives a game the most room on the graphics chip." }
	Choice { setting: "gameWallpaper"; title: "Moving wallpapers"; about: "They stand still, on a picture of themselves." }
	Choice { setting: "gameLyrics"; title: "Desktop lyrics"; about: "Turn this off to keep the lyrics. To see them over a full screen game, turn on “Over every app” under Lyrics too." }
	Choice { setting: "gameMusic"; title: "Music in the island"; about: "The island doesn't come out for songs and videos. They keep playing." }
	Choice { setting: "gameLex"; title: "Lex"; about: "Lex stops listening, and frees the memory he uses." }
	Choice { setting: "gameReplay"; title: "Instant replay"; about: "Clipper stops keeping the last seconds ready. Leave this off if you want to save clips of your games." }

	Head { text: "Notifications" }
	SettingCard {
		id: notes
		title: "In the island"
		readonly property var choices: [
			{ id: "all", name: "All", about: "Every notification shows for a moment." },
			{ id: "urgent", name: "Only urgent", about: "Only the ones an app marks as urgent show. The rest wait in the side panel." },
			{ id: "none", name: "None", about: "None show. They all wait in the side panel." }
		]
		about: (choices.find(c => c.id === Settings.gameNotes) ?? choices[0]).about + (Settings.islandNotes ? "" : " (Notifications are off altogether under Island.)")
		Flow {
			width: parent.width
			spacing: 10
			Repeater {
				model: notes.choices
				PillButton {
					required property var modelData
					text: modelData.name
					strong: Settings.gameNotes === modelData.id
					onClicked: Settings.set("gameNotes", modelData.id)
				}
			}
		}
	}

	Head { text: "Turn on while gaming" }
	Choice { setting: "gameAwake"; title: "Keep awake"; about: "The screen doesn't dim, lock or turn off while you play with a controller. Closing the lid still sleeps." }
	Choice {
		setting: "gamePower"
		title: "Full power"
		usable: PowerProfiles.hasPerformanceProfile
		about: usable ? "Uses the performance power profile, then goes back to the one you had. Faster on some computers, but warmer, louder and harder on the battery."
			: "This computer has no performance power profile to switch to."
	}

	PillButton {
		visible: root.changed
		anchors.horizontalCenter: parent.horizontalCenter
		icon: "undo"
		text: "Back to how it came"
		onClicked: { for (const k in root.came) Settings.set(k, root.came[k]); }
	}
}
