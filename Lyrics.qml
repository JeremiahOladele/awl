pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// The words of the song the top panel's Media tab shows, from scripts/lyrics.py (LRCLIB). Looked up
// only while that tab is open, or the desktop shows them (Settings.desktopLyrics, DesktopLyrics.qml),
// once per song (the script keeps the answers). Off in the tab's ⋮ menu (Settings.lyrics): then
// nothing is sent.
Singleton {
	id: root
	// Opens Config › Lyrics, where the desktop lyrics are set up
	function configure(): void {
		Quickshell.execDetached({ command: ["qs", "-p", Quickshell.shellPath("Config.qml")], environment: { AWL_CONFIG_TAB: "lyrics" } });
	}
	property bool tabOpen: false // the Media tab shows a player (MediaPage)
	readonly property bool onDesktop: Settings.desktopLyrics
	readonly property bool wanted: tabOpen || onDesktop
	// The tab's player while it's open (it may be one picked there), else what plays
	readonly property var player: tabOpen ? Media.panel : Media.current

	// The song (not its length: a player starting it over may lose that for a moment)
	readonly property string key: player && player.trackTitle ? [player.trackTitle, player.trackArtist, player.trackAlbum].join("\n") : ""
	property string state: "idle" // looking, synced, plain, instrumental, none, error, off
	property var lines: []        // [[seconds, words], ...] for "synced"
	property string plain: ""     // for "plain"
	property string has: ""       // the song the answer is for

	// A new song's details come in pieces: wait for them to settle
	onKeyChanged: { settle.restart(); position = Media.placeOf(player); }
	// Looked up before the song's length came, and nothing found: again with it, which matches better
	property bool blind: false
	readonly property bool lengthKnown: (player?.length ?? 0) > 0
	onLengthKnownChanged: if (lengthKnown && blind && (state === "none" || state === "error")) look(true)
	// Looked up with a length that turned out wrong (a new song's details come in pieces): again with the
	// right one, or the words could be another version's, with other times
	readonly property real songLength: player?.length ?? 0
	property real askedLength: 0
	onSongLengthChanged: relook.restart()
	Timer {
		id: relook
		interval: 900
		onTriggered: if (root.key !== "" && root.key === root.has && root.askedLength > 0 && root.songLength > 0
			&& Math.abs(root.songLength - root.askedLength) > 4) root.look(true)
	}
	onWantedChanged: if (wanted) settle.restart()
	Connections {
		target: Settings
		function onLyricsChanged() { root.look(true); }
	}
	Timer { id: settle; interval: 350; onTriggered: root.look(false) }

	function look(again: bool): void {
		if (!wanted) return;
		if (!Settings.lyrics) { state = "off"; return; }
		if (key === "") { state = "none"; has = ""; return; }
		if (!again && key === has && state !== "error") return;
		has = key;
		blind = !((player.length || 0) > 0);
		askedLength = player.length || 0;
		lines = [];
		plain = "";
		state = "looking";
		job.running = false;
		job.answer = null;
		job.command = ["python3", Quickshell.shellPath("scripts/lyrics.py"), player.trackTitle ?? "",
			player.trackArtist ?? "", player.trackAlbum ?? "", String(player.length || 0)];
		job.forKey = key;
		job.running = true;
	}

	Process {
		id: job
		property string forKey
		property var answer: null
		stdout: SplitParser { onRead: line => { try { job.answer = JSON.parse(line); } catch (e) {} } }
		onExited: {
			if (forKey !== root.has) return; // another song came meanwhile
			const a = answer ?? { error: "no answer" };
			if (a.synced) { root.lines = a.synced; root.state = "synced"; }
			else if (a.plain) { root.plain = a.plain; root.state = "plain"; }
			else if (a.instrumental) root.state = "instrumental";
			else if (a.error) root.state = "error";
			else root.state = "none";
		}
	}

	// Where the song is, for the desktop (the tab keeps its own): MPRIS only tells where it was, so
	// ask a few times a second while it plays
	property real position: 0
	onPlayerChanged: position = Media.placeOf(player)
	Timer {
		interval: 200
		repeat: true
		running: root.onDesktop && root.state === "synced" && (root.player?.isPlaying ?? false) && (root.player?.positionSupported ?? false)
		onTriggered: { root.player.positionChanged(); root.position = Media.placeOf(root.player); }
	}
	readonly property int line: state === "synced" ? lineAt(position) : -1

	// The line being sung at that time, or -1 before the first
	function lineAt(seconds: real): int {
		let found = -1;
		for (let i = 0; i < lines.length; i++) {
			if (lines[i][0] <= seconds + 0.25) found = i;
			else break;
		}
		return found;
	}
}
