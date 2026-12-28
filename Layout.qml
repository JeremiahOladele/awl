pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Remembers where each display was left, per screen.
Singleton {
	function load(screen: string, name: string): var {
		file.waitForJob(); // displays ask during startup, before the file has been read
		return adapter.places[screen + "/" + name] ?? null;
	}

	function save(screen: string, name: string, place: var): void {
		adapter.places = Object.assign({}, adapter.places, { [screen + "/" + name]: place });
		file.writeAdapter();
	}

	FileView {
		id: file
		path: Quickshell.statePath("displays.json")
		blockLoading: true
		printErrors: false

		JsonAdapter {
			id: adapter
			property var places: ({})
		}
	}
}
