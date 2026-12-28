import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import QtQuick
import QtQuick.Shapes

// The top panel's Dashboard tab: weather, you and how long the computer has been on, the time, a
// calendar, how busy the computer is, and what is playing (with a cat that taps along).
Item {
	id: root
	property bool shown: false
	// Its own size: each card is as big as what it holds, and the panel fits around them
	readonly property real gap: 10
	readonly property real weatherW: 180
	readonly property real topH: 92
	readonly property real clockW: 84
	readonly property real calendarW: 318
	readonly property real ringsW: 76
	readonly property real rowH: 250 // the calendar: month, day names and six weeks
	readonly property real mediaW: 196
	readonly property real leftW: clockW + calendarW + ringsW + 2 * gap
	readonly property real wantWidth: leftW + gap + mediaW
	readonly property real wantHeight: topH + gap + rowH
	implicitWidth: wantWidth
	implicitHeight: wantHeight

	Component.onCompleted: Weather.watching = shown
	Component.onDestruction: Weather.watching = false

	// Cards come in one after another on opening
	property real time: 0
	NumberAnimation on time { id: opening; from: 0; to: 1; duration: Theme.ms(1200); running: false }
	onShownChanged: { Weather.watching = shown; if (shown) { opening.restart(); faceLook.running = true; } } // a picture picked while it was closed
	function part(n: int): real {
		const t = Math.max(0, Math.min(1, (time - n * 0.07) / 0.55));
		return 1 - Math.pow(1 - t, 3);
	}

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


	// ---- Weather ----
	Card {
		id: weather
		order: 0
		width: root.weatherW
		height: root.topH
		Icon {
			id: sky
			anchors { left: parent.left; leftMargin: 18; verticalCenter: parent.verticalCenter }
			name: Weather.icon
			size: 46
			stroke: 1.5
			opacity: Weather.known ? 1 : 0.4
		}
		Column {
			anchors { left: sky.right; leftMargin: 12; right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
			spacing: 1
			Label {
				width: parent.width
				text: Weather.known ? Weather.temperature : Weather.busy ? "…" : "--"
				font { pixelSize: 28; weight: Font.DemiBold }
			}
			Label {
				width: parent.width
				text: Weather.known ? Weather.condition : "No weather yet"
				color: Theme.textDim
			}
		}
		MouseArea {
			id: weatherClick
			anchors.fill: parent
			hoverEnabled: true
			onClicked: Weather.refresh()
		}
		Tip {
			visible: weatherClick.containsMouse && Weather.known
			text: (Weather.place ? Weather.place + " · " : "") + "Click to check again"
		}
	}

	// ---- You, and how long the computer has been on ----
	property string person: Quickshell.env("USER") ?? ""
	property string face: ""
	readonly property Item faceItem: avatar // the tour points at it
	property real upFor: 0
	Process {
		running: true
		command: ["getent", "passwd", Quickshell.env("USER") ?? ""]
		stdout: StdioCollector {
			onStreamFinished: {
				const name = (text.split(":")[4] ?? "").split(",")[0].trim();
				if (name) root.person = name;
			}
		}
	}
	// "?v=" and the time it changed: a new picture in the same file is shown, not the one kept from before
	Process {
		id: faceLook
		running: true
		command: ["sh", "-c", 'for f in "$HOME/.face" "$HOME/.face.icon" "/var/lib/AccountsService/icons/$USER"; do [ -f "$f" ] && [ -r "$f" ] && { echo "$f?v=$(stat -c %Y "$f")"; break; }; done']
		stdout: StdioCollector { onStreamFinished: root.face = text.trim() }
	}
	// Your picture: scripts/face.py makes ~/.face, with a copy kept by the system for the login screen.
	// Picking runs on its own (face.py pick opens the file picker, then says how it went in a
	// notification): this panel closes when the mouse goes over to the picker, and would take it along.
	property string faceNote: ""
	function pickFace(): void {
		Quickshell.execDetached(["python3", Quickshell.shellPath("scripts/face.py"), "pick"]);
	}
	function faceTold(text: string): void {
		faceNote = text;
		faceNoteGone.restart();
	}
	Process {
		id: faceTool
		stdout: StdioCollector {
			onStreamFinished: {
				let r; try { r = JSON.parse(text); } catch (e) { root.faceTold("Your picture couldn't be changed"); return; }
				if (r.error) { root.faceTold(r.error); return; }
				faceLook.running = true;
				root.faceTold(!r.face ? "Picture taken away" : r.login ? "Picture saved, for the lock and login screens" : "Saved for the lock screen; the login screen didn't take it");
			}
		}
	}
	Timer { id: faceNoteGone; interval: 6000; onTriggered: root.faceNote = "" }
	Process {
		id: uptime
		running: true
		command: ["cat", "/proc/uptime"]
		stdout: StdioCollector { onStreamFinished: root.upFor = parseFloat(text) || 0 }
	}
	Timer { interval: 30000; repeat: true; running: root.shown; onTriggered: uptime.running = true }
	function onFor(seconds: real): string {
		const d = Math.floor(seconds / 86400), h = Math.floor(seconds % 86400 / 3600), m = Math.floor(seconds % 3600 / 60);
		const say = (n, word) => n + " " + word + (n === 1 ? "" : "s");
		const parts = d > 0 ? [say(d, "day"), say(h, "hour")] : h > 0 ? [say(h, "hour"), say(m, "minute")] : [say(m, "minute")];
		return "up " + parts.join(", ");
	}
	SystemClock { id: clock; precision: SystemClock.Minutes }
	readonly property string greeting: {
		const h = clock.date.getHours();
		return (h < 5 ? "Up late" : h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening") + ", " + person.split(" ")[0];
	}

	Card {
		id: you
		order: 1
		x: weather.width + root.gap
		width: root.leftW - x
		height: root.topH
		Rectangle {
			id: avatar
			anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
			width: 64
			height: 64
			radius: 32
			color: Theme.slider
			Text {
				anchors.centerIn: parent
				visible: root.face === ""
				text: root.person.charAt(0).toUpperCase()
				color: Theme.ink
				font { pixelSize: 27; weight: Font.DemiBold }
			}
			RoundedImage {
				anchors.fill: parent
				visible: root.face !== ""
				radius: 32
				source: root.face ? "file://" + root.face : ""
			}
			// Hovered: a camera, to pick another picture; and a cross, to take it away
			Rectangle {
				anchors.fill: parent
				radius: 32
				color: Qt.rgba(0, 0, 0, 0.45)
				visible: faceMouse.containsMouse || faceMouse.pressed
				Icon { anchors.centerIn: parent; name: "camera"; size: 24; color: "white" }
			}
			MouseArea {
				id: faceMouse
				anchors.fill: parent
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				onClicked: root.pickFace()
				Tip { visible: faceMouse.containsMouse; text: "Pick your picture. It shows on the lock and login screens." }
			}
			Rectangle {
				anchors { right: parent.right; top: parent.top; rightMargin: -4; topMargin: -4 }
				width: 22
				height: 22
				radius: 11
				color: noFaceMouse.containsMouse ? Theme.danger : Theme.slider
				border { width: 2; color: Theme.base }
				visible: root.face !== "" && (faceMouse.containsMouse || noFaceMouse.containsMouse)
				Icon { anchors.centerIn: parent; name: "close"; size: 12; color: Theme.ink }
				MouseArea {
					id: noFaceMouse
					anchors.fill: parent
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onClicked: { faceTool.command = ["python3", Quickshell.shellPath("scripts/face.py"), "clear"]; faceTool.running = true; }
					Tip { visible: noFaceMouse.containsMouse; text: "Take your picture away" }
				}
			}
		}
		Column {
			anchors { left: avatar.right; leftMargin: 14; right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
			spacing: 7
			Rectangle {
				width: parent.width
				height: 32
				radius: 11
				color: Qt.alpha(Theme.text, 0.06)
				Label {
					anchors { fill: parent; leftMargin: 12; rightMargin: 12 }
					verticalAlignment: Text.AlignVCenter
					text: root.greeting
					font.pixelSize: 13
				}
			}
			Row {
				spacing: 8
				Rectangle {
					width: 26
					height: 26
					radius: 9
					color: Qt.alpha(Theme.slider, 0.85)
					Icon { anchors.centerIn: parent; name: "history"; size: 16; color: Theme.ink }
				}
				Label {
					anchors.verticalCenter: parent.verticalCenter
					width: you.width - avatar.width - 28 - 48
					text: root.faceNote || (root.upFor > 0 ? root.onFor(root.upFor) : "")
					color: Theme.textDim
				}
			}
		}
	}

	// ---- Today: the day of the month, the hour and the minutes, one line each ----
	Card {
		id: clockCard
		order: 2
		y: root.topH + root.gap
		width: root.clockW
		height: root.rowH
		readonly property var parts: Qt.formatDateTime(clock.date, Settings.clock24 ? "d HH mm" : "d hh mm AP").split(" ")
		component Dots: Row {
			anchors.horizontalCenter: parent.horizontalCenter
			spacing: 4
			Repeater { model: 3; Rectangle { width: 4; height: 4; radius: 2; color: Theme.text; opacity: 0.8 } }
		}
		Column {
			anchors.centerIn: parent
			spacing: 6
			Roller { anchors.horizontalCenter: parent.horizontalCenter; text: clockCard.parts[0]; font { pixelSize: 28; weight: Font.DemiBold } }
			Dots {}
			Roller { anchors.horizontalCenter: parent.horizontalCenter; text: clockCard.parts[1]; font { pixelSize: 28; weight: Font.DemiBold } }
			Dots {}
			Roller { anchors.horizontalCenter: parent.horizontalCenter; text: clockCard.parts[2]; font { pixelSize: 28; weight: Font.DemiBold } }
			Label {
				anchors.horizontalCenter: parent.horizontalCenter
				visible: clockCard.parts.length > 3
				text: clockCard.parts[3] ?? ""
				font { pixelSize: 14; weight: Font.DemiBold }
			}
		}
	}

	// ---- Calendar ----
	Card {
		id: calendar
		order: 3
		x: clockCard.width + root.gap
		y: clockCard.y
		width: root.calendarW
		height: root.rowH
		property date today: clock.date
		property int month: today.getMonth()
		property int year: today.getFullYear()
		readonly property bool thisMonth: month === today.getMonth() && year === today.getFullYear()
		readonly property int firstDay: Qt.locale().firstDayOfWeek % 7 // Qt's Sunday is 7
		readonly property int offset: (new Date(year, month, 1).getDay() - firstDay + 7) % 7
		function turn(by: int): void {
			const d = new Date(year, month + by, 1);
			month = d.getMonth();
			year = d.getFullYear();
		}
		function back(): void { month = today.getMonth(); year = today.getFullYear(); }

		Item {
			id: head
			anchors { left: parent.left; right: parent.right; top: parent.top; margins: 10 }
			height: 28
			component Arrow: Rectangle {
				property string icon
				signal clicked
				width: 28
				height: 28
				radius: 10
				color: Qt.alpha(Theme.text, arrowMouse.containsMouse ? 0.08 : 0)
				Icon { anchors.centerIn: parent; name: parent.icon; size: 15 }
				MouseArea { id: arrowMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: parent.clicked() }
			}
			Arrow { anchors.left: parent.left; anchors.leftMargin: 6; icon: "left"; onClicked: calendar.turn(-1) }
			Arrow { anchors.right: parent.right; anchors.rightMargin: 6; icon: "right"; onClicked: calendar.turn(1) }
			Label {
				anchors.centerIn: parent
				text: Qt.locale().standaloneMonthName(calendar.month) + " " + calendar.year
				font { pixelSize: 15; weight: Font.Medium }
				MouseArea { anchors.fill: parent; cursorShape: calendar.thisMonth ? Qt.ArrowCursor : Qt.PointingHandCursor; onClicked: calendar.back() }
			}
		}
		Grid {
			id: days
			anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: parent.bottom; leftMargin: 10; rightMargin: 10; topMargin: 4; bottomMargin: 8 }
			columns: 7
			readonly property real cellW: width / 7
			readonly property real cellH: (height - 20) / 6
			Repeater {
				model: 7
				Label {
					required property int index
					width: days.cellW
					height: 20
					horizontalAlignment: Text.AlignHCenter
					text: Qt.locale().dayName((index + calendar.firstDay) % 7, Locale.ShortFormat)
					font { pixelSize: 12; weight: Font.Medium }
				}
			}
			Repeater {
				model: 42
				Item {
					id: cell
					required property int index
					readonly property date day: new Date(calendar.year, calendar.month, 1 - calendar.offset + index)
					readonly property bool inMonth: day.getMonth() === calendar.month
					readonly property bool isToday: calendar.thisMonth && inMonth && day.getDate() === calendar.today.getDate()
					width: days.cellW
					height: days.cellH
					// Today: a soft cookie shape
					Shape {
						id: cookieShape
						anchors.centerIn: parent
						width: Math.min(parent.height, 30) + 2
						height: width
						visible: cell.isToday
						preferredRendererType: Shape.CurveRenderer
						ShapePath {
							strokeWidth: -1
							fillColor: Theme.slider
							PathPolyline {
								path: {
									const r = cookieShape.width / 2, out = [];
									for (let i = 0; i <= 96; i++) {
										const a = i / 96 * Math.PI * 2;
										const k = r * (0.9 + 0.1 * Math.cos(8 * a));
										out.push(Qt.point(r + k * Math.cos(a), r + k * Math.sin(a)));
									}
									return out;
								}
							}
						}
					}
					Label {
						anchors.centerIn: parent
						text: cell.day.getDate()
						color: cell.isToday ? Theme.ink : Theme.text
						opacity: cell.inMonth ? 1 : 0.35
						font { pixelSize: 12; weight: cell.isToday ? Font.DemiBold : Font.Normal }
					}
				}
			}
		}
		MouseArea {
			anchors.fill: parent
			acceptedButtons: Qt.NoButton
			onWheel: wheel => calendar.turn(wheel.angleDelta.y > 0 ? -1 : 1)
		}
	}

	// ---- How busy: processor, memory, storage ----
	Card {
		id: rings
		order: 4
		x: root.leftW - width
		y: clockCard.y
		width: root.ringsW
		height: root.rowH
		readonly property var disk: Stats.disks.find(d => d.place === "/") ?? Stats.disks[0] ?? null
		readonly property var list: [
			{ icon: "cpu", name: "Processor", value: Stats.cpu.usage ?? 0 },
			{ icon: "memory", name: "Memory", value: Stats.memory.used / Math.max(1, Stats.memory.total) },
			{ icon: "disk", name: "Storage", value: disk ? disk.used / Math.max(1, disk.total) : 0 }
		]
		Column {
			anchors.centerIn: parent
			spacing: 14
			Repeater {
				model: rings.list
				Item {
					id: ring
					required property var modelData
					property real shownValue: modelData.value * rings.fill
					Behavior on shownValue { NumberAnimation { duration: Theme.ms(700); easing.type: Easing.OutCubic } }
					width: 56
					height: 56
					Rectangle { anchors.fill: parent; radius: width / 2; color: "transparent"; border { width: 4; color: Qt.alpha(Theme.text, 0.1) } }
					Gauge { anchors.fill: parent; thickness: 4; from: -90; sweep: 360; value: ring.shownValue; color: Theme.text }
					Icon { anchors.centerIn: parent; name: ring.modelData.icon; size: 20; visible: !ringMouse.containsMouse }
					Label {
						anchors.centerIn: parent
						visible: ringMouse.containsMouse
						text: Math.round(ring.modelData.value * 100) + "%"
						font { pixelSize: 13; weight: Font.DemiBold }
					}
					MouseArea { id: ringMouse; anchors.fill: parent; hoverEnabled: true }
					Tip { visible: ringMouse.containsMouse; text: ring.modelData.name + ": " + Math.round(ring.modelData.value * 100) + "% in use" }
				}
			}
		}
	}

	// ---- What is playing ----
	Card {
		id: media
		order: 5
		x: root.leftW + root.gap
		width: root.mediaW
		height: root.wantHeight
		clip: true
		readonly property var player: Media.shown ?? Media.current ?? Media.players[0] ?? null
		readonly property bool playing: player?.isPlaying ?? false

		Item {
			id: art
			x: 16
			y: 16
			width: 104
			height: 104
			Rectangle {
				anchors.fill: parent
				radius: 18
				color: Qt.alpha(Theme.text, 0.08)
				visible: !cover.visible
				Icon { anchors.centerIn: parent; name: "music"; size: 38; opacity: 0.5 }
			}
			RoundedImage {
				id: cover
				anchors.fill: parent
				radius: 18
				visible: (media.player?.trackArtUrl ?? "") !== ""
				source: media.player?.trackArtUrl ?? ""
			}
			MouseArea {
				anchors.fill: parent
				enabled: media.player !== null
				cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
				onClicked: Media.raise(media.player)
			}
		}
		Column {
			id: words
			anchors { left: parent.left; right: parent.right; top: art.bottom; leftMargin: 16; rightMargin: 16; topMargin: 12 }
			spacing: 3
			Label {
				width: parent.width
				horizontalAlignment: Text.AlignHCenter
				text: media.player ? (media.player.trackTitle || Media.appName(media.player)) : "Nothing playing"
				font { pixelSize: 15; weight: Font.DemiBold }
			}
			Label {
				width: parent.width
				horizontalAlignment: Text.AlignHCenter
				visible: media.player !== null
				text: media.player?.trackAlbum || "Unknown album"
				color: Theme.textDim
				font.pixelSize: 12
			}
			Label {
				width: parent.width
				horizontalAlignment: Text.AlignHCenter
				visible: media.player !== null
				text: media.player?.trackArtist ?? ""
			}
		}
		Row {
			id: buttons
			anchors { horizontalCenter: parent.horizontalCenter; top: words.bottom; topMargin: 10 }
			spacing: 10
			opacity: media.player ? 1 : 0.4
			component Btn: Rectangle {
				id: btn
				property string icon
				property bool main: false
				property bool can: true
				signal clicked
				width: main ? 58 : 36
				height: 36
				radius: 18
				color: main ? Theme.slider : Qt.alpha(Theme.text, btnMouse.containsMouse && can ? 0.12 : 0.07)
				opacity: can ? 1 : 0.45
				Icon { anchors.centerIn: parent; name: btn.icon; size: 16; color: btn.main ? Theme.ink : Theme.text; solid: btn.main }
				MouseArea {
					id: btnMouse
					anchors.fill: parent
					hoverEnabled: true
					enabled: btn.can && media.player !== null
					cursorShape: Qt.PointingHandCursor
					onClicked: btn.clicked()
				}
			}
			Btn { icon: "prev"; can: media.player?.canGoPrevious ?? false; onClicked: media.player.previous() }
			Btn { icon: media.playing ? "pause" : "play"; main: true; can: media.player?.canTogglePlaying ?? false; onClicked: media.player.togglePlaying() }
			Btn { icon: "next"; can: media.player?.canGoNext ?? false; onClicked: media.player.next() }
		}

		// A little cat that taps along while something plays, and naps when it doesn't
		Item {
			id: cat
			anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom }
			width: 96
			height: 62
			readonly property color fur: "#fbfbfd"
			readonly property color line: "#2a2733"
			property bool tap: false
			Timer { interval: 230; repeat: true; running: media.playing && root.shown; onTriggered: cat.tap = !cat.tap }

			// ears
			Shape {
				anchors.fill: parent
				preferredRendererType: Shape.CurveRenderer
				ShapePath {
					fillColor: cat.fur
					strokeColor: cat.line
					strokeWidth: 2
					joinStyle: ShapePath.RoundJoin
					startX: 22; startY: 26
					PathLine { x: 26; y: 6 }
					PathLine { x: 40; y: 18 }
					PathMove { x: 56; y: 18 }
					PathLine { x: 70; y: 6 }
					PathLine { x: 74; y: 26 }
				}
			}
			Rectangle { // head and body, sitting on the bottom edge
				x: 14
				y: 14
				width: 68
				height: 64
				radius: 30
				color: cat.fur
				border { width: 2; color: cat.line }
			}
			// face
			Item {
				x: 14
				y: 14
				width: 68
				height: 40
				Rectangle { x: 20; y: 16; width: 4; height: media.playing ? 6 : 2; radius: 2; color: cat.line }
				Rectangle { x: 44; y: 16; width: 4; height: media.playing ? 6 : 2; radius: 2; color: cat.line }
				Rectangle { x: 13; y: 24; width: 8; height: 4; radius: 2; color: "#ffb3c4"; opacity: 0.8 }
				Rectangle { x: 47; y: 24; width: 8; height: 4; radius: 2; color: "#ffb3c4"; opacity: 0.8 }
				Text { anchors.horizontalCenter: parent.horizontalCenter; y: 17; text: "ω"; color: cat.line; font.pixelSize: 11 }
			}
			// paws: they take turns
			Rectangle {
				x: 22
				y: (media.playing && cat.tap ? 50 : 46)
				width: 18
				height: 12
				radius: 6
				color: cat.fur
				border { width: 2; color: cat.line }
				Behavior on y { NumberAnimation { duration: 90 } }
			}
			Rectangle {
				x: 56
				y: (media.playing && !cat.tap ? 50 : 46)
				width: 18
				height: 12
				radius: 6
				color: cat.fur
				border { width: 2; color: cat.line }
				Behavior on y { NumberAnimation { duration: 90 } }
			}
			Text {
				visible: !media.playing
				x: 80
				y: 0
				text: "z"
				color: Theme.textDim
				font { pixelSize: 13; italic: true }
			}
		}
	}
}
