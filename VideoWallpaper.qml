import QtQuick
import QtMultimedia

// A looping video, with its sound when `volume` is above 0 (Settings.sound, for the one in front).
// Its loudness is set on its PipeWire stream, by Engine.qml, not in the player: the player passes
// its volume on to the stream, and PipeWire remembers the last one for the next stream ("quickshell"),
// so a video turned down to 0 as another faded in made every later one start silent. Only the video
// that's heard has a sound stream at all.
VideoOutput {
	id: root
	property string path
	property bool paused: false
	property real volume: 0
	fillMode: VideoOutput.PreserveAspectCrop
	// Transparent until the first frame, so the still picture shows through
	opacity: player.position > 0 ? 1 : 0
	onPausedChanged: paused ? player.pause() : player.play()
	MediaPlayer {
		id: player
		source: root.path ? "file://" + root.path : ""
		videoOutput: root
		loops: MediaPlayer.Infinite
		audioOutput: root.volume > 0 ? sound : null
		property AudioOutput sound: AudioOutput { volume: 1 }
		Component.onCompleted: if (!root.paused) play()
	}
}
