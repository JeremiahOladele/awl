import QtQuick

// The side panel's notifications, when there are none: "All up to date!" over a sheet of dots you
// can grab and pull like cloth (ClothField.qml). Games opens the games shelf, where you pick one to play. × or Escape in a
// game goes back to the shelf; a run left behind waits, paused. Around New Year (Party.qml) the net makes
// way for a night sky to send fireworks up in (FireworksPage.qml).
//
// Adding a game: put it in `games` below (its id, name, a line about it and its best score as
// shown), and its item under "The games" with the same id, made like Snake.qml: `active`
// (on screen with the keys) and a `leave` signal; and name it in `current`. A card shows its picture
// from `picture` if there is one, else the gamepad.
Item {
	id: root
	property bool shown: true // the panel is out, on this tab
	property bool playing: false // a game is out (setting it false goes back to "All up to date")
	property bool picking: false // the games shelf is out
	property string game: "dino" // which one is played
	readonly property bool wantsKeys: shown && playing
	readonly property Item current: game === "snake" ? snake : dino // the game with this id
	onWantsKeysChanged: if (wantsKeys) current.forceActiveFocus()
	onGameChanged: if (wantsKeys) current.forceActiveFocus()
	onPlayingChanged: if (!playing) picking = false
	onShownChanged: if (!shown && !playing) picking = false

	readonly property var games: [
		{
			id: "dino",
			name: "Dino Runner",
			about: "Jump the cacti, duck the birds",
			best: Settings.dinoBest > 0 ? "Best " + String(Math.round(Settings.dinoBest * 0.025)).padStart(5, "0") : "Not played yet",
			picture: "dino"
		},
		{
			id: "snake",
			name: "Snake",
			about: "Eat, grow, don't bite yourself",
			best: Settings.snakeBest > 0 ? "Best " + Settings.snakeBest + (Settings.snakeBest === 1 ? " apple" : " apples") : "Not played yet",
			picture: "snake"
		},
	]
	function play(which: string): void {
		game = which;
		playing = true;
	}
	function back(): void { // from a game, to the shelf
		playing = false;
		picking = true;
	}

	// ---- All up to date: a sheet of dots to pull at, and the way to the games ----
	Item {
		id: home
		anchors.fill: parent
		opacity: !root.playing && !root.picking ? 1 : 0
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(220) } }

		ClothField {
			anchors { fill: parent; margins: -2 }
			active: root.shown && home.visible && !Party.on
			visible: !Party.on
		}
		Loader {
			anchors.fill: parent
			active: Party.on
			sourceComponent: FireworksPage {
				active: root.shown && home.visible
				onGames: root.picking = true
			}
		}
		Column {
			visible: !Party.on
			anchors { centerIn: parent; verticalCenterOffset: -12 }
			spacing: 14
			Text {
				anchors.horizontalCenter: parent.horizontalCenter
				text: "All up to date!"
				color: Theme.text
				font.pixelSize: 16
			}
			PillButton {
				anchors.horizontalCenter: parent.horizontalCenter
				height: 34
				text: "Games"
				icon: "gamepad"
				onClicked: root.picking = true
			}
		}
	}

	// ---- The games shelf: pick one ----
	FocusScope {
		id: shelf
		anchors.fill: parent
		opacity: root.picking && !root.playing ? 1 : 0
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(220) } }
		onVisibleChanged: if (visible && root.shown) forceActiveFocus()
		Keys.onEscapePressed: root.picking = false

		Row {
			id: shelfHead
			anchors { left: parent.left; top: parent.top; leftMargin: 4; topMargin: 4 }
			spacing: 10
			Rectangle {
				width: 30; height: 30; radius: 10
				color: Qt.alpha(Theme.text, backHit.containsMouse ? 0.16 : 0.08)
				Icon { anchors.centerIn: parent; name: "left"; size: 14 }
				MouseArea { id: backHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.picking = false }
				Tip { visible: backHit.containsMouse; text: "Back to notifications" }
			}
			Text {
				anchors.verticalCenter: parent.verticalCenter
				text: "Games"
				color: Theme.text
				font { pixelSize: 16; weight: Font.DemiBold }
			}
		}

		Flickable {
			anchors { left: parent.left; right: parent.right; top: shelfHead.bottom; bottom: parent.bottom; topMargin: 14 }
			contentHeight: cards.height + 20
			clip: true
			boundsBehavior: Flickable.StopAtBounds
			Column {
				id: cards
				width: parent.width
				spacing: 10
				Repeater {
					model: root.games
					delegate: Rectangle {
						id: card
						required property var modelData
						width: cards.width
						height: 92
						radius: 18
						color: Qt.alpha(Theme.text, cardHit.containsMouse ? 0.13 : 0.07)
						border { width: 1; color: Qt.alpha(Theme.text, cardHit.containsMouse ? 0.22 : 0.1) }
						Behavior on color { ColorAnimation { duration: Theme.ms(140) } }

						Rectangle {
							id: art
							anchors { left: parent.left; verticalCenter: parent.verticalCenter; leftMargin: 12 }
							width: 112; height: 68; radius: 12
							color: Qt.alpha(Theme.text, 0.06)
							clip: true
							DinoScene {
								visible: card.modelData.picture === "dino"
								anchors.centerIn: parent
								width: 108; height: 42
								opacity: 0.85
							}
							SnakeArt {
								visible: card.modelData.picture === "snake"
								anchors.centerIn: parent
								width: 108; height: 42
								opacity: 0.9
							}
							Icon {
								visible: !card.modelData.picture
								anchors.centerIn: parent
								name: "gamepad"; size: 30
							}
						}
						Column {
							anchors { left: art.right; right: go.left; verticalCenter: parent.verticalCenter; leftMargin: 14; rightMargin: 8 }
							spacing: 3
							Text { width: parent.width; elide: Text.ElideRight; text: card.modelData.name; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
							Text { width: parent.width; elide: Text.ElideRight; text: card.modelData.about; color: Theme.textDim; font.pixelSize: 12 }
							Text { width: parent.width; elide: Text.ElideRight; text: card.modelData.best; color: Theme.textDim; opacity: 0.8; font { pixelSize: 11; family: "monospace" } }
						}
						Rectangle {
							id: go
							anchors { right: parent.right; verticalCenter: parent.verticalCenter; rightMargin: 14 }
							width: 34; height: 34; radius: 17
							color: cardHit.containsMouse ? Theme.slider : Qt.alpha(Theme.text, 0.1)
							Icon { anchors.centerIn: parent; name: "play"; size: 14; color: cardHit.containsMouse ? Theme.ink : Theme.text }
						}
						MouseArea { id: cardHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.play(card.modelData.id) }
					}
				}
				Text {
					width: parent.width
					horizontalAlignment: Text.AlignHCenter
					topPadding: 6
					text: "More games are on the way."
					color: Theme.textDim
					opacity: 0.7
					font.pixelSize: 12
				}
			}
		}
	}

	// ---- The games ----
	Item {
		anchors.fill: parent
		opacity: root.playing ? 1 : 0
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(220) } }

		DinoRunner {
			id: dino
			anchors.fill: parent
			visible: root.game === "dino"
			active: root.wantsKeys && root.game === "dino"
			onLeave: root.back()
		}
		Snake {
			id: snake
			anchors.fill: parent
			visible: root.game === "snake"
			active: root.wantsKeys && root.game === "snake"
			onLeave: root.back()
		}
		Rectangle {
			width: 34; height: 34; radius: 11
			color: Qt.alpha(Theme.slider, leaveHit.containsMouse ? 1 : 0.85)
			Icon { anchors.centerIn: parent; name: "close"; size: 14; color: Theme.ink; stroke: 2.2 }
			MouseArea { id: leaveHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.back() }
			Tip { visible: leaveHit.containsMouse; text: "Back to the games" }
		}
	}

	// The dino game's own dino, cloud and cactus, in the panel's colors (from its sprite sheet)
	component DinoScene: Canvas {
		id: scene
		readonly property string sheet: dino.sheet
		onSheetChanged: loadImage(sheet)
		Component.onCompleted: loadImage(sheet)
		onImageLoaded: requestPaint()
		onWidthChanged: requestPaint()
		onPaint: {
			const ctx = getContext("2d");
			ctx.clearRect(0, 0, width, height);
			if (!isImageLoaded(sheet)) return;
			ctx.save();
			const k = Math.min(width / 240, height / 90); // drawn at 240 by 90, fitted
			ctx.translate((width - 240 * k) / 2, (height - 90 * k) / 2);
			ctx.scale(k, k);
			// From the game's big sheet: source spots are at twice the size drawn
			ctx.drawImage(sheet, 2, 104, 480, 24, 0, 64, 240, 12);   // ground
			ctx.drawImage(sheet, 166, 2, 92, 28, 118, 8, 46, 14);    // cloud
			ctx.drawImage(sheet, 1678, 2, 88, 94, 34, 30, 44, 47);   // dino
			ctx.drawImage(sheet, 446, 2, 34, 70, 176, 42, 17, 35);   // cactus
			ctx.restore();
		}
	}
}
