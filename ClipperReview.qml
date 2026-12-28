//@ pragma AppId awl-clipper-review
//@ pragma ShellId awl-clipper
//@ pragma IconTheme breeze-dark
import Quickshell
import QtQuick

// Clipper's review window: the picture or recording just taken (AWL_CLIP), to look at, play, copy,
// save somewhere else, or throw away. Recordings can lose their sound here first.
ShellRoot {
	Component.onCompleted: Quickshell.watchFiles = false
	FloatingWindow {
		title: "Clipper"
		color: "transparent"
		implicitWidth: 980
		implicitHeight: 680
		onClosed: view.finish()
		ClipperReviewView { id: view; onDone: view.finish() }
	}
}
