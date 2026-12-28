import Quickshell
import QtQuick

// Where Flare lays a built-in music site over the Media tab (FlareLink.show): this item's place on
// the screen, while `active` (the panel open and still, nothing of the shell's own over it). Below,
// meanwhile, a card saying it's on its way.
Item {
	id: root
	required property string site
	property bool active: false
	property string waiting: "Opening…"
	readonly property string screenName: QsWindow.window?.screen?.name ?? ""

	function place(): void {
		if (!active || width < 40 || height < 40) { away(); return; }
		// In the window's units: the panel is drawn at awl's size (Theme.scale, Scaled.qml)
		const p = mapToItem(null, 0, 0), q = mapToItem(null, width, height);
		FlareLink.show(site, p.x, p.y, q.x - p.x, q.y - p.y, screenName, Theme.scale);
		Ui.musicSpot = Qt.rect(p.x, p.y, q.x - p.x, q.y - p.y);
		Ui.musicSpotScreen = screenName;
	}
	function away(): void {
		FlareLink.hide();
		Ui.musicSpot = Qt.rect(0, 0, 0, 0);
		Ui.musicSpotScreen = "";
	}
	onActiveChanged: settle.restart()
	onWidthChanged: settle.restart()
	onHeightChanged: settle.restart()
	Connections {
		target: FlareLink
		function onUpChanged() { settle.restart(); }
	}
	Connections {
		target: Theme
		function onScaleChanged() { settle.restart(); }
	}
	Timer { id: settle; interval: 60; onTriggered: root.place() }
	Component.onDestruction: away()

	Rectangle {
		anchors.fill: parent
		radius: 16
		color: Qt.alpha(Theme.text, 0.06)
		Column {
			anchors.centerIn: parent
			spacing: 8
			Icon { anchors.horizontalCenter: parent.horizontalCenter; name: "music"; size: 34; color: Theme.textDim }
			Text {
				anchors.horizontalCenter: parent.horizontalCenter
				text: root.waiting
				color: Theme.textDim
				font.pixelSize: 14
			}
		}
	}
}
