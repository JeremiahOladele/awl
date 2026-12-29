import QtQuick
import QtQuick.Effects
import QtQuick.Shapes

// Config › Motion: how a new wallpaper comes in (WallpaperView.qml), with a small one to watch.
Column {
	id: root
	property bool showing: false // the page is on screen: the sample plays
	width: parent.width
	spacing: 12

	SettingCard {
		title: "Moving wallpapers"
		about: Settings.wallMoving ? "Wallpapers that move do. They keep the graphics chip working all the time they show." : "Held still: a picture of the wallpaper, which costs next to nothing."
		side: Toggle { on: Settings.wallMoving; onToggled: on => Settings.set("wallMoving", on) }
	}
	SettingCard {
		title: "Wallpaper change"
		about: "How the next wallpaper comes in when you pick one."
		side: Row {
			spacing: 10
			visible: ["shapes"].includes(Settings.wallSwap)
			Text { anchors.verticalCenter: parent.verticalCenter; text: "Spin"; color: Theme.textDim; font.pixelSize: 13 }
			Toggle { on: Settings.wallSpin; onToggled: on => Settings.set("wallSpin", on) }
		}
		Column {
			width: parent.width
			spacing: 14
			Row {
				spacing: 10
				Repeater {
					model: [{ id: "shapes", name: "Shapes" }, { id: "circle", name: "Circle" }, { id: "fade", name: "Fade" }, { id: "instant", name: "Instant" }]
					PillButton {
						required property var modelData
						text: modelData.name
						strong: Settings.wallSwap === modelData.id
						onClicked: { Settings.set("wallSwap", modelData.id); sample.again(); }
					}
				}
			}
			// The same thing, small: one color coming in over another, again and again
			Rectangle {
				id: sample
				width: parent.width
				height: 120
				radius: 16
				color: "transparent"
				readonly property string way: Settings.wallSwap
				property int sides: 4
				property real turn: 0
				property real grow: 0
				property bool swapped: false // which of the two colors is coming in
				function again(): void { play.stop(); grow = 0; play.start(); }
				onWayChanged: again()
				readonly property color older: swapped ? Theme.slider : Qt.darker(Theme.slider, 2)
				readonly property color newer: swapped ? Qt.darker(Theme.slider, 2) : Theme.slider
				// kept inside the rounded box
				Rectangle { id: round; anchors.fill: parent; radius: parent.radius; visible: false; layer.enabled: true }
				Item {
					anchors.fill: parent
					layer.enabled: true
					layer.effect: MultiEffect { maskEnabled: true; maskSource: round }
					Rectangle { anchors.fill: parent; color: sample.older }
					Rectangle { // fade and instant
						anchors.fill: parent
						color: sample.newer
						visible: sample.way === "fade" || sample.way === "instant"
						opacity: sample.way === "instant" ? (sample.grow > 0 ? 1 : 0) : sample.grow
					}
					Shape { // shapes and circle
						id: grown
						anchors.fill: parent
						visible: !(sample.way === "fade" || sample.way === "instant")
						preferredRendererType: Shape.CurveRenderer
						readonly property real reach: Math.hypot(width, height) / 2 * 1.08
						ShapePath {
							fillColor: sample.newer
							strokeColor: sample.newer
							strokeWidth: 10 * sample.grow
							joinStyle: ShapePath.RoundJoin
							PathPolyline {
								path: {
									const points = [], n = sample.way === "circle" ? 48 : sample.sides;
									const r = grown.reach * sample.grow / Math.cos(Math.PI / n);
									const spin = Settings.wallSpin && sample.way === "shapes" ? 40 * sample.grow : 0;
									const turn = (sample.turn + spin) * Math.PI / 180;
									for (let i = 0; i <= n; i++) {
										const a = turn - Math.PI / 2 + i * 2 * Math.PI / n;
										points.push(Qt.point(sample.width / 2 + r * Math.cos(a), sample.height / 2 + r * Math.sin(a)));
									}
									return points;
								}
							}
						}
					}
				}
				SequentialAnimation {
					id: play
					running: root.showing
					loops: Animation.Infinite
					ScriptAction { script: { sample.sides = 3 + Math.floor(Math.random() * 4); sample.turn = Math.random() * 360; } }
					NumberAnimation {
						target: sample
						property: "grow"
						from: 0
						to: 1
						duration: sample.way === "instant" ? 0 : Math.max(0.05, Settings.wallSwapTime) * 1000
						easing.type: Easing.InOutQuad
					}
					PauseAnimation { duration: 900 }
					ScriptAction { script: { sample.swapped = !sample.swapped; sample.grow = 0; } }
				}
			}
		}
	}

	SettingRow {
		setting: "wallSwapTime"
		title: "Wallpaper change speed"
		about: Settings.wallSwap === "instant" ? "Instant has no animation." : "How long it takes, in seconds. Shorter is quicker."
		usable: Settings.wallSwap !== "instant"
		from: 0.2
		to: 3
		step: 0.1
		format: v => v.toFixed(1) + " s"
	}
}
