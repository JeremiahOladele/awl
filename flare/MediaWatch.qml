import QtQuick
import QtWebEngine
import Flare.Native

// What Flare plays, for the desktop: told to Native, which shows it as media players on the session bus
// (MPRIS); play, pause, skip and seek asked from there are done in that page. Flare's music (the music
// panel, awl's built-in music) is one player, "Flare Music", and each tab with a song or a video is
// one of its own, so a tab never takes the music's place.
// Calls (Google Meet and the like) and the short sounds sites make aren't songs: they're no player at
// all. A call still lowers Flare's music while it lasts.
//
// Every page gets `script` (in the page's own world, before its scripts run): it remembers what the
// page's media buttons do (navigator.mediaSession's action handlers, which can't be read back) and
// which <video>/<audio> played last. Only pages that have made a sound are asked, once a second.
// Repeat and shuffle use the site's own buttons where it has them (YouTube Music, Spotify); on any
// other page the media itself repeats, and there is no shuffle.
// The volume and repeat set from the desktop are kept: the volume sits on top of the page's own (music
// sites set theirs again as each song starts), and repeat is put back when a site turns it off. Each
// site's volume is kept between runs (Fl "kept").
Item {
	id: root
	required property var window // Flare's window: its tabs' pages (views) and their ids
	required property var music  // the music panel: its sites' pages
	required property var host   // awl's built-in music (MusicHost.qml): its sites' pages
	visible: false

	readonly property string script: `(() => {
		if (window.__flare) return;
		const f = { actions: {}, last: null };
		Object.defineProperty(window, '__flare', { value: f, enumerable: false });
		// Lowered while a tab plays a video (f.setGain): the page still reads back its own volume, so
		// its slider and the volume Flare keeps for the site stay as they were
		const vol = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'volume');
		// The desktop's volume (f.desk, awl's Media tab) goes on top of the page's own, the same way: a
		// site setting its volume again as each song starts (or fading it in) can't undo it.
		const wanted = new WeakMap(), seen = new Set();
		f.gain = 1;
		f.desk = 1;
		const real = (e, v) => { try { vol.set.call(e, Math.max(0, Math.min(1, (Number(v) || 0) * f.gain * f.desk))); } catch (x) {} };
		Object.defineProperty(HTMLMediaElement.prototype, 'volume', {
			configurable: true, enumerable: vol.enumerable,
			get() { return wanted.has(this) ? wanted.get(this) : vol.get.call(this); },
			set(v) { wanted.set(this, v); real(this, v); }
		});
		// a media element the page made but never set a volume on still gets the desktop's and the gain
		f.own = e => { if (!(e instanceof HTMLMediaElement) || wanted.has(e)) return; wanted.set(e, vol.get.call(e)); real(e, wanted.get(e)); };
		f.apply = () => {
			for (const e of new Set([...document.querySelectorAll('video, audio'), ...seen])) {
				if (!wanted.has(e)) wanted.set(e, vol.get.call(e));
				real(e, wanted.get(e));
			}
		};
		f.setGain = g => { f.gain = g; f.apply(); };
		const ms = navigator.mediaSession;
		if (ms && ms.setActionHandler) {
			const set = ms.setActionHandler.bind(ms);
			ms.setActionHandler = function (action, fn) { f.actions[action] = fn; return set(action, fn); };
		}
		// what the page says of where it is in the song (navigator.mediaSession.setPositionState)
		f.told = null;
		if (ms && ms.setPositionState) {
			const tell = ms.setPositionState.bind(ms);
			ms.setPositionState = s => { f.told = s && s.duration > 0 ? { length: s.duration, position: s.position || 0, rate: s.playbackRate || 1, at: Date.now() } : null; return tell(s); };
		}
		document.addEventListener('emptied', () => f.told = null, true); // something else loads
		const play = HTMLMediaElement.prototype.play;
		HTMLMediaElement.prototype.play = function () { f.last = this; seen.add(this); f.own(this); return play.apply(this, arguments); };
		document.addEventListener('play', e => { f.last = e.target; seen.add(e.target); f.own(e.target); }, true);
		// Live sound or pictures (a call's people, your own camera) come as a MediaStream, not as a file
		f.live = e => typeof MediaStream !== 'undefined' && e.srcObject instanceof MediaStream;
		// A page in a call: it plays someone live, or it has a hang-up button for the browser to show
		f.inCall = () => !!f.actions.hangup || [...new Set([...document.querySelectorAll('video, audio'), ...seen])]
			.some(e => f.live(e) && !e.paused && e.srcObject.active);
		// A song or a video: not live, and not a short sound (a message coming in, a click), unless the
		// page says what it is. One still loading has no length yet: only counted once it had one.
		const long = new WeakSet();
		f.media = e => {
			if (f.live(e)) return false;
			if (ms && ms.metadata && ms.metadata.title) return true;
			if (e.duration >= 5) long.add(e); // (endless, as a radio is, too)
			return isNaN(e.duration) ? long.has(e) : e.duration >= 5;
		};
		// the one that plays: a playing one (the longest), else the one that played last
		f.pick = () => {
			const all = [...document.querySelectorAll('video, audio')];
			if (f.last && !all.includes(f.last)) all.push(f.last);
			return f.choose(all.filter(f.media));
		};
		f.choose = all => {
			const live = all.filter(e => !e.paused && !e.ended).sort((a, b) => (b.duration || 0) - (a.duration || 0));
			return live[0] || (f.last && all.includes(f.last) && f.last.currentTime > 0 ? f.last : null);
		};
		// Where the song is and how long it is. The media itself doesn't always know: songs that run into
		// each other without a gap (YouTube Music) are one long stream, which goes on counting from the
		// song before and gets longer as it loads. YouTube's player knows where each song begins in it; on
		// other pages what the page says counts when the stream isn't as long as the song.
		f.place = el => {
			const at = { position: el ? el.currentTime : 0, length: el && isFinite(el.duration) ? el.duration : 0 };
			const p = document.getElementById('movie_player');
			if (p && p.getCurrentTime && p.getDuration && document.querySelector('ytmusic-player-bar')) {
				if (p.classList.contains('ad-showing')) return at; // the ad's own
				const length = p.getDuration(), position = p.getCurrentTime();
				return length > 0 && position >= 0 ? { position: position, length: length } : at;
			}
			const t = f.told;
			if (t && isFinite(t.length) && Math.abs(t.length - at.length) > 2) {
				const gone = el && !el.paused ? (Date.now() - t.at) / 1000 * t.rate : 0;
				return { position: Math.min(t.length, t.position + gone), length: t.length };
			}
			return at;
		};
		// Repeat and shuffle. YouTube Music's shuffle is a one-off: it mixes the queue up, nothing stays on.
		const q = s => document.querySelector(s);
		const said = b => ((b && (b.getAttribute('aria-label') || b.getAttribute('title'))) || '').toLowerCase();
		const sites = {
			ytm: {
				repeat: () => q('ytmusic-player-bar .repeat'),
				shuffler: () => q('ytmusic-player-bar .shuffle'),
				loop() {
					const bar = q('ytmusic-player-bar');
					const m = String(bar.getAttribute('repeat-mode') || bar.getAttribute('repeat-mode_') || bar.repeatMode_ || '').toUpperCase();
					if (m) return m === 'ONE' ? 'Track' : m === 'ALL' ? 'Playlist' : 'None';
					const t = said(this.repeat());
					return /one/.test(t) ? 'Track' : /all/.test(t) ? 'Playlist' : 'None';
				},
				shuffled: () => false
			},
			spotify: {
				repeat: () => q('[data-testid="control-button-repeat"]'),
				shuffler: () => q('[data-testid="control-button-shuffle"]'),
				loop() {
					const c = (this.repeat().getAttribute('aria-checked') || '').toLowerCase();
					return c === 'mixed' ? 'Track' : c === 'true' ? 'Playlist' : 'None';
				},
				shuffled() { const b = this.shuffler(); return !!b && b.getAttribute('aria-checked') === 'true'; }
			}
		};
		f.site = () => { for (const k in sites) if (sites[k].repeat()) return sites[k]; return null; };
		f.loop = () => { const s = f.site(), el = f.pick(); return s ? s.loop() : el && el.loop ? 'Track' : 'None'; };
		f.shuffled = () => { const s = f.site(); return s ? s.shuffled() : false; };
		f.setLoop = want => {
			const s = f.site();
			if (s) { for (let i = 0; i < 3 && s.loop() !== want; i++) s.repeat().click(); return; }
			const el = f.pick();
			if (el) el.loop = want !== 'None'; // one song over and over; there is no list to repeat
		};
		// What the desktop asked for, put back whenever the page changes it by itself. A change made on
		// the page by hand (its own volume slider, its repeat button) is taken as the new one instead.
		f.want = { volume: null, loop: null };
		// Only the page's own volume and repeat controls count: a song picked on the page by hand
		// still has its volume put back.
		let touched = 0, repeatTouched = 0;
		const named = (n, re) => !!(n && n.getAttribute) && re.test([n.id, n.getAttribute('aria-label'), n.getAttribute('title'),
			n.getAttribute('data-testid'), typeof n.className === 'string' ? n.className : ''].join(' ').toLowerCase());
		const touch = e => {
			if (!e.isTrusted || (e.type === 'pointermove' && !e.buttons)) return;
			const path = e.composedPath ? e.composedPath() : [e.target];
			if (path.some(n => n instanceof HTMLMediaElement || named(n, /volume|mute/))) touched = Date.now();
			if (e.type === 'pointerdown' && path.some(n => named(n, /repeat/))) repeatTouched = Date.now();
		};
		for (const t of ['pointerdown', 'pointermove', 'pointerup', 'wheel']) document.addEventListener(t, touch, true);
		document.addEventListener('keydown', e => { if (e.isTrusted && /^(ArrowUp|ArrowDown|[-+=mM])$/.test(e.key)) touched = Date.now(); }, true);
		const byHand = at => Date.now() - at < 1500;
		// the desktop's volume isn't fought over with the page any more (it sits on top: f.desk), so
		// all that's left is a new element getting it
		f.fixVolume = el => f.own(el);
		for (const t of ['volumechange', 'loadedmetadata', 'play', 'playing'])
			document.addEventListener(t, e => f.fixVolume(e.target), true);
		let loopTries = 0, loopAt = 0;
		f.hold = () => {
			const w = f.want.loop;
			if (w === null) return;
			const now = f.loop();
			if (now === w) { loopTries = 0; return; }
			if (byHand(repeatTouched)) { f.want.loop = now; return; }
			if (Date.now() - loopAt < 2500 || loopTries >= 3) return; // a few tries, then it is left as the page has it
			loopAt = Date.now();
			loopTries++;
			f.setLoop(w);
		};
		f.wantLoop = mode => {
			f.want.loop = f.site() || mode === 'None' ? mode : 'Track'; // a lone song can only repeat itself
			loopTries = 0;
			f.setLoop(f.want.loop);
		};
		f.setShuffle = on => {
			const s = f.site(), b = s && s.shuffler();
			if (!b) return;
			if (s === sites.ytm) { if (on) b.click(); return; }
			for (let i = 0; i < 3 && s.shuffled() !== on; i++) b.click();
		};
		f.state = () => {
			if (f.inCall()) return { call: true };
			const el = f.pick(), m = ms && ms.metadata;
			try { f.hold(); if (el) f.fixVolume(el); } catch (e) {}
			if (!el && !(m && m.title)) return null;
			const playing = (el ? !el.paused && !el.ended : false) || !!(ms && ms.playbackState === 'playing');
			const art = m && m.artwork && m.artwork.length ? m.artwork[m.artwork.length - 1].src : '';
			let place = { position: el ? el.currentTime : 0, length: el && isFinite(el.duration) ? el.duration : 0 };
			try { place = f.place(el); } catch (e) {}
			const len = place.length;
			return { playing: playing, title: m ? m.title : '', artist: m ? m.artist : '', album: m ? m.album : '', art: art,
				length: len, position: place.position, canNext: !!f.actions.nexttrack,
				canPrev: !!f.actions.previoustrack || !!el, canSeek: (!!el && len > 0) || !!f.actions.seekto,
				volume: f.desk, loop: (() => { try { return f.loop(); } catch (e) { return 'None'; } })(),
				shuffle: (() => { try { return f.shuffled(); } catch (e) { return false; } })(),
				want: { volume: f.want.volume, loop: f.want.loop } };
		};
		// as a browser does: the page's own button if it has one, else the media itself
		f.cmd = (what, arg) => {
			const el = f.pick();
			const call = (name, extra) => {
				const fn = f.actions[name];
				if (!fn) return false;
				try { fn(Object.assign({ action: name }, extra || {})); } catch (e) {}
				return true;
			};
			if (what === 'playpause') what = (el ? el.paused : !(ms && ms.playbackState === 'playing')) ? 'play' : 'pause';
			if (what === 'play') { if (!call('play') && el) el.play(); }
			else if (what === 'pause') { if (!call('pause') && el) el.pause(); }
			else if (what === 'next') call('nexttrack');
			else if (what === 'previous') { if (!call('previoustrack') && el) el.currentTime = 0; }
			else if (what === 'volume') {
				f.want.volume = Math.max(0, Math.min(1, arg));
				f.desk = f.want.volume;
				f.apply();
			}
			else if (what === 'seek') { if (!call('seekto', { seekTime: arg, fastSeek: false }) && el) el.currentTime = arg; }
			else if (what === 'loop') f.wantLoop(['None', 'Track', 'Playlist'][arg] || 'None');
			else if (what === 'shuffle') f.setShuffle(!!arg);
		};
	})()`

	// ---- The pages to ask ----
	// key → { view, tab (its id) or "" for the music panel; app: a web app's window (WebApp.qml) }
	function pages(): var {
		const found = {};
		for (const id in window.views) if (window.views[id]) found["t:" + id] = { view: window.views[id], tab: id };
		for (const w of window.webWindows) found["a:" + w.key] = { view: w.view, tab: "", app: w };
		const sites = music.views ?? [];
		for (let i = 0; i < sites.length; i++) found["m:" + i] = { view: sites[i], tab: "" };
		const own = host ? host.siteViews() : {};
		for (const s in own) found["h:" + s] = { view: own[s], tab: "", site: s };
		return found;
	}
	property var heard: ({})     // pages that have made a sound: asked until they have no media
	property var startedAt: ({}) // when each started playing, to follow the newest
	// player (its name on the bus) → the page it shows, and that page's last state
	property var current: ({})
	property var last: ({})
	readonly property int pausedTabs: 4 // tabs with something paused, listed at most: the latest

	// The player a page belongs to: Flare's music, or its own (a tab; the page sent to awl's side panel)
	function isMusic(key: string): bool { return !key.startsWith("t:") && !key.startsWith("a:") && key !== "h:side"; }
	function playerOf(key: string): string { return isMusic(key) ? "music" : key === "h:side" ? "side" : (key.startsWith("a:") ? "app_" : "tab_") + key.slice(2).replace(/[^A-Za-z0-9]/g, "_"); }

	Timer {
		interval: 1000
		repeat: true
		running: true
		onTriggered: root.poll()
	}
	property int asking: 0
	property int round: 0
	property real askedAt: 0
	property var answers: ({})
	function poll(): void {
		if (asking > 0 && Date.now() - askedAt < 3000) return; // a page that never answers is given up on
		asking = 0;
		const all = pages();
		for (const key in all) if (all[key].view.recentlyAudible) heard[key] = true;
		const keys = Object.keys(heard).filter(k => all[k] && all[k].view.lifecycleState !== WebEngineView.LifecycleState.Frozen
			&& all[k].view.lifecycleState !== WebEngineView.LifecycleState.Discarded);
		for (const k in heard) if (!all[k]) delete heard[k]; // closed
		if (keys.length === 0) return choose(all, {});
		answers = {};
		asking = keys.length;
		askedAt = Date.now();
		const n = ++round;
		for (const k of keys) {
			const key = k;
			all[key].view.runJavaScript("window.__flare ? window.__flare.state() : null", r => {
				if (n !== root.round) return; // from a round given up on
				root.answers[key] = r;
				if (--root.asking === 0) root.choose(root.pages(), root.answers);
			});
		}
	}
	// Each player shows the newest of its pages that plays, else the one it showed before if that still
	// has something
	function choose(all: var, got: var): void {
		const now = Date.now();
		for (const k in got) {
			if (!got[k]) { delete heard[k]; continue; }
			if (got[k].call) continue;
			if (got[k].playing && !playingNow[k]) startedAt[k] = now; // just started
		}
		playingNow = {};
		for (const k in got) if (got[k] && got[k].playing) playingNow[k] = true;
		// A video playing in a tab, or a call, lowers Flare's own music (the music panel, awl's built-in
		// music) to a quarter until it stops; both come from Flare, so the desktop can't tell them apart (Duck.qml)
		const tabPlays = Object.keys(got).some(k => !isMusic(k) && got[k] && (got[k].call || got[k].playing));
		for (const k in all) {
			if (!isMusic(k)) continue;
			const g = tabPlays && playingNow[k] ? root.musicUnderVideo : 1;
			if (g !== 1 || (gains[k] ?? 1) !== 1) {
				all[k].view.runJavaScript(`window.__flare && window.__flare.setGain && window.__flare.setGain(${g})`);
				gains[k] = g;
			}
		}
		// the pages of each player
		const of = {};
		for (const k in all) {
			const p = playerOf(k);
			if (!of[p]) of[p] = [];
			of[p].push(k);
		}
		const has = k => !!got[k] && !got[k].call;
		const picks = {};
		for (const p in of) {
			const was = current[p] ?? "";
			const playing = of[p].filter(k => playingNow[k]).sort((a, b) => (startedAt[b] ?? 0) - (startedAt[a] ?? 0));
			const pick = playing[0] // else the one from before (one not asked, being frozen, is as it was), else any
				|| (has(was) || was && all[was] && !(was in got) && last[p] ? was : of[p].find(has));
			if (pick) picks[p] = pick;
		}
		// not a long list of tabs paused long ago
		const paused = Object.keys(picks).filter(p => p !== "music" && !playingNow[picks[p]]).sort((a, b) => (startedAt[picks[b]] ?? 0) - (startedAt[picks[a]] ?? 0));
		for (const p of paused.slice(pausedTabs)) delete picks[p];
		for (const p in current) if (!picks[p]) { delete last[p]; Native.mediaState(p, "", { has: false }); }
		current = picks;
		for (const p in picks) {
			const pick = picks[p], page = all[pick], r = got[pick] ?? last[p];
			const url = page.view.url.toString();
			const host = url.replace(/^\w+:\/\/(www\.)?/, "").split("/")[0];
			last[p] = Object.assign({}, r);
			if (r.want) remember(page, host, r.want);
			Native.mediaState(p, p === "music" ? "Flare Music" : page.app ? page.app.app.name : "Flare", {
				entry: page.app ? page.app.app.id : "", has: true, playing: r.playing, title: r.title || page.view.title || host, artist: r.artist || host,
				album: r.album, art: r.art, url: url, length: r.length, position: r.position,
				canNext: r.canNext, canPrev: r.canPrev, canSeek: r.canSeek, volume: r.volume ?? 1,
				loop: r.loop ?? "None", shuffle: r.shuffle ?? false
			});
		}
	}
	property var playingNow: ({})
	property var gains: ({})                      // the music pages lowered, and how far
	readonly property real musicUnderVideo: 0.25

	// The desktop's volume and repeat for each site, put back on a page that has (re)loaded without
	// them. The volume is saved; the repeat lasts while Flare is open.
	property var loops: ({})
	function remember(page: var, host: string, want: var): void {
		const kept = Fl.s("kept") ?? {};
		if (want.volume === null && kept[host] !== undefined) send(page, "volume", kept[host]);
		else if (want.volume !== null && Math.abs((kept[host] ?? -1) - want.volume) > 0.004)
			Fl.set("kept", Object.assign({}, kept, { [host]: Math.round(want.volume * 1000) / 1000 }));
		if (want.loop === null && (loops[host] ?? "None") !== "None") send(page, "loop", ["None", "Track", "Playlist"].indexOf(loops[host]));
		else if (want.loop !== null) loops[host] = want.loop;
	}
	function send(page: var, what: string, arg: real): void {
		page.view.runJavaScript(`window.__flare && window.__flare.cmd(${JSON.stringify(what)}, ${Number(arg) || 0})`);
	}

	// ---- What the desktop asks ----
	Connections {
		target: Native
		function onMediaCommand(player, what, arg) {
			const page = root.pages()[root.current[player] ?? ""], last = root.last[player];
			if (!page) return;
			if (what === "raise") {
				if (page.site) { root.host.raised(page.site); return; }
				if (page.app) { page.app.comeForward(); return; }
				root.window.visible = true;
				root.window.raise();
				root.window.requestActivate();
				if (page.tab) Fl.activate(page.tab);
				else if (!Fl.s("music")) Fl.set("music", true);
				return;
			}
			root.send(page, what, arg);
			if (what === "volume" && last) last.volume = Number(arg); // so the next report doesn't undo it
			if (what === "loop" && last) last.loop = ["None", "Track", "Playlist"][Number(arg)] ?? "None";
			if (what === "shuffle" && last) last.shuffle = Number(arg) === 1;
			soon.restart();
		}
	}
	Timer { id: soon; interval: 200; onTriggered: root.poll() }
}
