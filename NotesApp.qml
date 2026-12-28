//@ pragma AppId awl-notes
//@ pragma ShellId awl-notes
//@ pragma IconTheme breeze-dark
import Quickshell
import QtQuick

// Notes, awl's notepad, run as its own app: scripts/notes.py launch [FILES...]
// (or qs -p ~/.config/quickshell/awl/NotesApp.qml). Files to open come in AWL_NOTES_OPEN, one per line.
ShellRoot {
	Component.onCompleted: Quickshell.watchFiles = false
	FloatingWindow {
		title: view.doc ? view.doc.name + (view.doc.dirty ? " •" : "") + " · Notes" : "Notes"
		color: "transparent"
		implicitWidth: 1100
		implicitHeight: 760
		onClosed: { view.keepNow(); Qt.quit(); }
		NotesView { id: view; onDone: Qt.quit() }
	}
}
