import QtQuick

// Network: Wi-Fi, Hotspot and VPN, as three tabs of one page.
Item {
	id: root
	property string flash
	property bool showing
	property int tab: 0
	readonly property var hotspotCards: ["Hotspot", "Name and password", "Connected devices"]
	readonly property var vpnCards: ["VPN", "Kinds of VPN"]
	onFlashChanged: if (flash) tab = hotspotCards.includes(flash) ? 1 : vpnCards.includes(flash) ? 2 : 0

	// Three tabs, side by side in one pill
	Rectangle {
		id: switcher
		x: Math.max(0, (root.width - Math.min(680, root.width - 30)) / 2 - 8)
		y: 8
		width: 360
		height: 40
		radius: 20
		color: Qt.alpha(Theme.text, 0.07)
		Rectangle {
			x: 4 + root.tab * (parent.width - 8) / 3
			y: 4
			width: (parent.width - 8) / 3
			height: parent.height - 8
			radius: height / 2
			color: Qt.alpha(Theme.text, 0.16)
			Behavior on x { NumberAnimation { duration: Theme.ms(220); easing.type: Easing.OutCubic } }
		}
		Row {
			x: 4
			y: 4
			Repeater {
				model: [{ name: "Wi-Fi", icon: "wifi" }, { name: "Hotspot", icon: "hotspot" }, { name: "VPN", icon: "lock" }]
				Item {
					required property var modelData
					required property int index
					width: (switcher.width - 8) / 3
					height: switcher.height - 8
					Row {
						anchors.centerIn: parent
						spacing: 8
						Icon { name: modelData.icon; size: 16; anchors.verticalCenter: parent.verticalCenter; color: root.tab === index ? Theme.text : Theme.textDim }
						Text { text: modelData.name; color: Theme.text; font { pixelSize: 13; weight: root.tab === index ? Font.DemiBold : Font.Normal } }
					}
					MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.tab = index }
				}
			}
		}
	}
	component Part: Item {
		property int index
		anchors { left: parent.left; right: parent.right; top: switcher.bottom; topMargin: 4; bottom: parent.bottom }
		visible: opacity > 0
		opacity: root.tab === index ? 1 : 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(160) } }
	}
	Part {
		index: 0
		WifiPage { anchors.fill: parent; showing: root.showing && root.tab === 0; flash: root.tab === 0 ? root.flash : "" }
	}
	Part {
		index: 1
		HotspotPage { anchors.fill: parent; showing: root.showing && root.tab === 1; flash: root.tab === 1 ? root.flash : "" }
	}
	Part {
		index: 2
		VpnPage { anchors.fill: parent; showing: root.showing && root.tab === 2; flash: root.tab === 2 ? root.flash : "" }
	}
}
