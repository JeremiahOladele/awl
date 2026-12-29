import Quickshell
import Quickshell.Services.Pipewire
import QtQuick

// Sound: where sound comes out and how loud, which microphone listens and how loud, and the
// wallpaper's own volume. Each app's volume is in the mixer (click the speaker by the volume slider).
SettingsPage {
	id: page
	readonly property var outs: Pipewire.nodes.values.filter(n => n.audio && n.isSink && !n.isStream && n.name !== "awl_call") // (that one: voice/call-echo.py's)
	readonly property var ins: Pipewire.nodes.values.filter(n => n.audio && !n.isSink && !n.isStream
		&& String(n.properties["media.class"] ?? "").startsWith("Audio/Source"))
	readonly property var sink: Pipewire.defaultAudioSink
	readonly property var source: Pipewire.defaultAudioSource
	PwObjectTracker { objects: [page.sink, page.source].filter(n => n) }
	function label(n: var): string { return n ? (n.description || n.nickname || n.name) : ""; }
	// the apps playing now, one each (Duck.qml), shell sounds left out
	readonly property var heard: {
		const out = [], seen = {};
		for (const st of Duck.playing) {
			const k = Duck.key(st);
			if (Duck.own(st) || seen[k]) continue;
			seen[k] = true;
			out.push(st);
		}
		return out;
	}

	// apps put in Left alone (Duck.qml): never lowered, but they still lower the others
	readonly property var aloneApps: Array.from(Settings.duckApps).filter(e => e.endsWith("=alone")).map(e => e.slice(0, e.lastIndexOf("=")))
	// a device to pick, the one in use marked
	component Device: Rectangle {
		id: dev
		required property var modelData
		property bool current
		signal picked
		width: parent.width
		height: 42
		radius: 13
		color: Qt.alpha(Theme.text, current ? 0.14 : pick.containsMouse ? 0.08 : 0.035)
		Text {
			anchors { left: parent.left; leftMargin: 14; right: mark.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
			elide: Text.ElideRight
			text: page.label(dev.modelData)
			color: Theme.text
			font { pixelSize: 13; weight: dev.current ? Font.DemiBold : Font.Normal }
		}
		Icon { id: mark; visible: dev.current; anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter } name: "check"; size: 16 }
		MouseArea { id: pick; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: dev.picked() }
	}
	// how loud, and muted
	component Loudness: Row {
		id: loud
		property var node
		readonly property var audio: node?.ready ? node.audio : null
		visible: node !== null
		width: parent.width
		spacing: 12
		Icon {
			anchors.verticalCenter: parent.verticalCenter
			name: loud.audio?.muted ? "mute" : "speaker"
			size: 20
			color: loud.audio?.muted ? Theme.textDim : Theme.text
			MouseArea { anchors.fill: parent; anchors.margins: -6; cursorShape: Qt.PointingHandCursor; onClicked: if (loud.audio) loud.audio.muted = !loud.audio.muted }
		}
		LineSlider {
			anchors.verticalCenter: parent.verticalCenter
			width: parent.width - 90
			usable: loud.audio !== null
			value: Math.min(1, loud.audio?.volume ?? 0)
			onMoved: v => { if (loud.audio) { loud.audio.volume = v; loud.audio.muted = false; } }
		}
		Text {
			anchors.verticalCenter: parent.verticalCenter
			text: loud.audio ? Math.round(loud.audio.volume * 100) + "%" : ""
			color: Theme.textDim
			font.pixelSize: 13
		}
	}

	SettingCard {
		title: "Output"
		lit: page.flash === title
		about: page.sink ? "Sound comes out of " + page.label(page.sink) + "." : "No speakers or headphones found."
		Column {
			width: parent.width
			spacing: 8
			Loudness { node: page.sink }
			Repeater {
				model: page.outs.length > 1 ? page.outs : []
				Device { current: modelData === page.sink; onPicked: Pipewire.preferredDefaultAudioSink = modelData }
			}
		}
	}
	SettingCard {
		title: "Input"
		lit: page.flash === title
		about: page.source ? "Apps and voice commands listen through " + page.label(page.source) + "." : "No microphone found."
		Column {
			width: parent.width
			spacing: 8
			Loudness { node: page.source }
			Repeater {
				model: page.ins.length > 1 ? page.ins : []
				Device { current: modelData === page.source; onPicked: Pipewire.preferredDefaultAudioSource = modelData }
			}
		}
	}
	SettingRow {
		setting: "sound"
		title: "Wallpaper sound"
		about: "How loud wallpapers that come with sound play. All the way down, silent. While another sound has it lowered, the mixer's slider shows how loud it is, and moving that one brings it back."
		from: 0
		to: 1
		step: 0.05
	}
	// Sounds that overlap (Duck.qml)
	SettingCard {
		title: "When sounds overlap"
		lit: page.flash === title
		about: !Settings.duckAuto ? "Every app plays at its own volume, whatever else plays."
			: "When two apps play at once, one stays as it is and the others go quieter until it stops."
		help: "The app you're using wins while it plays, except against the first group in the list: that one stays as it is whatever you're using. Otherwise the group higher in the list wins: a call lowers music and videos, a video lowers music. Apps in the same group leave each other alone. Change a lowered app's volume yourself and it stays where you put it for as long as that call or game lasts. The speaker that shows up above the clock leaves everything alone for as long. Flare also lowers its own music while one of its tabs plays a video."
		side: Toggle { on: Settings.duckAuto; onToggled: on => Settings.set("duckAuto", on) }
		Column {
			visible: Settings.duckAuto
			width: parent.width
			spacing: 8
			Row {
				spacing: 10
				Toggle { on: Settings.duckFocus; onToggled: on => Settings.set("duckFocus", on); anchors.verticalCenter: parent.verticalCenter }
				Text { anchors.verticalCenter: parent.verticalCenter; text: "The app you're using stays loudest"; color: Theme.text; font.pixelSize: 13 }
			}
			Text { topPadding: 6; text: "Then, first to last"; color: Theme.textDim; font.pixelSize: 12 }
			Repeater {
				model: Duck.order
				Rectangle {
					id: groupRow
					required property string modelData
					required property int index
					width: parent.width
					height: 44
					radius: 13
					color: Qt.alpha(Theme.text, 0.05)
					Text { x: 14; anchors.verticalCenter: parent.verticalCenter; text: (groupRow.index + 1) + "."; color: Theme.textDim; font.pixelSize: 13 }
					Column {
						anchors { left: parent.left; leftMargin: 36; right: arrows.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
						Text { text: Duck.groupNames[groupRow.modelData] ?? groupRow.modelData; color: Theme.text; font.pixelSize: 13 }
						Text {
							width: parent.width
							elide: Text.ElideRight
							text: ({ assistant: "Claude's voice mode, ChatGPT…" + (groupRow.index === 0 ? " · stays as it is whatever you're using" : ""), calls: "Discord, Zoom, Teams, Telegram…" + (groupRow.index === 0 ? " · stays as it is whatever you're using" : ""), video: "Flare, VLC, mpv, games, browsers, and apps not listed", music: "Spotify, YouTube Music, Rhythmbox, Elisa…" })[groupRow.modelData] ?? ""
							color: Theme.textDim
							font.pixelSize: 11
						}
					}
					Row {
						id: arrows
						anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
						spacing: 4
						Repeater {
							model: [{ by: -1, mark: "▲" }, { by: 1, mark: "▼" }]
							Rectangle {
								required property var modelData
								readonly property int to: groupRow.index + modelData.by
								visible: to >= 0 && to < Duck.order.length
								width: 30; height: 30; radius: 9
								color: Qt.alpha(Theme.text, moveHit.containsMouse ? 0.12 : 0.05)
								Text { anchors.centerIn: parent; text: parent.modelData.mark; color: Theme.textDim; font.pixelSize: 11 }
								MouseArea {
									id: moveHit
									anchors.fill: parent
									hoverEnabled: true
									cursorShape: Qt.PointingHandCursor
									onClicked: {
										const o = Array.from(Duck.order);
										[o[groupRow.index], o[parent.to]] = [o[parent.to], o[groupRow.index]];
										Settings.set("duckOrder", o);
									}
								}
							}
						}
					}
				}
			}
			// apps playing now: put one in another group
			Text { visible: page.heard.length > 0; topPadding: 6; text: "Playing now: click one to move it to another group, or to Left alone"; color: Theme.textDim; font.pixelSize: 12 }
			Flow {
				width: parent.width
				spacing: 6
				Repeater {
					model: page.heard
					Rectangle {
						id: chip
						required property var modelData
						readonly property string group: Duck.groupOf(modelData)
						width: chipText.implicitWidth + 24
						height: 32
						radius: 10
						color: Qt.alpha(Theme.text, chipHit.containsMouse ? 0.12 : 0.06)
						border { width: Duck.loud.includes(modelData.id) ? 1 : 0; color: Theme.slider }
						Text {
							id: chipText
							anchors.centerIn: parent
							text: `${chip.modelData.app || chip.modelData.binary}  ·  ${Duck.groupNames[chip.group] ?? chip.group}`
							color: Theme.text
							font.pixelSize: 12
						}
						MouseArea {
							id: chipHit
							anchors.fill: parent
							hoverEnabled: true
							cursorShape: Qt.PointingHandCursor
							onClicked: { // to the next group, then Left alone, then back to the first
								const o = Duck.order.concat(["alone"]);
								Duck.setGroup(Duck.key(chip.modelData), o[(o.indexOf(chip.group) + 1) % o.length]);
							}
						}
					}
				}
			}
			// Left alone: never lowered, though they still lower the others. Listed whether they play or not
			Text {
				topPadding: 6
				width: parent.width
				wrapMode: Text.Wrap
				text: page.aloneApps.length ? "Left alone: these are never turned down, but still turn the others down as usual" : "Left alone: none yet. Click an app under Playing now until it says Left alone, and it's never turned down."
				color: Theme.textDim
				font.pixelSize: 12
			}
			Flow {
				width: parent.width
				spacing: 6
				Repeater {
					model: page.aloneApps
					Rectangle {
						id: aloneChip
						required property string modelData
						width: aloneText.implicitWidth + 44
						height: 32
						radius: 10
						color: Qt.alpha(Theme.text, 0.06)
						Text { id: aloneText; x: 12; anchors.verticalCenter: parent.verticalCenter; text: aloneChip.modelData; color: Theme.text; font.pixelSize: 12 }
						Rectangle {
							anchors { right: parent.right; rightMargin: 5; verticalCenter: parent.verticalCenter }
							width: 22; height: 22; radius: 7
							color: Qt.alpha(Theme.text, unHit.containsMouse ? 0.14 : 0)
							Text { anchors.centerIn: parent; text: "×"; color: Theme.textDim; font.pixelSize: 14 }
							MouseArea { // back in the priority list, with the group it would have on its own
								id: unHit
								anchors.fill: parent
								hoverEnabled: true
								cursorShape: Qt.PointingHandCursor
								onClicked: Settings.set("duckApps", Array.from(Settings.duckApps).filter(e => e !== aloneChip.modelData + "=alone"))
							}
						}
					}
				}
			}
		}
	}
	SettingRow {
		visible: Settings.duckAuto
		setting: "duckLevel"
		title: "How quiet the others go"
		about: "All the way left, silent while the other plays."
		from: 0
		to: 0.6
		step: 0.05
	}
	SettingCard {
		title: "Each app's volume"
		about: "Push the cursor against the middle of the right edge for the volume slider, then click the speaker for the mixer: every app playing, side by side."
	}
}
