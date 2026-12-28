import QtQuick

// Shows the song's words on the desktop, or stops (Settings.desktopLyrics, DesktopLyrics.qml).
// Turning it on turns the lyrics on too, if they were off in the Media tab's ⋮ menu.
RoundIcon {
	id: toggle
	icon: "lyrics"
	iconSize: 15
	lit: Settings.desktopLyrics
	onClicked: {
		const on = !Settings.desktopLyrics;
		Settings.set("desktopLyrics", on);
		if (on && !Settings.lyrics) Settings.set("lyrics", true);
	}
	Tip { visible: toggle.hovered; text: Settings.desktopLyrics ? "Lyrics on the desktop: on" : "Show the lyrics on the desktop" }
}
