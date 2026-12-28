//@ pragma AppId awl-files-picker
//@ pragma ShellId awl-files-picker
//@ pragma IconTheme breeze-dark
import Quickshell
import QtQuick

// The Files Plus file picker, opened by scripts/portal.py when an app asks for a file to upload or
// open, a place to save one, or a folder. AWL_PICK holds the request (JSON); the answer is written to
// the file it names in "out".
ShellRoot {
	Component.onCompleted: Quickshell.watchFiles = false
	FloatingWindow {
		id: window
		title: view.heading
		color: "transparent"
		implicitWidth: 1040
		implicitHeight: 700
		onClosed: view.cancel()
		FilePickerView { id: view }
	}
}
