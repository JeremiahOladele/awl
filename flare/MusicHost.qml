import QtQuick
import QtQuick.Window
import QtQuick.Effects
import QtWebEngine
import Flare.Native

// awl's built-in Spotify and YouTube Music. The real sites, signed in with Flare's profile (the same
// sign-in as the music panel's), kept here so they play on whether Flare's own window is open or
// not. awl talks to this over $XDG_RUNTIME_DIR/flare-music.sock, one line of JSON each way:
//
//   from awl                                       answer / what it does
//   {hello}                                        {state}
//   {show: "yt"|"sp", rect: [x,y,w,h], screen}     lays that site over awl's panel there (a layer surface)
//   {hide}                                         takes it away (it keeps playing)
//   {load: site}                                   opens the site unseen
//   {go: site, what: back|forward|reload|home|url}
//   {id, sp: {method, path, body}}                 {id, r: {status, data | error}}: a Spotify Web API call,
//                                                  made inside the Spotify page with its own sign-in
//   {id, spinfo}                                   {id, r: {token, anon, device, drm}}
//   {quit}: saves and quits (awl starts Flare again: to pick up Widevine, read only at start)
//   {sideShow: [x,y,w,h], screen, zoom}            lays the sidebar page over awl's side panel there
//   {sideHide}                                     takes it away, pausing what plays on it
//   {sideGo: back|forward|reload|flare|close}      flare: back to a tab in Flare's window
//
// The sidebar page: a tab of Flare's sent to awl's side panel ("Send to sidebar", Flare.qml
// sendToSide). Its own page moves here, still playing; told to awl as {sideSent} and in state.side.
//
// To awl: {state: {showing, yt: {...}, sp: {...}}} when something changes, {hover} while the cursor is
// on the site (so the panel stays open), {raise: site} when the desktop asks to go to what plays here.
// For tests, FLARE_YTM_URL, FLARE_SPOTIFY_URL and FLARE_SPOTIFY_API point the sites elsewhere.
Window {
	id: host
	required property var profile
	required property var browser   // Flare's window: hidden while only this runs (flare --music)
	property bool playing: false    // a page here or in Flare plays (MediaWatch)
	visible: false
	transientParent: null // a surface of its own, not a dialog of Flare's window
	color: "transparent"
	flags: Qt.FramelessWindowHint
	title: "Flare music"
	width: 800
	height: 500

	readonly property var home: ({
		yt: Native.env("FLARE_YTM_URL") || "https://music.youtube.com/",
		sp: Native.env("FLARE_SPOTIFY_URL") || "https://open.spotify.com/"
	})
	readonly property string api: Native.env("FLARE_SPOTIFY_API") || "https://api.spotify.com"
	readonly property string tok: "__awl" + Math.random().toString(36).slice(2) + "__"

	property string showing: ""
	// The shell's size (Theme.scale): the sites are zoomed to it, so they read like the panel around them
	property real zoom: 1
	property bool ytUsed: false
	property bool spUsed: false
	readonly property bool inUse: ytUsed || spUsed || sideView !== null
	signal backToFlare(var view)
	function use(site: string): void { if (site === "sp") spUsed = true; else if (site === "yt") ytUsed = true; }
	function viewOf(site: string): var {
		if (site === "side") return sideView;
		const l = site === "sp" ? spLoader : site === "yt" ? ytLoader : null;
		return l && l.item ? l.item.view : null;
	}
	// For MediaWatch: site → its page
	function siteViews(): var {
		const found = {};
		for (const s of ["yt", "sp", "side"]) { const v = viewOf(s); if (v) found[s] = v; }
		return found;
	}

	function say(m: var): void { Native.musicSend(JSON.stringify(m)); }
	property string told: ""
	function report(force: bool): void {
		const of = s => {
			const v = viewOf(s);
			return v ? { loaded: true, url: v.url.toString(), title: v.title, loading: v.loading, canBack: v.canGoBack, canForward: v.canGoForward }
				: { loaded: false };
		};
		const st = JSON.stringify({ state: { showing: host.showing, yt: of("yt"), sp: of("sp"), side: of("side") } });
		if (!force && st === told) return;
		told = st;
		Native.musicSend(st);
	}

	Connections {
		target: Native
		function onMusicMessage(line) {
			let m;
			try { m = JSON.parse(line); } catch (e) { return; }
			host.handle(m);
		}
	}
	function handle(m: var): void {
		if (m.gone) { if (Native.musicListeners() === 0) put(); return; }
		if (m.hello) { report(true); return; }
		if (m.show) {
			use(m.show);
			const r = m.rect;
			const was = showing;
			showing = m.show;
			zoom = Math.max(0.3, Math.min(3, Number(m.zoom) || 1));
			Native.place(host, m.screen || "", Math.round(r[0]), Math.round(r[1]), Math.max(1, Math.round(r[2])), Math.max(1, Math.round(r[3])));
			if (was === "") { content.opacity = 0; fade.restart(); }
			report(true);
			return;
		}
		if (m.hide) { put(); return; }
		if (m.load) { use(m.load); report(true); return; }
		if (m.go) { go(m.go, m.what || "home"); return; }
		if (m.sideShow) { showSide(m.sideShow, m.screen || "", Number(m.zoom) || 1); return; }
		if (m.sideHide) { hideSide(); return; }
		if (m.sideGo) { sideGo(m.sideGo); return; }
		if (m.sp) { spCall(m.id, m.sp, Date.now()); return; }
		if (m.quit) { Fl.saveNow(); Qt.quit(); return; }
		if (m.spinfo) {
			const v = viewOf("sp");
			if (!v) { say({ id: m.id, r: null }); return; }
			v.runJavaScript("window.__awlsp ? JSON.stringify(window.__awlsp.info()) : 'null'", r => Native.musicSend(`{"id":${Number(m.id)},"r":${r || "null"}}`));
		}
	}
	// Away (still playing)
	function put(): void {
		if (visible) visible = false;
		showing = "";
		report(true);
	}
	function go(site: string, what: string): void {
		use(site);
		const v = viewOf(site);
		if (!v) return;
		if (what === "back") v.goBack();
		else if (what === "forward") v.goForward();
		else if (what === "reload") v.reload();
		else if (what === "home") v.url = home[site];
		else if (/^https?:\/\//.test(what)) v.url = what;
	}
	// The desktop asked to go to what plays here: awl shows it
	function raised(site: string): void { say({ raise: site }); }

	// ---------------------------------------------------------------- Spotify's Web API, from inside its page
	// The page asks Spotify for its own key (open.spotify.com/api/token) and sends it with its own calls;
	// `spScript` keeps the newest it saw, so calls made here are made as the page, signed in as you.
	readonly property string spScript: `(() => {
		if (window.__awlsp) return;
		const API = ${JSON.stringify(host.api)}, TOK = ${JSON.stringify(host.tok)};
		const s = { token: '', anon: true, device: '', drm: null, done: {} };
		// Whether the engine can play protected music (Widevine, see browserWidevine in main.cpp)
		try {
			navigator.requestMediaKeySystemAccess('com.widevine.alpha', [{ initDataTypes: ['cenc'],
				audioCapabilities: [{ contentType: 'audio/mp4; codecs="mp4a.40.2"', robustness: 'SW_SECURE_CRYPTO' },
					{ contentType: 'audio/webm; codecs="opus"', robustness: 'SW_SECURE_CRYPTO' }] }])
				.then(() => { s.drm = true; }, () => { s.drm = false; });
		} catch (e) { s.drm = false; }
		const note = v => { if (typeof v === 'string' && /^Bearer\\s+\\S{20,}/i.test(v)) s.token = v.replace(/^Bearer\\s+/i, ''); };
		const look = (url, headers) => {
			try {
				if (headers) {
					if (headers instanceof Headers) note(headers.get('authorization'));
					else if (Array.isArray(headers)) { for (const h of headers) if (/^authorization$/i.test(h[0])) note(h[1]); }
					else for (const k in headers) if (/^authorization$/i.test(k)) note(headers[k]);
				}
				const m = /\\/devices\\/(?:hobs_)?([0-9a-f]{32,})/i.exec(url || '');
				if (m) s.device = m[1];
			} catch (e) {}
		};
		const f = window.fetch;
		window.fetch = function (input, init) {
			let url = '';
			try {
				url = typeof input === 'string' ? input : (input && input.url) || String(input);
				look(url, init && init.headers);
				if (typeof Request !== 'undefined' && input instanceof Request) look(url, input.headers);
			} catch (e) {}
			const p = f.apply(this, arguments);
			if (/\\/api\\/token\\b/.test(url))
				p.then(r => r.clone().json()).then(j => { if (j && j.accessToken) { s.token = j.accessToken; s.anon = !!j.isAnonymous; } }).catch(() => {});
			return p;
		};
		const set = XMLHttpRequest.prototype.setRequestHeader;
		XMLHttpRequest.prototype.setRequestHeader = function (k, v) { if (/^authorization$/i.test(k)) note(v); return set.apply(this, arguments); };
		const open = XMLHttpRequest.prototype.open;
		XMLHttpRequest.prototype.open = function (m, url) { look(String(url), null); return open.apply(this, arguments); };
		const finish = (id, d) => { s.done[id] = d; console.log(TOK + 'sp:' + id); };
		s.call = (id, r) => {
			const t0 = Date.now();
			const go = () => {
				const url = /^https?:/.test(r.path) ? r.path : API + r.path;
				const headers = { Authorization: 'Bearer ' + s.token };
				if (r.body !== undefined && r.body !== null) headers['Content-Type'] = 'application/json';
				f.call(window, url, { method: r.method || 'GET', headers: headers, body: r.body !== undefined && r.body !== null ? JSON.stringify(r.body) : undefined })
					.then(async res => {
						const t = await res.text();
						let d = null;
						try { d = t ? JSON.parse(t) : null; } catch (e) { d = t.slice(0, 400); }
						finish(id, { status: res.status, data: d });
					})
					.catch(e => finish(id, { status: 0, error: String(e) }));
			};
			// Just opened: the page hasn't asked for its key yet
			const wait = () => { if (s.token) go(); else if (Date.now() - t0 > 12000) finish(id, { status: 0, error: 'notoken' }); else setTimeout(wait, 250); };
			wait();
		};
		s.take = id => { const d = s.done[id]; delete s.done[id]; return JSON.stringify(d || { status: 0, error: 'gone' }); };
		s.info = () => ({ token: !!s.token, anon: s.anon, device: s.device, drm: s.drm });
		Object.defineProperty(window, '__awlsp', { value: s, enumerable: false });
	})()`

	// Calls asked before the page could take them wait here (up to 20 s)
	property var spWaiting: []
	function spCall(id: int, req: var, at: real): void {
		use("sp");
		const v = viewOf("sp");
		const later = () => {
			if (Date.now() - at > 20000) { say({ id: id, r: { status: 0, error: "notready" } }); return; }
			spWaiting.push({ id: id, req: req, at: at });
			spRetry.start();
		};
		if (!v || v.loading) { later(); return; }
		v.runJavaScript(`window.__awlsp ? (window.__awlsp.call(${Number(id)}, ${JSON.stringify(req)}), "ok") : "none"`, r => { if (r !== "ok") later(); });
	}
	Timer {
		id: spRetry
		interval: 400
		onTriggered: {
			const w = host.spWaiting;
			host.spWaiting = [];
			for (const c of w) host.spCall(c.id, c.req, c.at);
		}
	}
	function answer(v: var, what: string): void {
		if (!what.startsWith("sp:")) return;
		const id = Number(what.slice(3));
		v.runJavaScript(`window.__awlsp ? window.__awlsp.take(${id}) : "null"`, r => Native.musicSend(`{"id":${id},"r":${r || "null"}}`));
	}

	// ---------------------------------------------------------------- the sidebar page
	property var sideView: null
	property bool sidePaused: false // it played when it was put away: it plays again when shown
	function takeSide(v: var): void {
		if (sideView) sideGo("close");
		sideView = v;
		v.parent = sideBox;
		v.scale = 1;
		v.width = Qt.binding(() => sideBox.width);
		v.height = Qt.binding(() => sideBox.height);
		sideFit = 1;
		v.zoomFactor = Qt.binding(() => host.sideZoom * host.sideFit);
		v.settings.fullScreenSupportEnabled = false;
		v.visible = true;
		v.lifecycleState = WebEngineView.LifecycleState.Active;
		sidePaused = false;
		v.urlChanged.connect(sideReport);
		v.titleChanged.connect(sideReport);
		v.loadingChanged.connect(sideReport);
		v.loadingChanged.connect(fitSoon);
		report(true);
		say({ sideSent: true });
		// no awl listening (it connects when its Media tab wants the music): call it
		// (FLARE_AWL_IPC, for tests: what stands for "qs -c awl")
		if (Native.musicListeners() === 0) Native.run((Native.env("FLARE_AWL_IPC") || "qs -c awl").split(" ").concat(["ipc", "call", "flare", "connect"]));
	}
	function sideReport(): void { report(false); }
	property real sideZoom: 1
	// A page wider than the panel (YouTube's has a least width) is drawn smaller until it fits, so
	// nothing is cut off at the side
	property real sideFit: 1
	property int fitTries: 0
	function fitSoon(): void { fitTries = 0; fitLater.restart(); }
	Timer { id: fitLater; interval: 500; onTriggered: host.fitSide() }
	function fitSide(): void {
		const v = sideView;
		if (!v || !sideWin.visible) return;
		v.runJavaScript("[document.documentElement.scrollWidth, document.documentElement.clientWidth]", r => {
			if (!r || !(r[1] > 0) || host.sideView !== v) return;
			if (r[0] > r[1] + 1) {
				host.sideFit = Math.max(0.45, host.sideFit * r[1] / r[0] - 0.005);
				v.runJavaScript("window.scrollTo(0, window.scrollY)");
				if (++host.fitTries < 4) fitLater.restart(); // its layout changes with the width: again
			}
		});
	}
	function showSide(r: var, screen: string, zoom: real): void {
		if (!sideView) return;
		const z = Math.max(0.3, Math.min(3, zoom));
		if (z !== sideZoom || sideWin.width !== Math.max(1, Math.round(r[2]))) sideFit = 1; // fitted anew
		sideZoom = z;
		Native.place(sideWin, screen, Math.round(r[0]), Math.round(r[1]), Math.max(1, Math.round(r[2])), Math.max(1, Math.round(r[3])));
		fitSoon();
		if (sidePaused) {
			sidePaused = false;
			sideView.runJavaScript("document.querySelectorAll('video,audio').forEach(m => { if (m.__awlPaused) { m.__awlPaused = false; const p = m.play(); if (p) p.catch(() => {}); } })");
		}
	}
	function hideSide(): void {
		if (sideWin.visible) sideWin.visible = false;
		if (!sideView) return;
		sideView.runJavaScript("(() => { let n = 0; document.querySelectorAll('video,audio').forEach(m => { if (!m.paused) { m.pause(); m.__awlPaused = true; n++; } }); return n; })()",
			n => { if (n > 0) host.sidePaused = true; });
	}
	function sideGo(what: string): void {
		const v = sideView;
		if (!v) return;
		if (what === "back") v.goBack();
		else if (what === "forward") v.goForward();
		else if (what === "reload") v.reload();
		else if (what === "flare" || what === "close") {
			v.urlChanged.disconnect(sideReport);
			v.titleChanged.disconnect(sideReport);
			v.loadingChanged.disconnect(sideReport);
			v.loadingChanged.disconnect(fitSoon);
			sideView = null;
			sidePaused = false;
			sideWin.visible = false;
			if (what === "flare") backToFlare(v);
			else v.destroy();
			report(true);
		}
	}
	Window {
		id: sideWin
		visible: false
		transientParent: null
		color: "transparent"
		flags: Qt.FramelessWindowHint
		title: "Flare sidebar"
		width: 400
		height: 700
		Item {
			id: sideBox
			anchors.fill: parent
			layer.enabled: true
			layer.effect: MultiEffect {
				maskEnabled: true
				maskSource: sideCorners
				maskThresholdMin: 0.5
				maskSpreadAtMin: 1
			}
		}
		Rectangle {
			id: sideCorners
			anchors.fill: parent
			radius: 16
			visible: false
			layer.enabled: true
		}
	}

	// ---------------------------------------------------------------- the sites
	component Site: Item {
		id: siteItem
		required property string site
		property alias view: page
		WebEngineView {
			id: page
			anchors.fill: parent
			profile: host.profile
			settings.playbackRequiresUserGesture: false
			settings.fullScreenSupportEnabled: false
			// sign-in pop-ups and links that would open a window open here
			onNewWindowRequested: req => page.url = req.requestedUrl
			onJavaScriptConsoleMessage: (level, message) => { if (message.startsWith(host.tok)) host.answer(page, message.slice(host.tok.length)); }
			onUrlChanged: host.report(false)
			onTitleChanged: host.report(false)
			// awl's size (host.zoom), again after each load: a page can come back at its own
			onLoadingChanged: { host.report(false); zoomFactor = host.zoom; }
			Connections { target: host; function onZoomChanged() { page.zoomFactor = host.zoom; } }
			Component.onCompleted: {
				zoomFactor = host.zoom;
				if (siteItem.site === "sp") {
					const s = WebEngine.script();
					s.name = "awl-spotify";
					s.sourceCode = host.spScript;
					s.injectionPoint = WebEngineScript.DocumentCreation;
					s.worldId = WebEngineScript.MainWorld;
					s.runsOnSubFrames = false;
					page.userScripts.insert(s);
				}
				page.url = host.home[siteItem.site];
			}
		}
	}

	Item {
		id: content
		anchors.fill: parent
		opacity: 0
		NumberAnimation on opacity { id: fade; from: 0; to: 1; duration: 160; running: false }
		// rounded, like the card it lies over
		layer.enabled: true
		layer.effect: MultiEffect {
			maskEnabled: true
			maskSource: corners
			maskThresholdMin: 0.5
			maskSpreadAtMin: 1
		}
		Loader {
			id: ytLoader
			anchors.fill: parent
			active: host.ytUsed
			visible: host.showing === "yt"
			sourceComponent: Site { site: "yt" }
			onLoaded: host.report(true)
		}
		Loader {
			id: spLoader
			anchors.fill: parent
			active: host.spUsed
			visible: host.showing === "sp"
			sourceComponent: Site { site: "sp" }
			onLoaded: host.report(true)
		}
	}
	Rectangle {
		id: corners
		anchors.fill: parent
		radius: 16
		visible: false
		layer.enabled: true
	}
	// The cursor on it: awl keeps its panel open meanwhile
	property bool hovered: false
	onHoveredChanged: say({ hover: hovered })
	onVisibleChanged: if (!visible) hovered = false
	Connections {
		target: Native
		function onMusicHover(on) { host.hovered = on && host.visible; }
	}

	// Started for the music alone and nothing has played or been shown for a quarter of an hour: quit
	// (awl starts it again when it's wanted)
	Timer {
		interval: 60000
		repeat: true
		running: true
		property int idle: 0
		onTriggered: {
			const busy = host.visible || host.browser.visible || host.playing || host.sideView !== null;
			idle = busy ? 0 : idle + 1;
			if (idle >= 15) { Fl.saveNow(); Qt.quit(); }
		}
	}
}
