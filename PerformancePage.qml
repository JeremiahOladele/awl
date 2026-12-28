import QtQuick
import QtQuick.Shapes

// Processor, graphics, storage, network, memory and battery. Everything fills up when shown.
Item {
	id: root
	property bool shown: false

	// Runs from 0 to 1 on opening; each card takes its own, slightly later slice of it.
	property real time: 0
	NumberAnimation on time { id: opening; from: 0; to: 1; duration: Theme.ms(1500); running: false }
	// Waits for the first numbers, so things fill to the right height straight away.
	property bool ready: false
	Connections {
		target: Stats
		function onSampled() {
			if (root.ready || !Stats.watching || !Stats.disks.length) return;
			root.ready = true;
			opening.restart();
		}
	}
	function part(n: int): real {
		const t = Math.max(0, Math.min(1, (time - n * 0.07) / 0.6));
		return 1 - Math.pow(1 - t, 3);
	}

	component Card: Rectangle {
		property int order: 0
		readonly property real fill: root.part(order)
		radius: 20
		color: Qt.alpha(Theme.text, 0.065)
		opacity: Math.min(1, fill * 2)
		transform: Translate { y: (1 - fill) * 18 }
	}
	component Label: Text {
		color: Theme.text
		textFormat: Text.PlainText
		elide: Text.ElideRight
		font.pixelSize: 13
	}
	component Glide: NumberAnimation { duration: Theme.ms(700); easing.type: Easing.OutCubic }

	// Round badge, name, one bar, and how busy it is
	component Chip: Card {
		id: chip
		property string icon
		property string title
		property string name
		property real usage: 0
		property bool known: true
		property string gaugeIcon
		property string reading
		property real level: 0
		property bool hot: false
		Behavior on usage { Glide {} }
		Behavior on level { Glide {} }

		Gauge {
			id: badge
			x: 14
			y: 14
			width: 42
			height: 42
			thickness: 3.5
			from: -90
			sweep: 360
			value: chip.usage * chip.fill
			Icon { anchors.centerIn: parent; name: chip.icon; size: 20 }
		}
		Label {
			anchors { left: badge.right; leftMargin: 12; right: blob.left; rightMargin: 10; top: badge.top; topMargin: 1 }
			text: chip.title
			font { pixelSize: 17; weight: Font.DemiBold }
		}
		Label {
			anchors { left: badge.right; leftMargin: 12; right: blob.left; rightMargin: 10; bottom: badge.bottom }
			text: chip.name
			color: Theme.textDim
		}
		Icon {
			id: small
			anchors { left: badge.left; bottom: meter.top; bottomMargin: 8 }
			name: chip.gaugeIcon
			size: 17
		}
		Label { anchors { left: small.right; leftMargin: 6; verticalCenter: small.verticalCenter } text: chip.reading }
		Bar {
			id: meter
			anchors { left: badge.left; right: blob.left; rightMargin: 22; bottom: parent.bottom; bottomMargin: 16 }
			value: chip.level * chip.fill
			color: chip.hot ? Theme.danger : Theme.text
		}

		Item {
			id: blob
			anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
			width: 76
			height: 98
			Label { anchors.horizontalCenter: parent.horizontalCenter; text: "Usage"; color: Theme.textDim; font.pixelSize: 12 }
			Shape {
				anchors.bottom: parent.bottom
				width: 76
				height: 76
				rotation: (1 - chip.fill) * -120
				scale: 0.5 + 0.5 * chip.fill
				preferredRendererType: Shape.CurveRenderer
				ShapePath {
					strokeColor: "transparent"
					fillColor: Qt.alpha(Theme.text, 0.14 + 0.3 * chip.usage)
					PathPolyline {
						// Four soft petals
						path: Array.from({ length: 97 }, (_, i) => {
							const a = i / 96 * 2 * Math.PI, r = 33 - 5 * Math.cos(4 * a);
							return Qt.point(38 + r * Math.cos(a), 38 + r * Math.sin(a));
						})
					}
				}
			}
			Label {
				anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 27 }
				text: chip.known ? Math.round(chip.usage * chip.fill * 100) + "%" : "–"
				font { pixelSize: 18; weight: Font.Bold }
			}
		}
	}

	readonly property real gap: 10
	readonly property real side: width - tank.width - gap // room left of the battery
	readonly property real upper: 140
	readonly property real lower: height - upper - gap

	Chip {
		id: cpu
		order: 0
		width: (root.side - root.gap) / 2
		height: root.upper
		icon: "cpu"
		title: "CPU"
		name: Stats.cpu.name
		usage: Stats.cpu.usage
		gaugeIcon: "temp"
		reading: Stats.cpu.temp === null ? "No sensor" : `${Math.round(Stats.cpu.temp)}°C`
		level: (Stats.cpu.temp ?? 0) / 100
		hot: Stats.cpu.temp >= 85
	}
	Chip {
		order: 1
		x: cpu.width + root.gap
		width: cpu.width
		height: root.upper
		icon: "screen"
		title: "GPU"
		name: Stats.gpu.name
		usage: Stats.gpu.usage ?? 0
		known: Stats.gpu.usage !== null
		// Graphics built into the processor have no temperature of their own, but they do have a clock.
		gaugeIcon: "gauge"
		reading: Stats.gpu.clock === null ? "Clock unknown" : `${Stats.gpu.clock} MHz`
		level: Stats.gpu.maxClock ? Stats.gpu.clock / Stats.gpu.maxClock : 0
	}

	Card {
		id: storage
		order: 2
		y: root.upper + root.gap
		width: (root.side - root.gap * 2) * 0.37
		height: root.lower
		property int pick: 0
		readonly property var disk: Stats.disks[pick % Math.max(1, Stats.disks.length)] ?? { name: "", place: "", used: 0, total: 1 }
		property real level: disk.used / disk.total
		Behavior on level { Glide {} }

		Gauge {
			id: dial
			x: 16
			y: 14
			width: 104
			height: 104
			value: storage.level * storage.fill
			Icon { anchors { horizontalCenter: parent.horizontalCenter; bottom: percent.top; bottomMargin: 1 } name: "disk"; size: 18 }
			Label {
				id: percent
				anchors { centerIn: parent; verticalCenterOffset: 6 }
				text: Math.round(storage.level * storage.fill * 100) + "%"
				font { pixelSize: 20; weight: Font.Bold }
			}
			Label { anchors { horizontalCenter: parent.horizontalCenter; top: percent.bottom } text: "Used"; color: Theme.textDim; font.pixelSize: 11 }
		}
		Column {
			anchors { left: dial.right; leftMargin: 14; right: parent.right; rightMargin: 10; verticalCenter: dial.verticalCenter }
			spacing: 3
			Label { width: parent.width; text: "Storage"; font { pixelSize: 16; weight: Font.DemiBold } }
			Label { width: parent.width; text: Format.size(storage.disk.used); color: Theme.textDim }
			Label { width: parent.width; text: "of " + Format.size(storage.disk.total); color: Theme.textDim }
		}
		Rectangle { // which drive; click for the next one
			anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 14 }
			height: 32
			radius: 16
			readonly property bool choice: Stats.disks.length > 1
			color: Qt.alpha(Theme.text, next.containsMouse && choice ? 0.2 : 0.11)
			Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
			Label {
				anchors { left: parent.left; leftMargin: 16; right: arrow.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
				text: storage.disk.place === "/" ? `${storage.disk.name} · System` : `${storage.disk.name} · ${storage.disk.place}`
			}
			Icon {
				id: arrow
				anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
				visible: parent.choice
				name: "down"
				size: 14
			}
			MouseArea {
				id: next
				anchors.fill: parent
				enabled: parent.choice
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				onClicked: storage.pick = (storage.pick + 1) % Stats.disks.length
			}
		}
	}

	Card {
		id: net
		order: 3
		x: storage.width + root.gap
		y: storage.y
		width: (root.side - root.gap * 2) * 0.40
		height: root.lower

		Icon { id: arrows; x: 14; y: 13; name: "updown"; size: 19 }
		Label {
			anchors { left: arrows.right; leftMargin: 9; verticalCenter: arrows.verticalCenter }
			text: "Network"
			font { pixelSize: 16; weight: Font.DemiBold }
		}

		Item {
			id: plot
			anchors { left: parent.left; right: parent.right; top: arrows.bottom; bottom: list.top; leftMargin: 16; rightMargin: 16; topMargin: 8; bottomMargin: 8 }
			clip: true
			readonly property real step: width / (Stats.keep - 2)
			property real peak: Math.max(10000, ...Stats.downs, ...Stats.ups)
			Behavior on peak { Glide {} }

			// Slides left by one sample until the next one arrives.
			property real slide: 0
			NumberAnimation on slide { id: sliding; from: 0; to: 1; duration: 1000; running: false }
			Connections {
				target: Stats
				function onSampled() { sliding.restart(); }
			}

			component Line: Shape {
				id: graph
				property var values
				property color shade
				property color line
				x: -plot.slide * plot.step
				width: plot.width + plot.step
				height: plot.height
				preferredRendererType: Shape.CurveRenderer
				readonly property var points: values.map((v, i) =>
					Qt.point(i * plot.step, plot.height - 1 - (plot.height - 3) * v / plot.peak * net.fill))
				ShapePath {
					strokeColor: "transparent"
					fillColor: graph.shade
					PathPolyline { path: [Qt.point(0, plot.height)].concat(graph.points, [Qt.point((Stats.keep - 1) * plot.step, plot.height)]) }
				}
				ShapePath {
					strokeColor: graph.line
					strokeWidth: 1.6
					fillColor: "transparent"
					joinStyle: ShapePath.RoundJoin
					PathPolyline { path: graph.points }
				}
			}
			Line { values: Stats.downs; shade: Qt.alpha(Theme.slider, 0.35); line: Theme.text }
			Line { values: Stats.ups; shade: "transparent"; line: Theme.slider }
		}

		Column {
			id: list
			anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 14; rightMargin: 16; bottomMargin: 12 }
			spacing: 5
			component Entry: Item {
				property alias icon: mark.name
				property alias title: what.text
				property alias value: amount.text
				property alias strong: amount.font.bold
				width: parent.width
				height: 18
				Icon { id: mark; anchors.verticalCenter: parent.verticalCenter; size: 15 }
				Label { id: what; anchors { left: mark.right; leftMargin: 9; verticalCenter: parent.verticalCenter } color: Theme.textDim }
				Label { id: amount; anchors { right: parent.right; verticalCenter: parent.verticalCenter } }
			}
			Entry { icon: "download"; title: "Download"; value: Format.size(Stats.network.down) + "/s"; strong: true }
			Entry { icon: "upload"; title: "Upload"; value: Format.size(Stats.network.up) + "/s"; strong: true }
			Entry { icon: "history"; title: "Total"; value: `↓${Format.size(Stats.network.totalDown)}  ↑${Format.size(Stats.network.totalUp)}` }
		}
	}

	Card {
		id: ram
		order: 4
		x: net.x + net.width + root.gap
		y: storage.y
		width: root.side - x
		height: root.lower
		property real level: Stats.memory.used / Stats.memory.total
		Behavior on level { Glide {} }
		Row {
			id: heading
			anchors.horizontalCenter: parent.horizontalCenter
			y: 13
			spacing: 8
			Icon { name: "memory"; size: 19 }
			Label { text: "Memory"; font { pixelSize: 16; weight: Font.DemiBold } }
		}
		Gauge {
			anchors { horizontalCenter: parent.horizontalCenter; verticalCenter: parent.verticalCenter; verticalCenterOffset: 6 }
			width: 96
			height: 96
			value: ram.level * ram.fill
			Label {
				id: share
				anchors { centerIn: parent; verticalCenterOffset: -5 }
				text: Math.round(ram.level * ram.fill * 100) + "%"
				font { pixelSize: 20; weight: Font.Bold }
			}
			Label { anchors { horizontalCenter: parent.horizontalCenter; top: share.bottom } text: "Used"; color: Theme.textDim; font.pixelSize: 11 }
		}
		Label {
			anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 13 }
			text: `${(Stats.memory.used / 1e9).toFixed(1)} / ${Format.size(Stats.memory.total)}`
		}
	}

	BatteryTank {
		id: tank
		anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
		width: SystemState.battery ? 124 : -root.gap
		visible: SystemState.battery !== null
		full: root.ready
		opacity: Math.min(1, root.part(5) * 2)
	}
}
