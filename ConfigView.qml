import Quickshell
import QtQuick

AwlWindow {
	canSplit: true
	id: root
	title: "Config"
	focus: true
	Keys.onEscapePressed: done()
	// Esc while a hotkey is being listened for stops that instead (the page takes the keys then)

	function showTab(name: string): void {
		const i = tabs.tabs.findIndex(t => t.name.toLowerCase() === name.toLowerCase());
		if (i >= 0) tabs.current = i;
	}
	Tabs {
		id: tabs
		// Opened from somewhere for one tab: AWL_CONFIG_TAB=clipper
		Component.onCompleted: { const want = (Quickshell.env("AWL_CONFIG_TAB") ?? "").toLowerCase(); const i = tabs.tabs.findIndex(t => t.name.toLowerCase() === want); if (i >= 0) current = i; }
		anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 8 }
		// Add a tab here, and its options with the same number below.
		tabs: [
			{ name: "Appearance", icon: "drop" },
			{ name: "Motion", icon: "motion" },
			{ name: "Hotkeys", icon: "keys" },
			{ name: "Clipper", icon: "record" },
			{ name: "Island", icon: "music" },
			{ name: "Lyrics", icon: "lyrics" },
			{ name: "Lock", icon: "lock" },
			{ name: "Voice", icon: "mic" },
			{ name: "Gaming", icon: "gamepad" }
		]
	}

	component Page: Flickable {
		id: page
		property int tab
		default property alias rows: rows.data
		anchors { top: tabs.bottom; topMargin: 6; bottom: parent.bottom; left: parent.left; right: parent.right }
		contentHeight: rows.height + 40
		clip: true
		boundsBehavior: Flickable.StopAtBounds
		visible: opacity > 0
		enabled: tabs.current === tab
		opacity: enabled ? 1 : 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(180) } }
		Column {
			id: rows
			anchors.horizontalCenter: parent.horizontalCenter
			y: 16
			width: Math.min(720, page.width - 60)
			spacing: 12
		}
	}

	Page {
		tab: 0
		SettingRow {
			setting: "scale"
			title: "Size"
			about: isAuto ? "Fitted to your screen. Drag to make all of awl bigger or smaller (applied when you let go); the arrow goes back to fitted."
				: "Makes all of awl bigger or smaller. Applied when you let go. The arrow fits it to your screen again."
			unset: Theme.autoScale
			from: 0.6
			to: 1.3
			step: 0.05
			live: false // the slider would move away under the cursor
		}
		StyleRow {}
		EdgeRow {}
		SettingRow {
			setting: "sound"
			title: "Wallpaper sound"
			about: "How loud wallpapers that come with sound play. All the way down is silent. Also in the sound mixer: click the speaker on the volume slider."
		}
		ColorRow {}
		SettingRow {
			setting: "clear"
			title: "See-through glass"
			about: usable ? "How much of what is behind the glass shows through it." : "Flat color is always solid."
			usable: !Theme.flat
		}
	}
	Page {
		tab: 3
		ClipperPage {}
	}
	Page {
		tab: 4
		IslandConfig {}
	}
	Page {
		tab: 5
		LyricsConfig {}
	}
	Page {
		tab: 6
		LockConfig {}
	}
	Page {
		tab: 7
		VoiceConfig {}
	}
	Page {
		tab: 8
		GamingConfig {}
	}
	Page {
		tab: 2
		HotkeysPage { showing: tabs.current === 2 }
	}
	Page {
		tab: 1
		SettingRow {
			setting: "speed"
			title: "Animation speed"
			about: "Higher is quicker. Watch the dot."
			from: 0.25
			to: 3
			step: 0.05
			Rectangle { // shows the speed
				anchors { left: parent.left; right: parent.right }
				height: 34
				radius: 17
				color: Qt.alpha(Theme.text, 0.06)
				Rectangle {
					id: dot
					width: 22
					height: 22
					y: 6
					radius: 11
					color: Theme.slider
					property real along: 0
					x: 6 + along * (parent.width - width - 12)
					SequentialAnimation on along {
						loops: Animation.Infinite
						running: tabs.current === 1
						NumberAnimation { to: 1; duration: Theme.ms(900); easing.type: Easing.InOutCubic }
						NumberAnimation { to: 0; duration: Theme.ms(900); easing.type: Easing.InOutCubic }
					}
				}
			}
		}
		SwapConfig { showing: tabs.current === 1 }
	}
}
