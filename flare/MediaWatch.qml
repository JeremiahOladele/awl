import QtQuick
import QtWebEngine
import Flare.Native

// What Flare plays, for the desktop: the tab (or the music panel's site, or awl's built-in music) playing music or a video is
// told to Native, which shows Flare as a media player on the session bus (MPRIS) while there is one;
// play, pause, skip and seek asked from there are done in that page.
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
		const play = HTMLMediaElement.prototype.play;
		HTMLMediaElement.prototype.play = function () { f.last = this; seen.add(this); f.own(this); return play.apply(this, arguments); };
		document.addEventListener('play', e => { f.last = e.target; seen.add(e.target); f.own(e.target); }, true);
		// the one that plays: a playing one (the longest), else the one that played last
		f.pick = () => {
			const all = [...document.querySelectorAll('video, audio')];
			if (f.last && !all.includes(f.last)) all.push(f.last);
			const live = all.filter(e => !e.paused && !e.ended).sort((a, b) => (b.duration || 0) - (a.duration || 0));
			return live[0] || (f.last && f.last.currentTime > 0 ? f.last : null);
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
			const el = f.pick(), m = ms && ms.metadata;
			try { f.hold(); if (el) f.fixVolume(el); } catch (e) {}
			if (!el && !(m && m.title)) return null;
			const playing = (el ? !el.paused && !el.ended : false) || !!(ms && ms.playbackState === 'playing');
			const art = m && m.artwork && m.artwork.length ? m.artwork[m.artwork.length - 1].src : '';
			const len = el && isFinite(el.duration) ? el.duration : 0;
			return { playing: playing, title: m ? m.title : '', artist: m ? m.artist : '', album: m ? m.album : '', art: art,
				length: len, position: el ? el.currentTime : 0, canNext: !!f.actions.nexttrack,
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
	// key → { view, tab (its id) or "" for the music panel }
	function pages(): var {
		const found = {};
		for (const id in window.views) if (window.views[id]) found["t:" + id] = { view: window.views[id], tab: id };
		const sites = music.views ?? [];
		for (let i = 0; i < sites.length; i++) found["m:" + i] = { view: sites[i], tab: "" };
		const own = host ? host.siteViews() : {};
		for (const s in own) found["h:" + s] = { view: own[s], tab: "", site: s };
		return found;
	}
	property var heard: ({})     // pages that have made a sound: asked until they have no media
	property var startedAt: ({}) // when each started playing, to follow the newest
	property string current: ""  // the page the desktop is shown
	property var last: null      // its last state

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
	// The newest that plays, else the one shown before if it still has something
	function choose(all: var, got: var): void {
		const now = Date.now();
		for (const k in got) {
			if (!got[k]) { delete heard[k]; continue; }
			if (got[k].playing && !playingNow[k]) startedAt[k] = now; // just started
		}
		playingNow = {};
		for (const k in got) if (got[k] && got[k].playing) playingNow[k] = true;
		// A video playing in a tab lowers Flare's own music (the music panel, awl's built-in music) to a
		// quarter until it stops; both come from Flare, so the desktop can't tell them apart (Duck.qml)
		const tabPlays = Object.keys(playingNow).some(k => k.startsWith("t:"));
		for (const k in all) {
			if (k.startsWith("t:")) continue;
			const g = tabPlays && playingNow[k] ? root.musicUnderVideo : 1;
			if (g !== 1 || (gains[k] ?? 1) !== 1) {
				all[k].view.runJavaScript(`window.__flare && window.__flare.setGain && window.__flare.setGain(${g})`);
				gains[k] = g;
			}
		}
		const playing = Object.keys(got).filter(k => got[k] && got[k].playing).sort((a, b) => (startedAt[b] ?? 0) - (startedAt[a] ?? 0));
		let pick = playing[0] ?? (got[current] ? current : "");
		if (!pick && current && all[current] && !(current in got) && last) pick = current; // frozen: as it was
		current = pick;
		if (!pick) { last = null; Native.mediaState({ has: false }); return; }
		const r = got[pick] ?? last;
		const page = all[pick];
		const url = page ? page.view.url.toString() : "";
		const host = url.replace(/^\w+:\/\/(www\.)?/, "").split("/")[0];
		last = Object.assign({}, r, { key: pick });
		if (page && r.want) remember(page, host, r.want);
		Native.mediaState({
			has: true, playing: r.playing, title: r.title || (page ? page.view.title : "") || host, artist: r.artist || host,
			album: r.album, art: r.art, url: url, length: r.length, position: r.position,
			canNext: r.canNext, canPrev: r.canPrev, canSeek: r.canSeek, volume: r.volume ?? 1,
			loop: r.loop ?? "None", shuffle: r.shuffle ?? false
		});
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
		function onMediaCommand(what, arg) {
			const page = root.pages()[root.current];
			if (!page) return;
			if (what === "raise") {
				if (page.site) { root.host.raised(page.site); return; }
				root.window.visible = true;
				root.window.raise();
				root.window.requestActivate();
				if (page.tab) Fl.activate(page.tab);
				else if (!Fl.s("music")) Fl.set("music", true);
				return;
			}
			root.send(page, what, arg);
			if (what === "volume" && root.last) root.last.volume = Number(arg); // so the next report doesn't undo it
			if (what === "loop" && root.last) root.last.loop = ["None", "Track", "Playlist"][Number(arg)] ?? "None";
			if (what === "shuffle" && root.last) root.last.shuffle = Number(arg) === 1;
			soon.restart();
		}
	}
	Timer { id: soon; interval: 200; onTriggered: root.poll() }
}
