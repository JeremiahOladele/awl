import QtQuick
import QtQuick.Shapes
import "Glyphs.js" as Glyphs

// Line icons, drawn on a 24x24 grid. With `solid`, the ones that have a solid form (Glyphs.js, made
// by tools/glyphs.py) are drawn as that instead: one filled shape, like the Wi-Fi fan.
Item {
	id: root
	property string name
	property real size: 24
	property color color: Theme.text
	property color fill: "transparent"
	property real stroke: 1.8
	property bool solid: false
	readonly property bool solidShown: solid && Glyphs.paths[name] !== undefined
	readonly property real weight: 1.25 // every line drawn this much thicker than asked
	// Icons drawn bolder than the rest, whatever stroke is asked for
	readonly property var bold: ({ record: 2.7 })

	readonly property var paths: ({
		split: "M4.5 4.5 H11 V19.5 H4.5 Z M13 4.5 H19.5 V11 H13 Z M13 13 H19.5 V19.5 H13 Z",
		tag: "M3.5 11.5 L11.5 3.5 H20.5 V12.5 L12.5 20.5 Z M15.8 8.2 H15.85",
		link: "M10 14 A3.5 3.5 0 0 0 15 14 L18 11 A3.5 3.5 0 0 0 13 6 L11.8 7.2 M14 10 A3.5 3.5 0 0 0 9 10 L6 13 A3.5 3.5 0 0 0 11 18 L12.2 16.8",
		paste: "M8 5.5 H5.5 V20.5 H18.5 V5.5 H16 M8.5 3.5 H15.5 V7.5 H8.5 Z M9 12 H15 M9 15.5 H13",
		cut: "M6.5 15 A2.5 2.5 0 1 1 6.49 15 Z M17.5 15 A2.5 2.5 0 1 1 17.49 15 Z M7.9 15.4 L16 4 M16.1 15.4 L8 4",
		copy: "M8.5 8.5 H19.5 V19.5 H8.5 Z M15.5 8.5 V4.5 H4.5 V15.5 H8.5",
		filter: "M3.5 5 H20.5 L14 12.5 V19 L10 20.5 V12.5 Z",
		folder: "M3.5 7 A1.5 1.5 0 0 1 5 5.5 H9.5 L11.5 7.5 H19 A1.5 1.5 0 0 1 20.5 9 V17.5 A1.5 1.5 0 0 1 19 19 H5 A1.5 1.5 0 0 1 3.5 17.5 Z",
		move: "M3.5 7 A1.5 1.5 0 0 1 5 5.5 H9.5 L11.5 7.5 H19 A1.5 1.5 0 0 1 20.5 9 V17.5 A1.5 1.5 0 0 1 19 19 H5 A1.5 1.5 0 0 1 3.5 17.5 Z M8.5 13.5 H15 M12.5 11 L15 13.5 L12.5 16",
		file: "M6 3.5 H14 L18.5 8 V20.5 H6 Z M14 3.5 V8 H18.5",
		music: "M9 17.5 V6 L20 4 V15.5 M6.5 15 A2.5 2.5 0 1 0 6.5 20 A2.5 2.5 0 1 0 6.5 15 M17.5 13 A2.5 2.5 0 1 0 17.5 18 A2.5 2.5 0 1 0 17.5 13",
		code: "M8.5 7 L3.5 12 L8.5 17 M15.5 7 L20.5 12 L15.5 17",
		video: "M3.5 6 H15.5 V18 H3.5 Z M15.5 10.5 L20.5 7.5 V16.5 L15.5 13.5",
		camera: "M3.5 8 H7.5 L9 5.5 H15 L16.5 8 H20.5 V18.5 H3.5 Z M15.2 13 A3.2 3.2 0 1 1 8.8 13 A3.2 3.2 0 1 1 15.2 13",
		pause: "M8.5 5.5 V18.5 M15.5 5.5 V18.5",
		next: "M6 6 L15 12 L6 18 Z M18.5 6 V18",
		prev: "M18 6 L9 12 L18 18 Z M5.5 6 V18",
		full: "M4 9 V4 H9 M15 4 H20 V9 M20 15 V20 H15 M9 20 H4 V15",
		// weather (the dashboard)
		sun: "M16 12 A4 4 0 1 1 8 12 A4 4 0 1 1 16 12 M12 2.5 V4.5 M12 19.5 V21.5 M2.5 12 H4.5 M19.5 12 H21.5 M5.3 5.3 L6.7 6.7 M17.3 17.3 L18.7 18.7 M5.3 18.7 L6.7 17.3 M17.3 6.7 L18.7 5.3",
		moon: "M20 14.5 A8 8 0 1 1 9.5 4 A6.5 6.5 0 0 0 20 14.5 Z",
		cloud: "M7 18.5 H17 A4 4 0 0 0 17.5 10.5 A5.5 5.5 0 0 0 7 9.5 A4.5 4.5 0 0 0 7 18.5 Z",
		partly: "M9 3 V4.2 M3.5 8.5 H4.7 M5.1 4.6 L5.9 5.4 M12.9 4.6 L12.1 5.4 M6.2 10.2 A3 3 0 1 1 11.9 7.4 M8 19.5 H17 A3.5 3.5 0 0 0 17.3 12.5 A5 5 0 0 0 8.2 11.8 A3.9 3.9 0 0 0 8 19.5 Z",
		rain: "M7 15 H17 A3.5 3.5 0 0 0 17.3 8 A5 5 0 0 0 7.5 7 A4 4 0 0 0 7 15 Z M8.5 18 L7.5 20.5 M12.5 18 L11.5 20.5 M16.5 18 L15.5 20.5",
		snow: "M7 15 H17 A3.5 3.5 0 0 0 17.3 8 A5 5 0 0 0 7.5 7 A4 4 0 0 0 7 15 Z M8 18.5 H8.05 M12 19.5 H12.05 M16 18.5 H16.05 M10 21.5 H10.05 M14 21.5 H14.05",
		storm: "M7 15 H17 A3.5 3.5 0 0 0 17.3 8 A5 5 0 0 0 7.5 7 A4 4 0 0 0 7 15 Z M12.5 15.5 L10.5 19 H13.5 L11.5 22.5",
		fog: "M4.5 8.5 H19.5 M3.5 12.5 H17 M6.5 16.5 H20.5",
		spark: "M12 3.5 L13.8 10.2 L20.5 12 L13.8 13.8 L12 20.5 L10.2 13.8 L3.5 12 L10.2 10.2 Z",
		right: "M9 5 L15.5 12 L9 19",
		box: "M4 7.5 L12 3.5 L20 7.5 V16.5 L12 20.5 L4 16.5 Z M4 7.5 L12 11.5 L20 7.5 M12 11.5 V20.5",
		wifi: "M12 19 H12.05 M8.8 15.6 A4.6 4.6 0 0 1 15.2 15.6 M5.8 12.3 A8.9 8.9 0 0 1 18.2 12.3 M2.8 9 A13.2 13.2 0 0 1 21.2 9",
		hotspot: "M12 13 H12.05 M9 10 A4.2 4.2 0 0 0 9 16 M15 10 A4.2 4.2 0 0 1 15 16 M6 7 A8.5 8.5 0 0 0 6 19 M18 7 A8.5 8.5 0 0 1 18 19",
		info: "M12 3 A9 9 0 1 1 11.99 3 Z M12 11 V16.5 M12 7.8 H12.05",
		cast: "M3 8 V6.5 A2 2 0 0 1 5 4.5 H19 A2 2 0 0 1 21 6.5 V17.5 A2 2 0 0 1 19 19.5 H14 M3 12 A7.5 7.5 0 0 1 10.5 19.5 M3 15.8 A3.7 3.7 0 0 1 6.7 19.5 M3 19.5 H3.05",
		eye: "M2.5 12 C5 7 9 5 12 5 C15 5 19 7 21.5 12 C19 17 15 19 12 19 C9 19 5 17 2.5 12 Z M12 9.5 A2.5 2.5 0 1 1 11.99 9.5 Z",
		edit: "M4 20 L4.8 16 L15.5 5.3 A2.2 2.2 0 0 1 18.7 8.5 L8 19.2 Z",
		home: "M4 11 L12 4 L20 11 M6 9.5 V18 A2 2 0 0 0 8 20 H16 A2 2 0 0 0 18 18 V9.5 M10 20 V14.5 H14 V20",
		pin: "M9 4 H15 M10 4 V10 L7 13.5 V15 H17 V13.5 L14 10 V4 M12 15 V20.5",
		star: "M12 3.8 L14.5 9 L20.2 9.8 L16.1 13.8 L17.1 19.5 L12 16.8 L6.9 19.5 L7.9 13.8 L3.8 9.8 L9.5 9 Z",
		wifi0: "M12 19 H12.05",
		wifi1: "M8.8 15.6 A4.6 4.6 0 0 1 15.2 15.6",
		wifi2: "M5.8 12.3 A8.9 8.9 0 0 1 18.2 12.3",
		wifi3: "M2.8 9 A13.2 13.2 0 0 1 21.2 9",
		ethernet: "M9 3 H15 V8 H9 Z M3 16 H9 V21 H3 Z M15 16 H21 V21 H15 Z M12 8 V12 M6 16 V12 H18 V16",
		bluetooth: "M7 7.5 L17 16.5 L12 21 V3 L17 7.5 L7 16.5",
		dots: "M3.5 12 H3.55 M20.5 12 H20.55",
		slash: "M4 4 L20 20",
		cross: "M16.5 15.5 L21 20 M21 15.5 L16.5 20",
		alert: "M20.5 13 V17 M20.5 20.5 H20.55",
		bolt: "M13.5 3 L7 13.5 H11.5 L10.5 21 L17 10.5 H12.5 Z",
		up: "M5 15 L12 8.5 L19 15",
		speaker: "M3.5 9.5 H7 L11.5 5.5 V18.5 L7 14.5 H3.5 Z",
		mute: "M15.5 9.5 L20.5 14.5 M20.5 9.5 L15.5 14.5",
		wave1: "M14.5 10 A3 3 0 0 1 14.5 14",
		wave2: "M17 7.8 A6 6 0 0 1 17 16.2",
		wave3: "M19.5 5.6 A9 9 0 0 1 19.5 18.4",
		calculator: "M6 3.5 H18 V20.5 H6 Z M9 7.5 H15 M9 12 H9.05 M12 12 H12.05 M15 12 H15.05 M9 16.5 H9.05 M12 16.5 H12.05 M15 16.5 H15.05",
		convert: "M4 9 H19 M15.5 5.5 L19 9 M20 15 H5 M8.5 18.5 L5 15",
		coin: "M12 3.5 A8.5 8.5 0 1 1 11.99 3.5 Z M14.6 9.2 A2.6 2 0 0 0 12 7.6 H11.6 A2.2 2.1 0 0 0 11.6 11.8 H12.4 A2.2 2.1 0 0 1 12.4 16 H12 A2.6 2 0 0 1 9.4 14.4 M12 6 V7.6 M12 16 V18",
		ruler: "M3.5 15.5 L15.5 3.5 L20.5 8.5 L8.5 20.5 Z M7.5 11.5 L9.5 13.5 M10.5 8.5 L12.5 10.5 M13.5 5.5 L15.5 7.5",
		compress: "M12 3 V9.5 M8.5 6.5 L12 10 L15.5 6.5 M12 21 V14.5 M8.5 17.5 L12 14 L15.5 17.5 M4.5 12 H19.5",
		globe: "M12 3.5 A8.5 8.5 0 1 0 12 20.5 A8.5 8.5 0 1 0 12 3.5 M3.5 12 H20.5 M12 3.5 C8.5 7 8.5 17 12 20.5 C15.5 17 15.5 7 12 3.5",
		picture: "M3.5 5 H20.5 V19 H3.5 Z M3.5 16 L9 10.5 L14 15.5 L16.5 13 L20.5 17 M15.5 9 H15.55",
		sliders: "M3.5 7 H11.5 M17.5 7 H20.5 M3.5 17 H6.5 M12.5 17 H20.5 M14.5 4 A3 3 0 1 0 14.5 10 A3 3 0 1 0 14.5 4 M9.5 14 A3 3 0 1 0 9.5 20 A3 3 0 1 0 9.5 14",
		drop: "M12 3.5 C9 8 6 11 6 14.5 A6 6 0 0 0 18 14.5 C18 11 15 8 12 3.5 Z",
		motion: "M3.5 8 H11 M2.5 12 H9 M3.5 16 H11 M17 7 A5 5 0 1 0 17 17 A5 5 0 1 0 17 7",
		plus: "M12 4.5 V19.5 M4.5 12 H19.5",
		play: "M8 5.5 L18.5 12 L8 18.5 Z",
		download2: "M4 8.5 L6 4.5 H18 L20 8.5 V19.5 H4 Z M4 8.5 H20 M12 11 V16.5 M9.5 14 L12 16.5 L14.5 14",
		grid: "M4.5 4.5 H10 V10 H4.5 Z M14 4.5 H19.5 V10 H14 Z M4.5 14 H10 V19.5 H4.5 Z M14 14 H19.5 V19.5 H14 Z",
		list: "M4 6 H5 M9 6 H20 M4 12 H5 M9 12 H20 M4 18 H5 M9 18 H20",
		left: "M15 5 L8.5 12 L15 19",
		check: "M5 12.5 L10 17.5 L19 7",
		undo: "M9 14 L4 9 L9 4 M4 9 H15 A5 5 0 0 1 15 19 H11",
		trash: "M5 7 H19 M9.5 7 V4.5 H14.5 V7 M7 7 L8 20 H16 L17 7 M10.5 10.5 V16.5 M13.5 10.5 V16.5",
		open: "M13 5 H19 V11 M19 5 L11 13 M17 14 V19 H5 V7 H10",
		gauge: "M5 18.5 A9 9 0 1 1 19 18.5 M12 14 L16 8.5 M11.9 14 H12.1",
		cpu: "M7 7 H17 V17 H7 Z M10 10 H14 V14 H10 Z M9.5 7 V3.5 M14.5 7 V3.5 M9.5 20.5 V17 M14.5 20.5 V17 M7 9.5 H3.5 M7 14.5 H3.5 M20.5 9.5 H17 M20.5 14.5 H17",
		screen: "M3.5 5 H20.5 V16 H3.5 Z M12 16 V20 M8 20 H16",
		temp: "M10 13.5 V5.5 A2 2 0 0 1 14 5.5 V13.5 A4 4 0 1 1 10 13.5 M12 9 V16.8",
		disk: "M4 13 H20 V19 H4 Z M4 13 L6.5 6 H17.5 L20 13 M16.5 16 H16.55",
		// Two arcs with a gap between them at each end, round-ended, around a dot; turned 30° clockwise
		record: "M18.13 6.86 A8 8 0 0 1 10.61 19.88 M5.87 17.14 A8 8 0 0 1 13.39 4.12 M11.4 12 A0.6 0.6 0 1 0 12.6 12 A0.6 0.6 0 1 0 11.4 12",
		bell: "M6 16.5 V11 A6 6 0 0 1 18 11 V16.5 L19.5 18 H4.5 Z M10 20.5 H14",
		plane: "M10.5 3.8 A1.5 1.5 0 0 1 13.5 3.8 V9.5 L20.5 13.5 V15.5 L13.5 13.2 V18 L16 19.8 V21 L12 20 L8 21 V19.8 L10.5 18 V13.2 L3.5 15.5 V13.5 L10.5 9.5 Z",
		antenna: "M5 20.5 V16.5 M9.5 20.5 V13 M14 20.5 V9.5 M18.5 20.5 V5.5",
		project: "M3.5 5 H14.5 V13 H3.5 Z M9.5 10.5 H20.5 V18.5 H9.5 Z",
		clear: "M6 7.5 H18 M9.5 7.5 V5.5 H14.5 V7.5 M7.5 7.5 L8.3 19.5 H15.7 L16.5 7.5",
		clearall: "M4 7 H15 M6.5 12 H17.5 M9 17 H20",
		gamepad: "M7 8 H17 A4.5 4.5 0 0 1 21.2 14 L20.3 16.8 A2.3 2.3 0 0 1 16.4 17.6 L14.6 15.5 H9.4 L7.6 17.6 A2.3 2.3 0 0 1 3.7 16.8 L2.8 14 A4.5 4.5 0 0 1 7 8 Z M7.5 10.5 V13.5 M6 12 H9 M15.5 11 H15.55 M17.5 13 H17.55",
		coffee: "M5 9.5 H16 V14 A4.5 4.5 0 0 1 11.5 18.5 H9.5 A4.5 4.5 0 0 1 5 14 Z M16 10.5 H17.5 A2 2 0 0 1 17.5 14.5 H16 M4 21 H17 M8.5 3.5 V6.5 M12 3.5 V6.5",
		stop: "M7 7 H17 V17 H7 Z",
		mic: "M12 3.5 A3 3 0 0 1 15 6.5 V11.5 A3 3 0 0 1 9 11.5 V6.5 A3 3 0 0 1 12 3.5 Z M6 11 A6 6 0 0 0 18 11 M12 17 V20.5",
		micoff: "M12 3.5 A3 3 0 0 1 15 6.5 V11.5 A3 3 0 0 1 9 11.5 V6.5 A3 3 0 0 1 12 3.5 Z M6 11 A6 6 0 0 0 18 11 M12 17 V20.5 M4 4 L20 20",
		sound: "M3.5 9.5 H7 L11.5 5.5 V18.5 L7 14.5 H3.5 Z M15 9 A4 4 0 0 1 15 15 M17.5 6.5 A7.5 7.5 0 0 1 17.5 17.5",
		soundoff: "M3.5 9.5 H7 L11.5 5.5 V18.5 L7 14.5 H3.5 Z M15.5 9.5 L20.5 14.5 M20.5 9.5 L15.5 14.5",
		boxpick: "M4 8 V4 H8 M16 4 H20 V8 M20 16 V20 H16 M8 20 H4 V16 M9 9 H15 V15 H9 Z",
		window: "M3.5 5 H20.5 V19 H3.5 Z M3.5 9 H20.5 M6.5 7 H6.55 M9 7 H9.05",
		rewind: "M12 4.5 A7.5 7.5 0 1 1 4.6 10.8 M4.5 5 V10.5 H10 M12 8.5 V12 L14.5 13.5",
		gear: "M12 9 A3 3 0 1 1 11.99 9 Z M12 2.5 L13.6 5.3 L16.8 4.4 L17.3 7.6 L20.4 8.6 L19 11.6 L21.2 14 L18.4 15.6 L18.7 18.9 L15.4 18.8 L13.8 21.6 L12 19.1 L10.2 21.6 L8.6 18.8 L5.3 18.9 L5.6 15.6 L2.8 14 L5 11.6 L3.6 8.6 L6.7 7.6 L7.2 4.4 L10.4 5.3 Z",
		keys: "M3 6.5 H21 V17.5 H3 Z M7.5 14 H16.5 M6.5 10 H6.55 M9.5 10 H9.55 M12.5 10 H12.55 M15.5 10 H15.55 M18 10 H18.05",
		updown: "M8 19 V5 M4.5 8.5 L8 5 L11.5 8.5 M16 5 V19 M12.5 15.5 L16 19 L19.5 15.5",
		download: "M12 4 V14.5 M7.5 10.5 L12 15 L16.5 10.5 M5 19.5 H19",
		upload: "M12 15 V4.5 M7.5 8.5 L12 4 L16.5 8.5 M5 19.5 H19",
		history: "M4 12 A8 8 0 1 0 6.5 6.2 L4 8.5 M4 4 V8.5 H8.5 M12 8 V12.5 L15 14.5",
		memory: "M4 7 H20 V16 H4 Z M8 10 V13 M12 10 V13 M16 10 V13 M7 16 V19 M12 16 V19 M17 16 V19",
		battery: "M8 6 H16 V20.5 H8 Z M10.5 3.5 H13.5",
		down: "M5 9 L12 15.5 L19 9",
		minimize: "M6 12 H18",
		mail: "M3.5 6 H20.5 V18 H3.5 Z M3.5 6.5 L12 13 L20.5 6.5",
		expand: "M4.5 9 V4.5 H9 M15 4.5 H19.5 V9 M19.5 15 V19.5 H15 M9 19.5 H4.5 V15",
		search: "M10.5 4 A6.5 6.5 0 1 0 10.5 17 A6.5 6.5 0 1 0 10.5 4 M15.3 15.3 L20 20",
		close: "M6 6 L18 18 M18 6 L6 18",
		lock: "M6 11 H18 V20 H6 Z M8.5 11 V7.5 A3.5 3.5 0 0 1 15.5 7.5 V11 M12 14.5 V16.5",
		unlock: "M6 11 H18 V20 H6 Z M8.5 11 V7.5 A3.5 3.5 0 0 1 15.3 6.3 M12 14.5 V16.5",
		"eye-off": "M2.5 12 C5 7 9 5 12 5 C15 5 19 7 21.5 12 C19 17 15 19 12 19 C9 19 5 17 2.5 12 Z M12 9.5 A2.5 2.5 0 1 1 11.99 9.5 Z M4 4 L20 20",
		key: "M10.5 12.5 A4 4 0 1 1 10.49 12.5 Z M9.6 9.8 L18 3.5 M15 5.8 L17.2 8.4 M17.4 4.2 L19.4 6.6",
		finger: "M5 9.5 A7.6 7.6 0 0 1 19 9.5 M4.5 13.5 V12.5 M19.8 13 C19.8 15.5 19.5 17 19 18.5 M8 19.5 C8.6 17.5 8.5 15 8.5 12.5 A3.5 3.5 0 0 1 15.5 12.5 C15.5 16 15.3 18.5 14.3 21 M12 12.5 C12 16 11.9 18.5 11 21 M5.2 17.5 C5.6 16 5.5 14.5 5.5 13",
		power: "M12 3 V12 M6.3 6.8 A8 8 0 1 0 17.7 6.8",
		sleep: "M20 14.5 A8.5 8.5 0 1 1 9.5 4 A6.8 6.8 0 0 0 20 14.5 Z",
		restart: "M20 12 A8 8 0 1 1 17.6 6.3 L20 8.5 M20 3.5 V8.5 H15",
		logout: "M10 4 H6 A2 2 0 0 0 4 6 V18 A2 2 0 0 0 6 20 H10 M15 8 L19 12 L15 16 M19 12 H9",
		shuffle: "M3.5 7 H7 C11 7 13 17 17 17 H20.5 M18 14.5 L20.5 17 L18 19.5 M3.5 17 H7 C8.6 17 9.8 15.6 10.9 13.8 M13.1 10.2 C14.2 8.4 15.4 7 17 7 H20.5 M18 4.5 L20.5 7 L18 9.5",
		repeat: "M4 11.5 V10 A3 3 0 0 1 7 7 H19.5 M16.5 4 L19.5 7 L16.5 10 M20 12.5 V14 A3 3 0 0 1 17 17 H4.5 M7.5 14 L4.5 17 L7.5 20",
		repeatone: "M4 11.5 V10 A3 3 0 0 1 7 7 H19.5 M16.5 4 L19.5 7 L16.5 10 M20 12.5 V14 A3 3 0 0 1 17 17 H4.5 M7.5 14 L4.5 17 L7.5 20 M11 10.8 L12.5 9.8 V14.2",
		lyrics: "M3.5 6 H14.5 M3.5 10.5 H14.5 M3.5 15 H10 M19 17.5 V7.5 L21 7 M17 15.5 A2 2 0 1 0 17 19.5 A2 2 0 1 0 17 15.5",
		sad: "M12 3 A9 9 0 1 1 11.99 3 Z M8.5 16.5 C10.5 14.5 13.5 14.5 15.5 16.5 M9 10 H9.05 M15 10 H15.05",
		more: "M12 5 H12.05 M12 12 H12.05 M12 19 H12.05"
	})

	implicitWidth: size
	implicitHeight: size

	Shape {
		visible: !root.solidShown
		width: 24
		height: 24
		scale: root.size / 24
		transformOrigin: Item.TopLeft
		preferredRendererType: Shape.CurveRenderer
		ShapePath {
			strokeColor: root.color
			strokeWidth: Math.max(root.stroke, root.bold[root.name] ?? 0) * root.weight
			fillColor: root.fill
			capStyle: ShapePath.RoundCap
			joinStyle: ShapePath.RoundJoin
			PathSvg { path: root.paths[root.name] ?? "" }
		}
	}
	Shape {
		visible: root.solidShown
		width: 24
		height: 24
		scale: root.size / 24
		transformOrigin: Item.TopLeft
		preferredRendererType: Shape.CurveRenderer
		ShapePath { // a part behind, see-through
			strokeWidth: -1
			fillColor: Qt.alpha(root.color, 0.35)
			fillRule: ShapePath.OddEvenFill
			PathSvg { path: root.solidShown ? Glyphs.faint[root.name] ?? "" : "" }
		}
		ShapePath {
			strokeWidth: -1
			fillColor: root.color
			fillRule: ShapePath.OddEvenFill
			PathSvg { path: root.solidShown ? Glyphs.paths[root.name] : "" }
		}
	}
}
