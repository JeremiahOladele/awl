pragma Singleton
import Quickshell
import QtQuick

// The colors awl's built-in apps share (AppWindow.qml): solid surfaces in place of glass, following
// awl's light or dark look.
Singleton {
	readonly property color base: Theme.light ? "#f6f4fa" : "#16141f" // the window
	readonly property color edge: Qt.alpha(Theme.text, 0.09) // its rim
	readonly property color line: Qt.alpha(Theme.text, 0.08) // between parts
	readonly property color surface: Qt.alpha(Theme.text, 0.055) // a part set off from the window
	readonly property color raised: Qt.alpha(Theme.text, 0.09) // hovered, or picked
	readonly property color accent: Theme.slider
	readonly property string mono: "monospace" // fontconfig picks the system's fixed-width font
}
