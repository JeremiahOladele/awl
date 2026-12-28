//@ pragma AppId awl-audiolabs
//@ pragma ShellId awl-audiolabs
//@ pragma IconTheme breeze-dark
import Quickshell
import QtQuick

// Audio Labs: how you sound. Tunes awl's clean mic (voice/clean-mic.py), the one cleaned-up mic that
// Lex, Notes, Clipper and any other app can pick. Started by scripts/audio-labs.py (one at a time).
ShellRoot {
	Component.onCompleted: Quickshell.watchFiles = false
	FloatingWindow {
		title: "Audio Labs"
		color: "transparent"
		implicitWidth: 1260
		implicitHeight: 860
		onClosed: Qt.quit()
		AudioLabsView { onDone: Qt.quit() } // fills the window itself, at awl's size (Scaled.qml)
	}
}
