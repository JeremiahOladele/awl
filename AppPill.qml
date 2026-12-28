import Quickshell
import Quickshell.Wayland
import QtQuick

// The big pill at the top of the dock. Holds one smaller pill per category and grows with them;
// once it reaches maxHeight it scrolls instead.
Rectangle {
	id: root
	property real maxHeight: 400

	// App ids of everything open, one entry per app, in the order they were opened.
	readonly property var openApps: [...new Set(ToplevelManager.toplevels.values.map(w => w.appId).filter(id => id))]

	// Folds the categories that close once you move away (home and split screen stay as they are)
	function fold(): void { pinned.open = false; liked.open = false; recent.open = false; }

	width: 48
	height: Math.min(sections.height + 10, maxHeight)
	radius: width / 2
	color: Qt.alpha(Theme.text, 0.07)
	border { width: 1; color: Qt.alpha(Theme.text, 0.10) }

	// An app that just opened a window: the home section unfolds with it pointed out for a moment.
	property string fresh: ""
	property var known: []
	Component.onCompleted: known = Array.from(ToplevelManager.toplevels.values)
	Connections {
		target: ToplevelManager.toplevels
		function onValuesChanged() {
			const now = Array.from(ToplevelManager.toplevels.values);
			const added = now.find(w => !root.known.includes(w) && w.appId);
			root.known = now;
			if (!added) return;
			Apps.noteOpened(added.appId);
			root.fresh = added.appId;
			home.open = true;
			reveal.restart();
			forget.restart();
		}
	}
	// Once it has unfolded, scrolls the pill so the app is in sight
	Timer {
		id: reveal
		interval: Theme.ms(340)
		onTriggered: {
			const at = home.place(root.fresh);
			if (at < 0 || !flick.interactive) return;
			const top = home.y + at, size = home.width;
			if (top < flick.contentY) glide.to = top;
			else if (top + size > flick.contentY + flick.height) glide.to = Math.min(flick.contentHeight - flick.height, top + size - flick.height);
			else return;
			glide.restart();
		}
	}
	NumberAnimation { id: glide; target: flick; property: "contentY"; duration: Theme.ms(300); easing.type: Easing.OutCubic }
	Timer { id: forget; interval: 2600; onTriggered: root.fresh = "" }

	Flickable {
		id: flick
		anchors { fill: parent; margins: 5 }
		contentHeight: sections.height
		interactive: contentHeight > height + 1
		boundsBehavior: Flickable.StopAtBounds
		clip: interactive

		Column {
			id: sections
			width: parent.width
			spacing: 5

			AppSection { id: home; icon: "home"; apps: root.openApps; selected: root.fresh }
			// Your split screens, while you have any
			SplitSection {}
			// Chosen in the start menu
			AppSection { id: pinned; icon: "pin"; apps: Apps.pinned }
			AppSection { id: liked; icon: "star"; apps: Apps.favorites }
			// The last 7 apps opened
			AppSection { id: recent; icon: "history"; apps: Apps.recent }
		}
	}
}
