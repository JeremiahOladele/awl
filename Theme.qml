pragma Singleton
import Quickshell
import QtQuick

// Every number that shapes the look lives here.
Singleton {
	// Set by the sliders in awl's config window. The size: yours, or (left at Auto) fitted to the smallest
	// screen: awl is drawn for about 1030 units of height and needs 1500 of width, so a 1280×720 screen
	// (a 1080p one at 150 %) gets 0.7, a 1366×768 one 0.75, an old 1024×768 one 0.7, a 1080p one at
	// 100 % 1.05, a 1440p one 1.3 at most.
	readonly property real scale: Settings.scale > 0 ? Settings.scale : autoScale
	readonly property real autoScale: {
		const fits = Quickshell.screens.filter(s => s.width > 0 && s.height > 0).map(s => Math.min(s.height / 1030, s.width / 1500));
		if (!fits.length) return 1;
		return Math.max(0.6, Math.min(1.3, Math.round(Math.min(...fits) * 20) / 20));
	}
	function ms(duration: real): int { return duration / Settings.speed; }

	// Border
	readonly property real border: 12
	readonly property real dock: 60       // the left side, which is the taskbar
	readonly property var sides: ({ l: dock, t: border, r: border, b: border })
	readonly property real radius: 26

	// Displays
	readonly property real rounding: 22
	readonly property real padding: 14
	// How far from the screen edge an attached display sits: tucked 8px into the border.
	readonly property var insets: ({ l: dock - 8, t: border - 8, r: border - 8, b: border - 8 })
	readonly property real spacing: 28    // gap kept between two displays

	// Liquid behaviour
	readonly property real goo: 24        // bigger = softer curves where shapes meet
	readonly property real attachAt: 40   // closer to an edge than this: connects
	readonly property real detachAt: 90   // pulled further than this: snaps off

	// Glass
	readonly property var styles: ["flat", "frosted", "liquid"]
	readonly property int style: Math.max(0, styles.indexOf(Settings.style))
	readonly property bool flat: style === 0
	readonly property bool liquid: style === 2
	// Liquid glass is clear: it takes no color, only a touch of plain dark or light.
	readonly property color base: liquid ? (light ? "#f4f4f6" : "#101013") : Settings.color
	// For frosted not below 0.32: Hyprland stops blurring behind anything fainter than 0.3 there.
	readonly property color tint: Qt.alpha(base, flat ? 1 : Math.max(Backdrop.thicker, liquid ? 0.06 + 0.3 * (1 - Settings.clear) : 0.98 - 0.66 * Settings.clear))
	// Extra darkness under text. Flat panels are one even color.
	readonly property color shade: flat ? "transparent" : Qt.alpha(deep, liquid ? 0.42 : tint.a * 0.6)
	readonly property color deep: light ? Qt.lighter(base, 1.12) : Qt.darker(base, 1.45) // for solid surfaces
	// The faint card a panel's content sits on (side panel, top panel, island), and its edge
	readonly property color card: Qt.alpha(text, 0.075)
	readonly property color cardEdge: Qt.alpha(text, 0.13)

	// Writing turns dark on light glass: from its color, or for clear glass from the wallpaper. While a
	// panel is out, from what is really behind it: an app may cover the wallpaper (Backdrop.qml).
	readonly property color chosen: Settings.color
	readonly property real brightness: 0.299 * chosen.r + 0.587 * chosen.g + 0.114 * chosen.b
	readonly property real strength: flat ? 1 : 0.98 - 0.66 * Settings.clear
	readonly property bool light: Backdrop.brightness < 0 ? lightAlone : lightOver(Backdrop.brightness)
	readonly property bool lightAlone: lightOver(liquid ? Wallpapers.brightness : 0.25) // with no panel out
	function lightOver(behind: real): bool { return liquid ? behind > 0.66 : brightness * strength + behind * (1 - strength) > 0.47; }
	readonly property real bevel: 14
	readonly property real refraction: 30

	readonly property color text: light ? "#15131f" : "#f4f2fa"
	readonly property color textDim: light ? "#4a465a" : "#b8b4c8"
	readonly property color good: "#7fe0a4"
	readonly property color warning: "#ffc861"
	readonly property color danger: "#ff6b7d"
	readonly property color slider: "#8fabb8"
	readonly property color ink: "#1c1a28"   // writing on that
	readonly property color inverse: light ? "#f4f2fa" : "#1c1a28" // icons on surfaces colored like text
	readonly property color power: "#ff5c86"

	readonly property int spiralDepth: 6  // most windows shown at once in Alt+Tab
	readonly property int holdTime: 1500  // how long to hold before something is stopped, ms
}
