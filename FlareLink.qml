pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// The link to Flare (flare/MusicHost.qml), which keeps the built-in Spotify and YouTube Music sites
// for the Media tab: they are real web pages, and the shell can't hold one. A line of JSON each way
// over $XDG_RUNTIME_DIR/flare-music.sock; Flare is started (flare --music: no browser window) when
// it's wanted and not there. Flare lays a site over the panel when asked (show), and answers Spotify
// Web API calls made inside its signed-in Spotify page (spotify).
Singleton {
	id: root
	readonly property string path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/flare-music.sock"
	property bool wanted: false        // a built-in source is on screen: connect, starting Flare if need be
	readonly property bool up: sock.connected
	property bool hover: false         // the cursor is on the site Flare lays over the panel
	property var yt: ({ loaded: false })
	property var sp: ({ loaded: false })
	property var side: ({ loaded: false }) // a page sent from Flare to the side panel ("Send to sidebar")
	signal sideSent()                      // one was just sent: the side panel opens on it
	property string showing: ""
	signal raised(string site)         // the desktop asked to go to what plays there

	Socket {
		id: sock
		path: root.path
		parser: SplitParser { onRead: line => root.got(line) }
		onConnectionStateChanged: {
			if (connected) { root.restarting = false; root.send({ hello: true }); }
			else {
				root.hover = false;
				root.showing = "";
				root.shownAt = "";
				root.side = { loaded: false };
				root.sideAt = "";
				for (const id in root.waiting) root.waiting[id]({ status: 0, error: "offline" });
				root.waiting = {};
			}
		}
	}

	// ---- Connecting; Flare is started when it doesn't answer (and again every 20 s while it doesn't;
	// every 2.5 s after asking it to restart: a new one leaves while the old one is still closing) ----
	property real startedAt: 0
	property bool restarting: false
	Timer {
		interval: 500
		repeat: true
		triggeredOnStart: true
		running: (root.wanted || root.restarting) && !sock.connected
		onTriggered: {
			sock.connected = true;
			if (Date.now() - root.startedAt > (root.restarting ? 2500 : 20000)) {
				root.startedAt = Date.now();
				Quickshell.execDetached([Quickshell.shellPath("flare/flare"), "--music"]);
			}
		}
	}

	// Flare calls (shell.qml, ipc call flare connect): it has a page for the side panel. Connect to the
	// Flare that's there, without starting one; a few tries, as it may still be opening its socket.
	function call(): void { calls = 10; }
	property int calls: 0
	Timer {
		interval: 300
		repeat: true
		triggeredOnStart: true
		running: root.calls > 0 && !sock.connected
		onTriggered: { root.calls--; sock.connected = true; }
	}

	// Flare quits and is started again: it reads where Widevine is only when it starts
	function restart(): void {
		if (!send({ quit: true })) return;
		restarting = true;
		startedAt = Date.now();
	}

	function send(m: var): bool {
		if (!sock.connected) return false;
		sock.write(JSON.stringify(m) + "\n");
		sock.flush();
		return true;
	}

	// ---- Asking and being answered ----
	property int nextId: 1
	property var waiting: ({})   // id → function(answer)
	property var askedAt: ({})
	function ask(m: var, done: var): void {
		const id = nextId++;
		m.id = id;
		waiting[id] = done;
		askedAt[id] = Date.now();
		if (!send(m)) { delete waiting[id]; done({ status: 0, error: "offline" }); }
	}
	// A Spotify Web API call, as the signed-in page: done({status, data | error})
	function spotify(method: string, path: string, body: var, done: var): void {
		ask({ sp: { method: method, path: path, body: body ?? null } }, a => done(a.r ?? a));
	}
	function spotifyInfo(done: var): void { ask({ spinfo: true }, a => done(a.r ?? null)); }
	Timer {
		interval: 5000
		repeat: true
		running: Object.keys(root.waiting).length > 0
		onTriggered: {
			const now = Date.now();
			for (const id in root.waiting) if (now - root.askedAt[id] > 30000) {
				const f = root.waiting[id];
				delete root.waiting[id];
				f({ status: 0, error: "timeout" });
			}
		}
	}

	function got(line: string): void {
		let m;
		try { m = JSON.parse(line); } catch (e) { return; }
		if (m.id !== undefined) {
			const f = waiting[m.id];
			if (f) { delete waiting[m.id]; delete askedAt[m.id]; f(m); }
			return;
		}
		if (m.hover !== undefined) hover = m.hover;
		if (m.state) {
			yt = m.state.yt ?? { loaded: false };
			sp = m.state.sp ?? { loaded: false };
			const had = side.loaded === true;
			side = m.state.side ?? { loaded: false };
			if (!had && side.loaded) sideSent(); // sent before this end was listening: shown all the same
			showing = m.state.showing ?? "";
		}
		if (m.raise) raised(m.raise);
		if (m.sideSent) sideSent();
	}

	// ---- The site laid over the panel ----
	property string shownAt: "" // what was last asked: site and place, so the same isn't asked again
	// x, y, width, height: on the screen (the window's units, not the panel's: awl's size scales those).
	// zoom: how big the page is drawn, awl's size.
	function show(site: string, x: real, y: real, width: real, height: real, screen: string, zoom: real): void {
		const key = [site, Math.round(x), Math.round(y), Math.round(width), Math.round(height), screen, zoom].join(",");
		if (key === shownAt) return;
		if (send({ show: site, rect: [x, y, width, height], screen: screen, zoom: zoom })) shownAt = key;
	}
	function hide(): void {
		if (shownAt === "") return;
		shownAt = "";
		if (hover) held = true;
		send({ hide: true });
	}
	// The site was put away under the cursor (signed in, or back to awl's look): the cursor is still
	// on the panel, but Hyprland tells the panel only at the cursor's next move. The panel stays
	// open meanwhile, and lets go once its own hover takes over or the cursor is off it (Dashboard.qml).
	property bool held: false
	function load(site: string): void { send({ load: site }); }

	// ---- The sidebar page, laid over the side panel (SidePanel.qml); put away, it pauses ----
	property string sideAt: ""
	function sideShow(x: real, y: real, width: real, height: real, screen: string, zoom: real): void {
		const key = [Math.round(x), Math.round(y), Math.round(width), Math.round(height), screen, zoom].join(",");
		if (key === sideAt) return;
		if (send({ sideShow: [x, y, width, height], screen: screen, zoom: zoom })) sideAt = key;
	}
	function sideHide(): void {
		if (sideAt === "") return;
		sideAt = "";
		send({ sideHide: true });
	}
	function sideGo(what: string): void { send({ sideGo: what }); }
	function go(site: string, what: string): void { send({ go: site, what: what }); }
}
