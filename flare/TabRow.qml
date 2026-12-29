import QtQuick

// One tab in the side panel. Click to open it, Ctrl+click to select it for an island,
// middle-click to close, right-click for more. The circle shows while tabs are being selected.
Rectangle {
	id: root
	required property string tabId
	property bool selecting: false
	property bool selected: false
	readonly property var tab: Fl.view(tabId)
	readonly property bool active: { Fl.rev; return Fl.ws().active === tabId; }
	signal toggleSelect
	signal menu(real x, real y)

	width: parent ? parent.width : 200
	height: 36
	radius: 9
	color: active ? Qt.rgba(1, 1, 1, 0.09) : hit.containsMouse ? Qt.rgba(1, 1, 1, 0.05) : "transparent"

	MouseArea {
		id: hit
		anchors.fill: parent
		hoverEnabled: true
		acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
		onClicked: m => {
			if (m.button === Qt.MiddleButton) Fl.closeTab(root.tabId);
			else if (m.button === Qt.RightButton) root.menu(m.x, m.y);
			else if ((m.modifiers & Qt.ControlModifier) || root.selecting) root.toggleSelect();
			else Fl.activate(root.tabId);
		}
	}

	// select circle
	Item {
		id: circle
		width: 28; height: parent.height
		visible: root.selecting || root.selected
		Rectangle {
			anchors.centerIn: parent
			width: 12; height: 12; radius: 6
			color: root.selected ? Fl.accent : "transparent"
			border.width: 1.5
			border.color: root.selected ? Fl.accent : Qt.rgba(1, 1, 1, 0.35)
		}
		MouseArea { id: pick; anchors.fill: parent; hoverEnabled: true; onClicked: root.toggleSelect() }
	}
	Favicon {
		id: fav
		x: circle.visible ? 28 : 9
		size: 18
		anchors.verticalCenter: parent.verticalCenter
		tab: root.tab
	}
	Text {
		anchors { left: fav.right; leftMargin: 10; right: parent.right; rightMargin: closeB.visible ? closeB.width + 8 : 8; verticalCenter: parent.verticalCenter }
		text: root.tab ? (root.tab.title || Fl.host(root.tab.url) || "New tab") : ""
		elide: Text.ElideRight
		color: root.active ? Fl.text : Fl.soft
		font.pixelSize: 13
	}
	Btn {
		id: closeB
		anchors { right: parent.right; rightMargin: 5; verticalCenter: parent.verticalCenter }
		visible: root.active || hit.containsMouse || hovered
		width: 26; height: 26; radius: 7; icon: "close"; iconSize: 12; tint: Fl.muted; tip: "Close (Ctrl+W)"
		onClicked: Fl.closeTab(root.tabId)
	}
}
