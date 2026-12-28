import QtQuick

// What a new tab shows: your wallpaper (the desktop's, your own picture, or a built-in one), a
// search box and the sites you open most. Right-click a site to take it off.
Rectangle {
	id: root
	signal go(string url)
	signal pickWallpaper
	radius: 14
	color: Fl.panel
	clip: true
	readonly property string wall: Fl.s("wall")
	readonly property var scene: Fl.scenes.find(s => s.id === wall) || null
	readonly property string picture: wall === "desktop" ? Fl.desktopWall : wall === "own" ? Fl.s("ownImage") : ""

	function focusSearch(): void { search.forceActiveFocus(); }

	Scene { anchors.fill: parent; visible: root.scene !== null; scene: root.scene || Fl.scenes[0] }
	Image {
		anchors.fill: parent
		visible: root.picture !== ""
		source: root.picture
		fillMode: Image.PreserveAspectCrop
		asynchronous: true
		sourceSize.width: 1920
	}
	Rectangle { anchors.fill: parent; color: "black"; opacity: 0.18 }

	Column {
		anchors.centerIn: parent
		anchors.verticalCenterOffset: -30
		width: Math.min(560, parent.width - 60)
		spacing: 24
		Row {
			anchors.horizontalCenter: parent.horizontalCenter
			spacing: 10
			Ico { anchors.verticalCenter: parent.verticalCenter; d: Fl.icons.flame; size: 36; filled: true; color: Fl.accent }
			Text { text: "Flare"; color: "white"; font.pixelSize: 40; font.weight: Font.Bold; style: Text.Raised; styleColor: Qt.rgba(0, 0, 0, 0.25) }
		}
		Rectangle {
			width: parent.width
			height: 52
			radius: 26
			color: Qt.rgba(0.08, 0.07, 0.11, 0.86)
			border.width: 1
			border.color: search.activeFocus ? Qt.alpha(Fl.accent, 0.7) : Qt.rgba(1, 1, 1, 0.14)
			Ico { x: 20; anchors.verticalCenter: parent.verticalCenter; d: Fl.icons.search; size: 18; color: Fl.muted }
			TextInput {
				id: search
				anchors { left: parent.left; leftMargin: 50; right: parent.right; rightMargin: 20; verticalCenter: parent.verticalCenter }
				color: Fl.text
				font.pixelSize: 15
				clip: true
				selectByMouse: true
				selectionColor: Qt.alpha(Fl.accent, 0.4)
				onAccepted: if (text.trim()) { root.go(Fl.toUrl(text)); text = ""; }
				Text { visible: !search.text; anchors.verticalCenter: parent.verticalCenter; text: "Search or type an address"; color: Fl.muted; font.pixelSize: 15 }
			}
		}
		Flow {
			width: Math.min(parent.width, sites.count * 90)
			anchors.horizontalCenter: parent.horizontalCenter
			spacing: 14
			Repeater {
				id: sites
				model: { Fl.rev; Fl.info; return Fl.topSites(8); }
				Rectangle {
					id: site
					required property var modelData
					width: 76; height: 82
					radius: 14
					color: siteHit.containsMouse ? Qt.rgba(0.12, 0.11, 0.16, 0.85) : Qt.rgba(0.08, 0.07, 0.11, 0.7)
					Rectangle {
						anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 12 }
						width: 36; height: 36; radius: 10
						color: Fl.text
						Image { id: si; anchors.centerIn: parent; width: 22; height: 22; source: site.modelData.icon || ""; sourceSize: Qt.size(44, 44); visible: status === Image.Ready }
						Text { visible: si.status !== Image.Ready; anchors.centerIn: parent; text: site.modelData.host.charAt(0).toUpperCase(); color: "#14121c"; font.pixelSize: 16; font.weight: Font.Bold }
					}
					Text {
						anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 10 }
						width: 68
						horizontalAlignment: Text.AlignHCenter
						elide: Text.ElideRight
						text: site.modelData.host.replace(/\.(com|org|net|io|co)$/, "")
						color: Fl.text
						font.pixelSize: 11
					}
					MouseArea {
						id: siteHit
						anchors.fill: parent
						hoverEnabled: true
						acceptedButtons: Qt.LeftButton | Qt.RightButton
						cursorShape: Qt.PointingHandCursor
						onClicked: m => {
							if (m.button === Qt.RightButton) { delete Fl.st.top[site.modelData.host]; Fl.changed(); }
							else root.go(site.modelData.url);
						}
					}
					Tip { visible: siteHit.containsMouse; text: site.modelData.title + "\nRight-click to remove" }
				}
			}
		}
	}

	Rectangle {
		anchors { right: parent.right; bottom: parent.bottom; margins: 16 }
		width: wpRow.width + 28; height: 36; radius: 10
		color: wpHit.containsMouse ? Qt.rgba(0.12, 0.11, 0.16, 0.9) : Qt.rgba(0.08, 0.07, 0.11, 0.82)
		Row {
			id: wpRow
			anchors.centerIn: parent
			spacing: 8
			Ico { anchors.verticalCenter: parent.verticalCenter; d: Fl.icons.image; size: 15 }
			Text { anchors.verticalCenter: parent.verticalCenter; text: "Wallpaper"; color: Fl.text; font.pixelSize: 13; font.weight: Font.DemiBold }
		}
		MouseArea { id: wpHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.pickWallpaper() }
	}
}
