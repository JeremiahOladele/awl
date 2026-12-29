import QtQuick

// Config › Lyrics: the song's words on the desktop (DesktopLyrics.qml): on or off, which side, how
// big, how much the sung line grows, how many lines before and after it, whether they stay over every app, and their color.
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
		title: "Over every app"
		about: "They stay in front of your windows, full screen ones too. Clicks go through to the app. In gaming mode they rest, unless you change that in Config › Gaming."
		side: Toggle {
			on: Settings.lyricsOver
			onToggled: on => Settings.set("lyricsOver", on)
		}
	}

	SettingRow {
		visible: Settings.lyricsOver // over a window they can't be dragged
		setting: "lyricsY"
		title: "Height on the screen"
		about: "Where their middle is, from the top. On the bare desktop you can also drag them."
		from: 0.05
		to: 0.95
		step: 0.01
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
			on: Settings.lyricsTint && !Settings.lyricsInverse
			onToggled: on => {
				Settings.set("lyricsTint", on);
				if (on) Settings.set("lyricsInverse", false);
			}
		}
	}

	SettingCard {
		title: "Inverse colors"
		about: "Every letter is the opposite color of what is right behind it: dark on white, light on black, orange on blue. Over a video or a game it keeps the graphics chip a little busier."
		side: Toggle {
			on: Settings.lyricsInverse
			onToggled: on => {
				Settings.set("lyricsInverse", on);
				if (on) Settings.set("lyricsTint", false);
			}
		}
	}
}
