import QtQuick

// Leaves the built-in Spotify or YouTube Music (SpotifyView, YouTubeView) for the Media tab's own
// player: what plays newest, which is the built-in one while its song plays. The source list
// brings them back.
RoundIcon {
	id: close
	width: 38; height: 38
	icon: "close"
	iconSize: 15
	onClicked: Media.pick("")
	Tip { visible: close.hovered; text: "Back to the player" }
}
