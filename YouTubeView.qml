import Quickshell
import QtQuick

// The Media tab's built-in YouTube Music. YouTube Music has no way in for other apps, so it's the
// site itself, small: Flare keeps it (signed in with Flare's profile) and lays it over this tab
// (FlareLink, flare/MusicHost.qml). Above it: back, forward, home, reload, and where the music comes from.
Item {
	id: root
	property bool shown: false
	property var dash: null     // the top panel (Dashboard.qml): `still` once it's done moving
	readonly property var yt: FlareLink.yt

	Binding { target: FlareLink; property: "wanted"; value: root.shown }
	Connections {
		target: FlareLink
		function onUpChanged() { if (FlareLink.up) FlareLink.load("yt"); }
	}
	Component.onCompleted: if (FlareLink.up) FlareLink.load("yt")

	component Label: Text {
		color: Theme.text
		textFormat: Text.PlainText
		elide: Text.ElideRight
		font.pixelSize: 13
	}

	Item {
		id: head
		anchors { left: parent.left; right: parent.right; top: parent.top }
		height: 46
		Row {
			id: steps
			anchors.verticalCenter: parent.verticalCenter
			spacing: 6
			RoundIcon { width: 38; height: 38; icon: "left"; iconSize: 16; usable: FlareLink.up && (root.yt.canBack ?? false); onClicked: FlareLink.go("yt", "back") }
			RoundIcon { width: 38; height: 38; icon: "right"; iconSize: 16; usable: FlareLink.up && (root.yt.canForward ?? false); onClicked: FlareLink.go("yt", "forward") }
			RoundIcon { width: 38; height: 38; icon: "home"; iconSize: 16; usable: FlareLink.up; onClicked: FlareLink.go("yt", "home") }
			RoundIcon { width: 38; height: 38; icon: "restart"; iconSize: 16; usable: FlareLink.up; onClicked: FlareLink.go("yt", "reload") }
		}
		Row {
			anchors { left: steps.right; leftMargin: 14; right: pick.left; rightMargin: 14; verticalCenter: parent.verticalCenter }
			spacing: 10
			Rectangle {
				anchors.verticalCenter: parent.verticalCenter
				width: 22; height: 22; radius: 11
				color: "#ff2d46"
				Icon { anchors.centerIn: parent; name: "play"; size: 12; color: "white"; fill: "white" }
			}
			Label {
				anchors.verticalCenter: parent.verticalCenter
				width: parent.width - 32
				text: (root.yt.title || "YouTube Music").replace(/ - YouTube Music$/, "")
				font { pixelSize: 15; weight: Font.DemiBold }
			}
		}
		LyricsToggle {
			anchors { right: pick.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
			width: 36; height: 36
		}
		SourcePick {
			id: pick
			anchors { right: parent.right; rightMargin: 46; verticalCenter: parent.verticalCenter }
			width: 230
			height: 42
			up: false
			room: root.height - 60
			listWidth: 300
		}
		CloseBuiltIn { anchors { right: parent.right; verticalCenter: parent.verticalCenter } }
	}

	WebSpot {
		id: spot
		site: "yt"
		anchors { left: parent.left; right: parent.right; top: head.bottom; topMargin: 10; bottom: parent.bottom }
		// the list of sources would be under the site: it goes away while that's open
		active: root.shown && (root.dash?.still ?? false) && FlareLink.up && !pick.open
		waiting: FlareLink.up ? "Opening YouTube Music…" : "Starting Flare…"
	}

	// A click elsewhere closes the list
	TapHandler {
		enabled: pick.open
		onTapped: point => { if (!pick.holds(root, point.position.x, point.position.y)) pick.close(); }
	}
}
