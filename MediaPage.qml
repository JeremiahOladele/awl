import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import QtQuick
import QtQuick.Effects
import QtQuick.Shapes

// The top panel's Media tab: a bigger island. The track's picture in a ring that moves with the
// sound, its name, artist and album, where it is (drag or click the wave to move there), shuffle,
// back, play/pause, forward and repeat, and its volume. Beside it the words, if LRCLIB has them
// (the line being sung lit; a click on a line goes there), and which app it comes from: a click goes
// to that app, the arrow picks another one that plays (Media.picked), or the built-in Spotify or
// YouTube Music (SpotifyView, YouTubeView: Flare keeps them), which then take the whole tab.
Item {
	id: root
	property bool shown: false
	property var dash: null // the top panel (Dashboard.qml), for the built-in ones
	readonly property string mode: Media.picked === "builtin:sp" ? "sp" : Media.picked === "builtin:yt" ? "yt" : "player"
	readonly property var p: mode === "player" ? Media.panel : null
	// How big the panel is to be for it
	readonly property real wantWidth: mode === "sp" ? 980 : mode === "yt" ? 1060 : p === null ? 700 : 880
	readonly property real wantHeight: mode === "sp" ? (builtIn.item?.wantHeight ?? 580) : mode === "yt" ? 640 : 300
	readonly property bool wantsKeys: builtIn.item?.wantsKeys ?? false
	readonly property bool playing: p?.isPlaying ?? false
	readonly property bool can: p?.canControl ?? false

	// Opening: things fade and rise in one after another
	property real time: 0
	NumberAnimation on time { id: opening; from: 0; to: 1; duration: Theme.ms(1100); running: false }
	onShownChanged: if (shown) opening.restart()
	Component.onCompleted: if (shown) opening.restart()
	function part(n: int): real {
		const t = Math.max(0, Math.min(1, (time - n * 0.08) / 0.55));
		return 1 - Math.pow(1 - t, 3);
	}

	// ---- Where it is: MPRIS only tells where it was, so ask again a few times a second ----
	Timer {
		interval: 250
		repeat: true
		running: root.shown && root.playing && (root.p?.positionSupported ?? false)
		onTriggered: root.p.positionChanged()
	}
	readonly property real length: p?.lengthSupported ? p.length : 0
	readonly property real position: Media.placeOf(p)
	readonly property bool seekable: can && (p?.canSeek ?? false) && (p?.positionSupported ?? false) && length > 0
	function clock(seconds: real): string {
		const s = Math.max(0, Math.floor(seconds));
		const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, r = String(s % 60).padStart(2, "0");
		return h > 0 ? `${h}:${String(m).padStart(2, "0")}:${r}` : `${m}:${r}`;
	}
	function seek(seconds: real): void {
		if (seekable) root.p.position = Math.max(0, Math.min(length - 0.5, seconds));
	}

	// ---- Its volume: the player's own, or else its sound streams' (as the mixer sets them) ----
	readonly property var streams: Media.streamsOf(p)
	// all playback streams are tracked while the tab is open, not just the player's: a stream's
	// properties are empty until tracked, so tracking only those picked by them looped (see NamePlate)
	PwObjectTracker { objects: root.shown ? Pipewire.nodes.values.filter(n => n.isStream && n.isSink) : [] }
	readonly property bool ownVolume: can && (p?.volumeSupported ?? false)
	readonly property bool canVolume: ownVolume || streams.some(n => n.audio)
	readonly property real volume: ownVolume ? p.volume : streams.find(n => n.audio)?.audio.volume ?? 0
	readonly property bool muted: ownVolume ? volume <= 0.001 : streams.length > 0 && streams.every(n => n.audio?.muted)
	property real before: 0.6 // the volume to go back to after muting the player's own
	function setVolume(v: real): void {
		if (ownVolume) root.p.volume = v;
		else for (const n of streams) if (n.audio) { n.audio.volume = v; Duck.byHand(n, v); if (v > 0) n.audio.muted = false; }
	}
	function toggleMute(): void {
		if (ownVolume) {
			if (muted) root.p.volume = before;
			else { before = volume; root.p.volume = 0; }
		} else {
			const to = !muted;
			for (const n of streams) if (n.audio) n.audio.muted = to;
		}
	}

	// ---- The ring: how loud each pitch is (scripts/spectrum.py), only while shown and playing ----
	readonly property int barCount: 72
	property var bars: []
	Process {
		id: spectrum
		running: root.shown && root.playing && root.mode === "player"
		// AWL_SPECTRUM_WAV: a sound file to show instead of the speakers, for tests
		command: ["python3", Quickshell.shellPath("scripts/spectrum.py"), String(root.barCount / 2)]
			.concat(Quickshell.env("AWL_SPECTRUM_WAV") ? [Quickshell.env("AWL_SPECTRUM_WAV")] : [])
		stdout: SplitParser { onRead: line => root.bars = line.split(" ").map(Number) }
		onRunningChanged: if (!running) root.bars = []
	}
	// Low pitches at the top, mirrored left and right
	function barLevel(i: int): real {
		const half = barCount / 2;
		return bars[i < half ? i : barCount - 1 - i] ?? 0;
	}

	// ---- The words ----
	Binding { target: Lyrics; property: "tabOpen"; value: root.shown && root.mode === "player" }
	readonly property int line: Lyrics.state === "synced" ? Lyrics.lineAt(position) : -1

	component Card: Rectangle {
		property int order: 0
		readonly property real fill: root.part(order)
		radius: 20
		color: Qt.alpha(Theme.text, 0.065)
		opacity: Math.min(1, fill * 2)
		transform: Translate { y: (1 - fill) * 16 }
	}
	component Label: Text {
		color: Theme.text
		textFormat: Text.PlainText
		elide: Text.ElideRight
		font.pixelSize: 13
	}
	// A round button with an icon; `lit` for shuffle and repeat when on
	component Round: RoundIcon {}

	// ================================================================ Nothing to show
	Column {
		anchors { horizontalCenter: parent.horizontalCenter; verticalCenter: parent.verticalCenter; verticalCenterOffset: -30 }
		visible: root.mode === "player" && root.p === null
		opacity: root.part(0)
		spacing: 8
		Icon { anchors.horizontalCenter: parent.horizontalCenter; name: "music"; size: 40; color: Theme.textDim }
		Label { anchors.horizontalCenter: parent.horizontalCenter; text: "Nothing is playing"; font { pixelSize: 17; weight: Font.DemiBold } }
		Label {
			anchors.horizontalCenter: parent.horizontalCenter
			width: Math.min(implicitWidth, root.width - 40)
			horizontalAlignment: Text.AlignHCenter
			wrapMode: Text.Wrap
			text: "Play music or a video in any app and it shows here, or play from Spotify or YouTube Music right here."
			color: Theme.textDim
		}
	}
	SourcePick {
		id: emptyPick
		visible: root.mode === "player" && root.p === null
		opacity: root.part(1)
		anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom }
		width: 300
		up: true
		room: root.height - 56
	}

	// ================================================================ Built in: Spotify, YouTube Music
	Loader {
		id: builtIn
		anchors.fill: parent
		active: root.mode !== "player"
		source: root.mode === "sp" ? "SpotifyView.qml" : root.mode === "yt" ? "YouTubeView.qml" : ""
		onLoaded: {
			item.shown = Qt.binding(() => root.shown);
			item.dash = Qt.binding(() => root.dash);
		}
	}

	// ================================================================ The player
	Card {
		id: player
		visible: root.mode === "player" && root.p !== null
		order: 0
		anchors { left: parent.left; top: parent.top; bottom: parent.bottom; right: side.left; rightMargin: 12 }

		// ---- The picture in its ring ----
		Item {
			id: ringBox
			x: 12
			anchors.verticalCenter: parent.verticalCenter
			width: Math.min(236, parent.height - 16)
			height: width
			readonly property real artSize: width * 0.66
			readonly property real inner: artSize / 2 + 9
			readonly property real reach: width / 2 - inner - 4

			Repeater {
				model: root.barCount
				Item {
					id: bar
					required property int index
					anchors.fill: parent
					rotation: index * 360 / root.barCount
					readonly property real level: root.barLevel(index)
					Rectangle {
						x: (parent.width - width) / 2
						y: parent.height / 2 - ringBox.inner - height
						width: 3.4
						height: width + bar.level * ringBox.reach
						radius: width / 2
						color: Qt.alpha(Theme.text, 0.5 + 0.5 * bar.level)
						Behavior on height { NumberAnimation { duration: 60 } }
					}
				}
			}

			Item {
				id: art
				anchors.centerIn: parent
				width: ringBox.artSize
				height: width
				readonly property string url: root.p?.trackArtUrl ?? ""
				Rectangle { anchors.fill: parent; radius: width / 2; color: Qt.alpha(Theme.text, 0.1) }
				Icon { visible: pic.status !== Image.Ready; anchors.centerIn: parent; name: "music"; size: 44; color: Theme.textDim }
				Image {
					id: pic
					anchors.fill: parent
					visible: false
					source: art.url
					sourceSize: Qt.size(320, 320)
					fillMode: Image.PreserveAspectCrop
					asynchronous: true
				}
				Rectangle { id: artMask; anchors.fill: parent; radius: width / 2; visible: false; layer.enabled: true }
				MultiEffect {
					anchors.fill: parent
					visible: pic.status === Image.Ready
					source: pic
					maskEnabled: true
					maskSource: artMask
				}
				// A click goes to the app it plays in
				MouseArea {
					anchors.fill: parent
					cursorShape: Qt.PointingHandCursor
					onClicked: Media.raise(root.p)
				}
			}
		}

		// ---- Its name, where it is, the buttons, the volume ----
		Column {
			id: info
			anchors { left: ringBox.right; leftMargin: 16; right: parent.right; rightMargin: 20; verticalCenter: parent.verticalCenter }
			spacing: 0

			Label {
				width: parent.width
				text: root.p?.trackTitle || root.p?.identity || "Playing"
				font { pixelSize: 22; weight: Font.DemiBold }
			}
			Label {
				width: parent.width
				topPadding: 2
				text: root.p?.trackArtist || Media.appName(root.p)
				color: Theme.textDim
				font.pixelSize: 15
			}
			Label {
				width: parent.width
				topPadding: 2
				text: root.p?.trackAlbum || "Unknown album"
				color: root.p?.trackAlbum ? Theme.text : Theme.textDim
				font.pixelSize: 14
			}

			Item { width: 1; height: 18 }

			// Where it is: the part played waves while it plays
			Item {
				width: parent.width
				height: 32
				Label {
					id: at
					anchors.verticalCenter: parent.verticalCenter
					width: 46
					horizontalAlignment: Text.AlignLeft
					text: root.length > 0 ? root.clock(wave.dragging ? wave.preview * root.length : root.position) : "--:--"
					color: Theme.textDim
					font { pixelSize: 12; features: ({ "tnum": 1 }) }
				}
				Wave {
					id: wave
					anchors { left: at.right; right: total.left; leftMargin: 4; rightMargin: 8; verticalCenter: parent.verticalCenter }
					height: 32
					value: root.length > 0 ? Math.min(1, root.position / root.length) : 0
					moving: root.playing && root.shown
					usable: root.seekable
					onPicked: share => root.seek(share * root.length)
				}
				Label {
					id: total
					anchors { right: parent.right; verticalCenter: parent.verticalCenter }
					width: 46
					horizontalAlignment: Text.AlignRight
					text: root.length > 0 ? root.clock(root.length) : "--:--"
					color: Theme.textDim
					font { pixelSize: 12; features: ({ "tnum": 1 }) }
				}
			}

			Item { width: 1; height: 12 }

			// Shuffle, back, play/pause, forward, repeat
			Row {
				anchors.horizontalCenter: parent.horizontalCenter
				spacing: 8
				Round {
					anchors.verticalCenter: parent.verticalCenter
					width: 40; height: 40
					icon: "shuffle"
					iconSize: 17
					usable: root.can && (root.p?.shuffleSupported ?? false)
					lit: root.p?.shuffle ?? false
					onClicked: root.p.shuffle = !root.p.shuffle
				}
				Round {
					anchors.verticalCenter: parent.verticalCenter
					width: 48; height: 48
					icon: "prev"
					usable: root.can && (root.p?.canGoPrevious ?? false)
					onClicked: root.p.previous()
				}
				Rectangle {
					id: play
					width: 88; height: 56; radius: 28
					opacity: root.can && (root.p?.canTogglePlaying ?? false) ? 1 : 0.4
					color: Qt.lighter(Theme.slider, playArea.pressed ? 0.9 : playArea.containsMouse ? 1.12 : 1)
					Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
					Icon {
						anchors.centerIn: parent
						name: root.playing ? "pause" : "play"
						size: 22
						stroke: 2.4
						color: Theme.ink
						fill: root.playing ? "transparent" : Theme.ink
					}
					MouseArea {
						id: playArea
						anchors.fill: parent
						enabled: root.can && (root.p?.canTogglePlaying ?? false)
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onClicked: root.p.togglePlaying()
					}
				}
				Round {
					anchors.verticalCenter: parent.verticalCenter
					width: 48; height: 48
					icon: "next"
					usable: root.can && (root.p?.canGoNext ?? false)
					onClicked: root.p.next()
				}
				Round {
					anchors.verticalCenter: parent.verticalCenter
					width: 40; height: 40
					readonly property int loop: root.p?.loopState ?? MprisLoopState.None
					icon: loop === MprisLoopState.Track ? "repeatone" : "repeat"
					iconSize: 17
					usable: root.can && (root.p?.loopSupported ?? false)
					lit: loop !== MprisLoopState.None
					// off, the whole list, this track, off
					onClicked: root.p.loopState = loop === MprisLoopState.None ? MprisLoopState.Playlist
						: loop === MprisLoopState.Playlist ? MprisLoopState.Track : MprisLoopState.None
				}
			}

			Item { width: 1; height: 14 }

			// Its volume
			Item {
				width: parent.width
				height: 24
				opacity: root.canVolume ? 1 : 0.4
				Rectangle {
					id: speaker
					anchors.verticalCenter: parent.verticalCenter
					width: 30; height: 30; radius: 15
					color: Qt.alpha(Theme.text, muteArea.containsMouse && root.canVolume ? 0.12 : 0)
					Icon {
						anchors.centerIn: parent
						name: root.muted || !root.canVolume ? "mute" : "speaker"
						size: 17
					}
					MouseArea {
						id: muteArea
						anchors.fill: parent
						enabled: root.canVolume
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onClicked: root.toggleMute()
					}
				}
				LineSlider {
					id: loudness
					anchors { left: speaker.right; leftMargin: 8; right: percent.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
					height: 6
					bar: true
					usable: root.canVolume
					value: root.muted ? 0 : Math.min(1, root.volume)
					onMoved: v => root.setVolume(v)
				}
				Label {
					id: percent
					anchors { right: parent.right; verticalCenter: parent.verticalCenter }
					width: 40
					horizontalAlignment: Text.AlignRight
					text: !root.canVolume ? "" : root.muted ? "Off" : Math.round(root.volume * 100) + "%"
					color: Theme.textDim
					font { pixelSize: 12; features: ({ "tnum": 1 }) }
				}
				Tip {
					visible: !root.canVolume && volumeHover.hovered
					text: "This app doesn't let its volume be set from outside"
				}
				HoverHandler { id: volumeHover }
			}
		}
	}

	// ================================================================ Words, and where it comes from
	Item {
		id: side
		visible: root.mode === "player" && root.p !== null
		anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
		width: Math.min(300, parent.width * 0.34)

		Card {
			id: words
			order: 1
			anchors { left: parent.left; right: parent.right; top: parent.top; bottom: source.top; bottomMargin: 10 }
			clip: true

			Row {
				id: wordsHead
				x: 18; y: 14
				spacing: 8
				Icon { anchors.verticalCenter: parent.verticalCenter; name: "lyrics"; size: 18 }
				Label { anchors.verticalCenter: parent.verticalCenter; text: "Lyrics"; font { pixelSize: 15; weight: Font.DemiBold } }
			}
			Round {
				id: moreButton
				anchors { right: parent.right; rightMargin: 10; verticalCenter: wordsHead.verticalCenter }
				width: 30; height: 30
				icon: "more"
				iconSize: 16
				color: Qt.alpha(Theme.text, moreMenu.visible ? 0.14 : 0)
				onClicked: moreMenu.visible = !moreMenu.visible
			}
			LyricsToggle {
				anchors { right: moreButton.left; rightMargin: 4; verticalCenter: wordsHead.verticalCenter }
				width: 30; height: 30
				icon: "screen"
			}

			// ---- Synced: the line being sung lit, the next ones dim ----
			ListView {
				id: sung
				anchors { left: parent.left; right: parent.right; top: wordsHead.bottom; bottom: parent.bottom; topMargin: 10; leftMargin: 18; rightMargin: 14; bottomMargin: 8 }
				visible: Lyrics.state === "synced"
				model: Lyrics.state === "synced" ? Lyrics.lines : []
				spacing: 8
				clip: true
				boundsBehavior: Flickable.StopAtBounds
				// Follows the song: the sung line a little below the top, the one before still showing.
				// Scrolled by hand, it comes back at the next line.
				currentIndex: Math.max(0, root.line)
				highlight: Item {}
				highlightFollowsCurrentItem: true
				highlightRangeMode: ListView.ApplyRange
				preferredHighlightBegin: height * 0.22
				preferredHighlightEnd: height * 0.22 + 30
				highlightMoveDuration: Theme.ms(450)
				// Room below the last line, so it too can come up to where the sung one goes
				footer: Item { width: 1; height: sung.height * 0.6 }
				delegate: Text {
					required property var modelData
					required property int index
					width: sung.width
					wrapMode: Text.Wrap
					textFormat: Text.PlainText
					text: modelData[1]
					readonly property bool now: index === root.line
					color: now ? Theme.text : Qt.alpha(Theme.text, index < root.line ? 0.32 : 0.5)
					font { pixelSize: 15; weight: now ? Font.DemiBold : Font.Normal }
					Behavior on color { ColorAnimation { duration: Theme.ms(250) } }
					MouseArea {
						anchors.fill: parent
						enabled: root.seekable
						cursorShape: Qt.PointingHandCursor
						onClicked: root.seek(parent.modelData[0])
					}
				}
			}

			// ---- Only the words ----
			Flickable {
				anchors { left: parent.left; right: parent.right; top: wordsHead.bottom; bottom: parent.bottom; topMargin: 10; leftMargin: 18; rightMargin: 14; bottomMargin: 8 }
				visible: Lyrics.state === "plain"
				contentHeight: plainText.height
				clip: true
				boundsBehavior: Flickable.StopAtBounds
				Text {
					id: plainText
					width: parent.width
					wrapMode: Text.Wrap
					textFormat: Text.PlainText
					text: Lyrics.plain
					color: Qt.alpha(Theme.text, 0.75)
					lineHeight: 1.25
					font.pixelSize: 14
				}
			}

			// ---- Looking, none, offline, off ----
			Column {
				anchors { horizontalCenter: parent.horizontalCenter; verticalCenter: parent.verticalCenter; verticalCenterOffset: 14 }
				width: parent.width - 36
				visible: !["synced", "plain"].includes(Lyrics.state)
				spacing: 8
				Icon {
					anchors.horizontalCenter: parent.horizontalCenter
					name: ({ none: "sad", instrumental: "music", error: "globe", off: "lyrics" })[Lyrics.state] ?? "search"
					size: 38
					color: Theme.textDim
					opacity: Lyrics.state === "looking" ? 0.5 + 0.5 * Math.abs(Math.sin(root.pulse)) : 1
				}
				Label {
					width: parent.width
					horizontalAlignment: Text.AlignHCenter
					wrapMode: Text.Wrap
					text: ({ looking: "Looking for the words…", none: "No lyrics found", instrumental: "Instrumental: no words",
						error: "Couldn't reach the lyrics service", off: "Lyrics are off" })[Lyrics.state] ?? ""
					color: Theme.textDim
					font.pixelSize: 14
				}
				PillButton {
					anchors.horizontalCenter: parent.horizontalCenter
					visible: Lyrics.state === "error" || Lyrics.state === "off"
					height: 32
					text: Lyrics.state === "off" ? "Turn on" : "Try again"
					onClicked: Lyrics.state === "off" ? Settings.set("lyrics", true) : Lyrics.look(true)
				}
			}

			// ---- ⋮ ----
			Rectangle {
				id: moreMenu
				visible: false
				anchors { right: moreButton.right; top: moreButton.bottom; topMargin: 6 }
				width: 200
				height: menuItems.height + 12
				radius: 14
				color: Theme.deep
				border { width: 1; color: Qt.alpha(Theme.text, 0.1) }
				z: 5
				Column {
					id: menuItems
					x: 6; y: 6
					width: parent.width - 12
					Repeater {
						model: [
							{ name: "Look again", icon: "restart", usable: Settings.lyrics && Lyrics.key !== "", act: () => Lyrics.look(true) },
							{ name: Settings.lyrics ? "Turn lyrics off" : "Turn lyrics on", icon: Settings.lyrics ? "close" : "lyrics", usable: true,
								act: () => Settings.set("lyrics", !Settings.lyrics) },
							{ name: "Desktop lyrics settings", icon: "sliders", usable: true, act: () => Lyrics.configure() }
						]
						Rectangle {
							required property var modelData
							width: menuItems.width
							height: 36
							radius: 10
							opacity: modelData.usable ? 1 : 0.4
							color: Qt.alpha(Theme.text, itemArea.containsMouse && modelData.usable ? 0.1 : 0)
							Icon { x: 10; anchors.verticalCenter: parent.verticalCenter; name: parent.modelData.icon; size: 15 }
							Label { x: 34; anchors.verticalCenter: parent.verticalCenter; text: parent.modelData.name }
							MouseArea {
								id: itemArea
								anchors.fill: parent
								enabled: parent.modelData.usable
								hoverEnabled: true
								cursorShape: Qt.PointingHandCursor
								onClicked: { moreMenu.visible = false; parent.modelData.act(); }
							}
						}
					}
				}
			}
		}

		// ---- Where it comes from ----
		SourcePick {
			id: source
			anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
			height: 46
			opacity: root.part(2)
			up: true
			room: words.height
			player: root.p
			onOpenChanged: if (open) moreMenu.visible = false
		}
	}

	// The search icon's slow pulse while the words are looked up
	property real pulse: 0
	NumberAnimation on pulse { running: Lyrics.state === "looking" && root.shown; from: 0; to: Math.PI; duration: 1200; loops: Animation.Infinite }

	// A click elsewhere closes the menus
	TapHandler {
		enabled: moreMenu.visible || source.open || emptyPick.open
		onTapped: (point) => {
			const inMenu = (item) => {
				if (!item.visible) return false;
				const q = item.mapFromItem(root, point.position.x, point.position.y);
				return q.x >= 0 && q.y >= 0 && q.x <= item.width && q.y <= item.height;
			};
			if (!inMenu(moreMenu) && !source.holds(root, point.position.x, point.position.y) && !inMenu(moreButton)) {
				moreMenu.visible = false;
				source.close();
			}
			if (!emptyPick.holds(root, point.position.x, point.position.y)) emptyPick.close();
		}
	}
	onPChanged: { moreMenu.visible = false; source.close(); }
}
