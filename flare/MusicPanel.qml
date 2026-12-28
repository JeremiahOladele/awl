import QtQuick
import QtWebEngine

// The music panel: the real YouTube Music or Spotify site in a column beside your tabs, signed in
// with the same profile as the rest of Flare. Each site stays loaded once opened, so music keeps
// playing while the panel is hidden. What's playing is read from the page every couple of seconds
// for the side panel's bottom row.
Item {
	id: root
	required property var profile
	readonly property bool shown: Fl.s("music")
	readonly property string src: Fl.s("src")
	property string song: ""
	property string artist: ""
	property string art: ""
	property bool playing: false
	property bool ytUsed: false
	property bool spUsed: false
	// never so wide that the page beside it has no room
	// It lies over the page. As wide as you drag it, up to 4/5 of the page's space.
	property real room: 2000
	readonly property real widest: Math.max(300, room * 0.8)
	width: shown ? Math.max(280, Math.min(Fl.s("musicW"), widest)) : 0
	visible: shown
	onShownChanged: if (shown) use()
	onSrcChanged: if (shown) use()
	function use(): void { if (src === "sp") spUsed = true; else ytUsed = true; }
	readonly property var view: src === "sp" ? (spLoader.item ? spLoader.item.view : null) : (ytLoader.item ? ytLoader.item.view : null)
	// Both sites' pages, once loaded (MediaWatch.qml asks them what plays)
	readonly property var views: [ytLoader.item ? ytLoader.item.view : null, spLoader.item ? spLoader.item.view : null].filter(v => v)

	function toggle(): void {
		const v = playingView || view;
		if (v) v.runJavaScript(`(() => {
			const b = document.querySelector('#play-pause-button, [data-testid="control-button-playpause"]');
			if (b) { b.click(); return; }
			const a = document.querySelector('video, audio');
			if (a) a.paused ? a.play() : a.pause();
		})()`);
	}
	property var playingView: null
	Timer {
		interval: 2000
		repeat: true
		running: root.ytUsed || root.spUsed
		triggeredOnStart: true
		onTriggered: {
			for (const l of [ytLoader.item, spLoader.item]) {
				const v = l ? l.view : null;
				if (!v) continue;
				v.runJavaScript(`(() => {
					const m = navigator.mediaSession && navigator.mediaSession.metadata;
					const media = [...document.querySelectorAll('video, audio')];
					const p = navigator.mediaSession && navigator.mediaSession.playbackState === 'playing' || media.some(x => !x.paused);
					const art = m && m.artwork && m.artwork.length ? m.artwork[m.artwork.length - 1].src : '';
					return { t: m ? m.title : '', a: m ? m.artist : '', art: art, p: !!p };
				})()`, r => {
					if (!r) return;
					if (r.p || root.playingView === v || !root.playingView) {
						root.song = r.t || ""; root.artist = r.a || ""; root.art = r.art || ""; root.playing = r.p;
						if (r.p) root.playingView = v;
					}
				});
			}
		}
	}

	// its own backdrop and shadow: it sits over the page
	Rectangle {
		anchors { fill: parent; margins: -8 }
		radius: 24
		color: "transparent"
		border.width: 8
		border.color: Qt.rgba(0, 0, 0, 0.22)
	}
	Rectangle {
		anchors.fill: parent
		radius: 16
		color: Fl.bg
		border.width: 1
		border.color: Qt.rgba(1, 1, 1, 0.09)
	}

	// A site's page, drawn at full size inside the scaled window so it stays sharp at any app size
	// (Ctrl+plus / Ctrl+minus), the way the tabs' pages are.
	component Site: Item {
		property alias view: page
		property string address
		WebEngineView {
			id: page
			width: parent.width * Fl.s("uiScale")
			height: parent.height * Fl.s("uiScale")
			scale: 1 / Fl.s("uiScale")
			transformOrigin: Item.TopLeft
			zoomFactor: Fl.s("uiScale")
			profile: root.profile
			url: parent.address
			settings.forceDarkMode: Fl.darkFor(url.toString())
		}
	}

	Column {
		anchors { fill: parent; margins: 10 }
		spacing: 8
		Item {
			width: parent.width
			height: 32
			Rectangle {
				id: switcher
				height: 32
				width: srcRow.width + 6
				radius: 10
				color: Fl.panel2
				Row {
					id: srcRow
					x: 3; y: 3
					spacing: 3
					Repeater {
						model: [{ id: "yt", name: "YouTube Music" }, { id: "sp", name: "Spotify" }]
						Rectangle {
							required property var modelData
							width: label.width + 20; height: 26; radius: 8
							color: root.src === modelData.id ? Fl.raised : "transparent"
							Text { id: label; anchors.centerIn: parent; text: parent.modelData.name; color: root.src === parent.modelData.id ? Fl.text : Fl.muted; font.pixelSize: 12; font.weight: Font.DemiBold }
							MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Fl.set("src", parent.modelData.id) }
						}
					}
				}
			}
			Row {
				anchors { right: parent.right; verticalCenter: parent.verticalCenter }
				Btn { width: 30; height: 30; icon: "reload"; iconSize: 14; tint: Fl.muted; tip: "Reload"; onClicked: root.view && root.view.reload() }
				Btn { width: 30; height: 30; icon: "close"; iconSize: 13; tint: Fl.muted; tip: "Hide (music keeps playing)"; onClicked: Fl.set("music", false) }
			}
		}
		Rectangle {
			width: parent.width
			height: parent.height - 40
			radius: 14
			color: "#0b0b0d"
			clip: true
			border.width: 1
			border.color: Fl.line
			Loader {
				id: ytLoader
				anchors { fill: parent; margins: 1 }
				active: root.ytUsed
				visible: root.src === "yt"
				sourceComponent: Site { address: "https://music.youtube.com/" }
			}
			Loader {
				id: spLoader
				anchors { fill: parent; margins: 1 }
				active: root.spUsed
				visible: root.src === "sp"
				sourceComponent: Site { address: "https://open.spotify.com/" }
			}
		}
	}

	// drag the right edge to make the panel wider or narrower
	Rectangle {
		anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
		width: 6
		z: 10
		color: grip.containsMouse || grip.pressed ? Qt.alpha(Fl.accent, 0.5) : "transparent"
		MouseArea {
			id: grip
			anchors { fill: parent; leftMargin: -3; rightMargin: -3 }
			hoverEnabled: true
			cursorShape: Qt.SizeHorCursor
			preventStealing: true
			property real startX
			property real startW
			onPressed: m => { startX = mapToItem(null, m.x, 0).x; startW = root.width; }
			onPositionChanged: m => {
				if (!pressed) return;
				const w = startW + (mapToItem(null, m.x, 0).x - startX) / Fl.s("uiScale");
				Fl.set("musicW", Math.round(Math.max(280, Math.min(root.widest, w))));
			}
		}
	}
}
