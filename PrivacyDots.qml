import Quickshell
import Quickshell.Wayland
import QtQuick

// The mic and camera dots (Privacy.qml), at the right edge of every screen, below where windows'
// title bars (and their close buttons) are, above everything, full screen
// windows too: orange with a mic while something listens, green with a camera while something
// watches. Pointing at them says what, and below, where each of those apps is connected on the
// internet (address, site name, port). Amber when the watch itself was stopped. There's no way to
// hide them: nothing in Config, and no key.
PanelWindow {
	id: root
	required property var modelData
	screen: modelData

	readonly property bool warn: !Privacy.watching || Privacy.stoppedLately
	readonly property bool wanted: Privacy.micOn || Privacy.cameraOn || Privacy.brief !== "" || warn
	// pointed at, or clicked to keep it open: what's using them, and where they're connected
	property bool pointed: false
	property bool overCard: false
	property bool pinned: false
	property bool hoverOpen: false
	property bool open: hoverOpen || pinned
	// opened at once by the pointer, closed only once it has been off them a moment: widening moves
	// the dots out from under it, and that mustn't close them again
	onPointedChanged: hoverCheck()
	onOverCardChanged: hoverCheck()
	function hoverCheck(): void { if (pointed || overCard) { hoverOpen = true; hoverLetGo.stop(); } else hoverLetGo.restart(); }
	Timer { id: hoverLetGo; interval: 350; onTriggered: root.hoverOpen = false }
	onWantedChanged: if (!wanted) pinned = false

	// gone at once, not faded, while Clipper takes a picture or the screen is recorded or shared (Privacy.hidden)
	visible: (wanted || pill.opacity > 0) && !Privacy.hidden
	anchors { top: true; right: true }
	// Below the top-right corner, where apps put their close button: past the frame, Hyprland's gap
	// above windows (gaps_out, 20) and a title bar's height. Tucked into the gap at the right edge, so
	// the dots sit beside a window, not on it.
	margins { top: Math.round(Theme.sides.t * Theme.scale + 20 + 56); right: Math.round(3 * Theme.scale) }
	exclusionMode: ExclusionMode.Ignore
	WlrLayershell.layer: WlrLayer.Overlay
	WlrLayershell.namespace: "awl-privacy"
	color: "transparent"
	// as wide as the pill can get, always: a window that grew under the pointer could lose it. Only
	// the pill and the card take clicks; the rest of it lets them through
	implicitWidth: Math.ceil((644) * Theme.scale)
	mask: Region { item: pill; regions: [Region { item: card.visible ? card : null }] }
	implicitHeight: Math.ceil((pill.height + (card.visible ? card.height + 6 : 0) + 4) * Theme.scale)

	// the apps, each once, with where they are connected: [{name, kinds: ["mic"], to: [...]}]
	readonly property var apps: {
		const out = [];
		for (const kind of ["mic", "camera"]) {
			for (const u of Privacy[kind]) {
				let a = out.find(x => x.name === u.name);
				if (!a) { a = { name: u.name, kinds: [], to: [] }; out.push(a); }
				if (!a.kinds.includes(kind)) a.kinds.push(kind);
				for (const t of (u.to ?? [])) if (!a.to.some(x => x.ip === t.ip && x.port === t.port)) a.to.push(t);
			}
		}
		return out;
	}

	readonly property string said: {
		const parts = [];
		if (warn) parts.push(Privacy.watching ? "The mic and camera watch was stopped and started again" : "The mic and camera watch isn't running");
		if (Privacy.micOn) parts.push("Mic: " + Privacy.names(Privacy.mic));
		if (Privacy.cameraOn) parts.push("Camera: " + Privacy.names(Privacy.camera));
		if (Privacy.brief === "mic" && !Privacy.micOn) parts.push("The mic was opened for a moment");
		if (Privacy.brief === "camera" && !Privacy.cameraOn) parts.push("The camera was opened for a moment");
		return parts.join("  ·  ");
	}

	Scaled {
		Rectangle {
			id: pill
			anchors { right: parent.right; rightMargin: 2 }
			y: 2
			readonly property real full: dots.width + 16 + (root.open ? Math.ceil(saidWidth.width) + 18 : 0)
			TextMetrics { id: saidWidth; text: root.said; font: words.font }
			width: Math.min(full, 640)
			height: 26
			radius: 13
			color: Qt.alpha("#0c0b10", 0.88)
			border { width: 1; color: Qt.alpha(root.warn ? Theme.warning : "#ffffff", root.warn ? 0.7 : 0.14) }
			opacity: root.wanted && !Privacy.hidden ? 1 : 0
			Behavior on opacity { enabled: !Privacy.hidden; NumberAnimation { duration: Theme.ms(160) } }
			Behavior on width { NumberAnimation { duration: Theme.ms(180); easing.type: Easing.OutCubic } }
			clip: true

			Row {
				id: dots
				x: 8
				anchors.verticalCenter: parent.verticalCenter
				spacing: 6
				Dot { shown: root.warn; tint: Theme.warning; icon: "alert" }
				Dot { shown: Privacy.micOn || Privacy.brief === "mic"; tint: "#ff9f0a"; icon: "mic"; blink: !Privacy.micOn }
				Dot { shown: Privacy.cameraOn || Privacy.brief === "camera"; tint: "#30d158"; icon: "camera"; blink: !Privacy.cameraOn }
			}
			Text {
				id: words
				anchors { left: dots.right; leftMargin: 10; verticalCenter: parent.verticalCenter }
				width: pill.width - dots.width - 28
				text: root.said
				color: "#f4f2fa"
				font { pixelSize: 12; weight: Font.DemiBold }
				elide: Text.ElideRight
				textFormat: Text.PlainText // app names come from the apps: never read as markup
				opacity: root.open ? 1 : 0
				Behavior on opacity { NumberAnimation { duration: Theme.ms(140) } }
			}
			MouseArea {
				anchors.fill: parent
				hoverEnabled: true
				onContainsMouseChanged: root.pointed = containsMouse
				onClicked: root.pinned = !root.pinned
			}
		}

		// what each app is connected to
		Rectangle {
			id: card
			visible: root.open && root.apps.length > 0 && root.wanted
			anchors { right: pill.right; top: pill.bottom; topMargin: 6 }
			width: 440
			height: rows.implicitHeight + 22
			radius: 14
			color: Qt.alpha("#0c0b10", 0.92)
			border { width: 1; color: Qt.alpha("#ffffff", 0.14) }
			Column {
				id: rows
				x: 14
				y: 11
				width: card.width - 28
				spacing: 10
				Repeater {
					model: root.apps
					Column {
						required property var modelData
						width: rows.width
						spacing: 3
						Row {
							spacing: 6
							Repeater {
								model: modelData.kinds
								Rectangle {
									required property string modelData
									width: 14; height: 14; radius: 7
									anchors.verticalCenter: parent.verticalCenter
									color: modelData === "mic" ? "#ff9f0a" : "#30d158"
									Icon { anchors.centerIn: parent; name: parent.modelData; size: 10; color: "#0c0b10" }
								}
							}
							Text { text: modelData.name; color: "#f4f2fa"; font.pixelSize: 13; font.weight: Font.DemiBold; textFormat: Text.PlainText }
						}
						Text {
							visible: modelData.to.length === 0
							text: "Not connected to the internet"
							color: "#a8a4b8"
							font.pixelSize: 12
							leftPadding: 20
						}
						Repeater {
							model: modelData.to.slice(0, 5)
							Text {
								required property var modelData
								width: rows.width
								leftPadding: 20
								text: "→ " + (modelData.host ? modelData.host + "  " : "") + modelData.ip + (modelData.port ? " : " + modelData.port : "") + (modelData.proto === "udp" ? "  (UDP)" : "")
								color: "#cfcbe0"
								font { pixelSize: 12; family: "monospace" }
								elide: Text.ElideMiddle
								textFormat: Text.PlainText // names come from the network: never read as markup
							}
						}
						Text {
							visible: modelData.to.length > 5
							leftPadding: 20
							text: "and " + (modelData.to.length - 5) + " more"
							color: "#a8a4b8"
							font.pixelSize: 12
						}
					}
				}
			}
			HoverHandler { onHoveredChanged: root.overCard = hovered }
		}
	}

	component Dot: Rectangle {
		property bool shown
		property color tint
		property string icon
		property bool blink: false
		property real pulse: 1
		visible: shown
		opacity: blink ? pulse : 1
		width: 18
		height: 18
		radius: 9
		color: tint
		Icon { anchors.centerIn: parent; name: parent.icon; size: 12; color: "#0c0b10" }
		SequentialAnimation on pulse {
			running: blink && shown
			loops: Animation.Infinite
			NumberAnimation { to: 0.35; duration: 380 }
			NumberAnimation { to: 1; duration: 380 }
		}
	}
}
