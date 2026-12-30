import QtQuick
import Quickshell.Wayland

// Flat, frosted or liquid glass (see Theme.styles) filling this item: an optional border plus up to 12 boxes that melt together.
// A box is a rect, or { x, y, width, height, round } for one with its own corner radius.
Item {
	id: root
	// Border thickness: left, top, right, bottom. Far below zero = not there.
	property vector4d sides: Qt.vector4d(-60, -60, -60, -60)
	property var boxes: []
	property real goo: Theme.goo
	property real rounding: Theme.rounding
	property color tint: Theme.tint
	property int style: Theme.style
	property bool sample: false // a small example on top of the wallpaper picture
	// Set where the glass covers the whole of this screen: lets the rim bend the live screen (Settings.edge).
	property var screen: null
	property bool capturing: true // false while nothing of it is showing

	// What the rim bends (see Settings.edge). A still picture only matches a wallpaper that doesn't
	// move; for one that does, it is the frame you picked, or nothing and the rim stays clear.
	readonly property var wallpaper: Wallpapers.current
	readonly property bool live: !sample && Theme.liquid && Settings.edge === "live" && !Mode.blurOff && screen !== null
	readonly property bool lens: sample || Settings.edge === "frame" || !Wallpapers.moving(wallpaper)
	readonly property string picture: !wallpaper ? ""
		: Wallpapers.moving(wallpaper) && !sample && wallpaper.picture ? wallpaper.picture : wallpaper.still ?? ""

	Image {
		id: wall
		anchors.fill: parent
		visible: false
		source: root.lens && !root.live && root.picture ? "file://" + root.picture : ""
		retainWhileLoading: true
		fillMode: Image.PreserveAspectCrop
		asynchronous: true
	}
	ShaderEffectSource {
		id: wallTexture
		sourceItem: wall
		anchors.fill: parent
		visible: false
	}
	// Live: what is on the screen right now. The glass is in that picture too, so the rim only
	// bends what is beside it, never what is under it.
	ScreencopyView {
		id: screenshot
		anchors.fill: parent
		captureSource: root.live && root.capturing && root.visible ? root.screen : null
		live: true
	}
	ShaderEffectSource {
		id: screenTexture
		sourceItem: screenshot
		hideSource: true
		anchors.fill: parent
		visible: false
	}

	ShaderEffect {
		anchors.fill: parent
		fragmentShader: Qt.resolvedUrl("shaders/glass.frag.qsb")

		property vector2d size: Qt.vector2d(width, height)
		property vector4d sides: root.sides
		property real radius: Theme.radius
		property real rounding: root.rounding
		property real goo: root.goo
		property real bevel: Theme.bevel
		property real refraction: Theme.refraction
		// (a color comes to the shader multiplied by its alpha: right for the milk of frosted glass, but it
		// made light liquid glass grey)
		readonly property real dim: root.style === 2 ? 1 : root.tint.a
		property vector4d tint: Qt.vector4d(root.tint.r * dim, root.tint.g * dim, root.tint.b * dim, root.tint.a)
		property real style: root.style
		property real sample_: root.sample ? 1 : 0
		property real hasWallpaper: root.live ? (screenshot.hasContent ? 1 : 0) : wall.status === Image.Ready && wall.source != "" ? 1 : 0
		property real outward: root.live ? 1 : 0
		property var wallpaper: root.live ? screenTexture : wallTexture
		property matrix4x4 boxes0: pack(0)
		property matrix4x4 boxes1: pack(4)
		property matrix4x4 boxes2: pack(8)
		property matrix4x4 rounds: {
			const r = shown.map(b => b.round ?? 0).concat(new Array(12).fill(0));
			return Qt.matrix4x4(r[0], r[4], r[8], 0, r[1], r[5], r[9], 0, r[2], r[6], r[10], 0, r[3], r[7], r[11], 0);
		}
		readonly property var shown: root.boxes.filter(b => b && b.width > 0 && b.height > 0) // empty ones take no place

		function pack(first: int): matrix4x4 {
			const g = [0, 1, 2, 3].map(i => shown[first + i] ?? Qt.rect(0, 0, 0, 0));
			return Qt.matrix4x4(
				g[0].x, g[1].x, g[2].x, g[3].x,
				g[0].y, g[1].y, g[2].y, g[3].y,
				g[0].width, g[1].width, g[2].width, g[3].width,
				g[0].height, g[1].height, g[2].height, g[3].height);
		}
	}
}
