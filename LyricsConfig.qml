import QtQuick

// Config › Lyrics: the song's words on the desktop (DesktopLyrics.qml): on or off, which side, how
// big, how much the sung line grows, how many lines before and after it, and their color.
// Every change shows on the desktop at once, while a song with timed words plays.
Column {
	id: root
	width: parent.width
	spacing: 12

	SettingCard {
		title: "Lyrics on the desktop"
		about: "The words of the song playing, over your wallpaper, rolling up as it plays. Drag them up or down to move them. They show for songs whose words come with times."
		side: Toggle {
			on: Settings.desktopLyrics
			onToggled: on => {
				Settings.set("desktopLyrics", on);
				if (on && !Settings.lyrics) Settings.set("lyrics", true);
			}
		}
	}

	SettingCard {
		title: "Side"
		about: "Where on the screen they sit, and which way the lines line up."
		side: PillButton {
			height: 34
			visible: Math.abs(Settings.lyricsY - 0.5) > 0.01
			text: "Back to the middle"
			icon: "updown"
			onClicked: Settings.set("lyricsY", 0.5)
		}
		Row {
			spacing: 10
			Repeater {
				model: [{ id: "left", name: "Left" }, { id: "center", name: "Center" }, { id: "right", name: "Right" }]
				PillButton {
					required property var modelData
					text: modelData.name
					strong: (["left", "right"].includes(Settings.lyricsSide) ? Settings.lyricsSide : "center") === modelData.id
					onClicked: Settings.set("lyricsSide", modelData.id)
				}
			}
		}
	}

	SettingRow {
		setting: "lyricsSize"
		title: "Text size"
		about: "How big all the words are."
		from: 0.5
		to: 2
		step: 0.05
	}

	SettingRow {
		setting: "lyricsGrow"
		title: "Sung line growth"
		about: "How much bigger the line being sung is than the rest. 100% is the same size."
		from: 1
		to: 2.2
		step: 0.05
	}

	SettingRow {
		setting: "lyricsBefore"
		title: "Lines before"
		about: "How many lines already sung stay above it."
		from: 0
		to: 6
		step: 1
		format: v => Math.round(v) === 0 ? "None" : String(Math.round(v))
	}

	SettingRow {
		setting: "lyricsAfter"
		title: "Lines after"
		about: "How many lines still to come show below it."
		from: 0
		to: 6
		step: 1
		format: v => Math.round(v) === 0 ? "None" : String(Math.round(v))
	}

	SettingCard {
		title: "Match the wallpaper"
		about: "Colors the words from what is behind them on your wallpaper instead of plain white: a light shade of its colors, or a dark one where the wallpaper is bright."
		side: Toggle {
			on: Settings.lyricsTint
			onToggled: on => Settings.set("lyricsTint", on)
		}
	}
}
