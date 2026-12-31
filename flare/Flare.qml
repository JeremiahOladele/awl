import QtQuick
import QtQuick.Window
import QtQuick.Controls.Basic
import QtQuick.Dialogs
import QtWebEngine
import Flare.Native

// Flare, awl's browser. The window: a slim title row; under it the side panel (workspaces, tabs, and
// Flare's tools along its foot) and the page, each a rounded card. The page's card has the address
// bar on top, with the ad blocker and force dark for the site you're on inside it; the music panel
// lies over the page when it's open.
// State lives in Fl.qml; the side panel in Sidebar.qml.
Window {
	id: win
	width: 1440
	height: 900
	// small enough for a quarter of the screen (awl's split screen): narrow, it slims itself (`narrow`)
	minimumWidth: 380
	minimumHeight: 260
	readonly property bool narrow: width < 860
	// Started by awl for its music alone (flare --music): hidden until a page is asked for
	visible: !Native.background
	color: Fl.bg
	title: (curTab && curTab.kind === "web" ? (curTab.title || Fl.host(curTab.url)) : curTab && Fl.pageTitles[curTab.kind] ? Fl.pageTitles[curTab.kind] : "New tab") + " — Flare"

	property bool full: false                 // a page asked for fullscreen (video)
	property var views: ({})                  // tab id → its page, made the first time the tab is shown
	property var curView: null
	readonly property alias pageBars: bars
	readonly property var curTab: Fl.view(Fl.ws().active)
	readonly property string curUrl: curView ? curView.url.toString() : ""
	property var live: ({})                   // download id → live request
	property int dlTick: 0
	property int adRev: 0
	readonly property real k: Fl.s("uiScale")  // Ctrl+plus / Ctrl+minus: the size of everything
	property var logins: []                   // saved logins: sites and user names (passwords stay in the keyring)
	property var lastUser: ({})               // the user name typed on a site's first sign-in step
	readonly property string tok: "__flare" + Math.random().toString(36).slice(2) + "__"
	function refreshLogins(): void { Native.listLogins(); }
	function same(a: string, b: string): bool { return a.replace(/^www\./, "") === b.replace(/^www\./, ""); }
	function loginsFor(host: string): var { return logins.filter(l => same(l.host, host)); }

	// ---------------------------------------------------------------- the profile: cookies, cache, downloads
	WebEngineProfilePrototype {
		id: proto
		storageName: "flare"
		httpCacheType: WebEngineProfile.DiskHttpCache
		persistentCookiesPolicy: WebEngineProfile.AllowPersistentCookies
		persistentPermissionsPolicy: WebEngineProfile.PersistentPermissionsPolicy.StoreOnDisk
	}
	property var profile: null
	Connections {
		target: win.profile
		// Saved on their own into the folder in Settings, or (auto-save off) asked where: Qt can't keep
		// a download waiting, so it comes into a holding folder while awl's picker is open, and moves
		// to the place picked once both are done (askWhere, moveDone). Closing the picker stops it.
		function onDownloadRequested(d) {
			const ask = !Fl.s("autoSave") && Fl.canPick();
			const wanted = d.suggestedFileName || d.downloadFileName;
			d.downloadDirectory = ask ? win.holding : Fl.saveFolder();
			d.accept();
			win.dropEmptyTab(d);
			const id = "d" + Date.now() + "-" + d.id;
			const l = Object.assign({}, win.live); l[id] = d; win.live = l;
			Fl.st.downloads.push({ id: id, name: d.downloadFileName, dir: d.downloadDirectory, url: d.url.toString(), size: d.totalBytes, state: "going", time: Date.now(), ask: ask, dest: "" });
			Fl.changed();
			if (ask) win.askWhere(id, wanted);
			d.receivedBytesChanged.connect(() => win.dlTick++);
			d.isPausedChanged.connect(() => win.dlTick++);
			d.isFinishedChanged.connect(() => {
				const e = Fl.st.downloads.find(x => x.id === id);
				if (e) {
					e.state = d.state === WebEngineDownloadRequest.DownloadCompleted ? "done" : d.state === WebEngineDownloadRequest.DownloadCancelled ? "cancelled" : "failed";
					e.size = d.receivedBytes;
					e.name = d.downloadFileName;
				}
				Fl.changed();
				win.dlTick++;
				if (e && e.ask) { if (e.state === "done" && e.dest) win.moveDone(e); else if (e.state !== "done") win.dropHeld(e); return; }
				if (e && e.state === "done") win.say("Downloaded " + e.name, "Show", () => Fl.openDownloads());
				else if (e && e.state === "failed") win.say("Couldn't download " + e.name, "", null);
			});
			if (!ask) win.say("Downloading " + d.downloadFileName, "Show", () => Fl.openDownloads());
		}
	}
	readonly property string holding: Native.home + "/.cache/flare/incoming" // made at start
	property var asks: ({}) // download id → the picker's answer file
	function askWhere(id: string, name: string): void {
		const out = Native.env("XDG_RUNTIME_DIR") + "/flare-pick-" + id + ".json";
		const req = { mode: "save", title: "Save " + name + " where?", accept: "Save", app: "Flare", name: name,
			folder: Fl.saveFolder(), out: out, filters: [], multiple: false };
		Native.run(["env", "AWL_PICK=" + JSON.stringify(req)].concat(Fl.picker()));
		const a = Object.assign({}, asks); a[id] = { out: out, since: Date.now() }; asks = a;
		askPoll.start();
	}
	Timer {
		id: askPoll
		interval: 400
		repeat: true
		onTriggered: {
			const left = {};
			for (const id in win.asks) {
				const q = win.asks[id];
				const e = Fl.st.downloads.find(x => x.id === id);
				if (!e) continue;
				if (!Native.exists(q.out)) {
					if (Date.now() - q.since < 1800000) left[id] = q; // the picker was closed some other way: given up after 30 minutes
					continue;
				}
				let a = null;
				try { a = JSON.parse(Native.read(q.out)); } catch (err) { left[id] = q; continue; } // still being written
				Native.run(["rm", "-f", "--", q.out]);
				if (a && a.response === 0 && a.paths && a.paths.length) {
					e.dest = a.paths[0];
					Fl.changed();
					win.dlTick++;
					if (e.state === "done") win.moveDone(e);
					else if (e.state === "going") win.say("Saving " + e.dest.split("/").pop() + " when it's done", "Show", () => Fl.openDownloads());
				} else { // the picker closed without a place: the download stops
					const d = win.live[id];
					if (d && !d.isFinished) d.cancel();
					else win.dropHeld(e);
					e.state = "cancelled";
					Fl.changed();
					win.dlTick++;
				}
			}
			win.asks = left;
			if (Object.keys(left).length === 0) stop();
		}
	}
	// a download that was asked where: to the place picked (the picker already asked about replacing)
	function moveDone(e: var): void {
		const from = e.dir + "/" + e.name;
		Native.run(["mv", "-f", "--", from, e.dest]);
		e.dir = e.dest.slice(0, e.dest.lastIndexOf("/"));
		e.name = e.dest.split("/").pop();
		e.ask = false;
		Fl.changed();
		win.dlTick++;
		win.say("Saved " + e.name, "Show", () => Fl.openDownloads());
	}
	// stopped or failed while asking, or the picker closed after it finished: its file in the holding folder goes
	function dropHeld(e: var): void {
		if (e.dir === win.holding && e.name) Native.run(["rm", "-f", "--", e.dir + "/" + e.name]);
		e.ask = false;
	}

	// Cosmetic part of the ad blocker: hides the boxes ads leave behind, before the page is shown.
	readonly property string hideAds: `(() => {
		const allow = %1;
		if (allow.includes(location.hostname.replace(/^www\\./, ''))) return;
		const s = document.createElement('style');
		s.textContent = 'ins.adsbygoogle,.adsbygoogle,[id^="google_ads_iframe"],[id^="div-gpt-ad"],div[data-ad-slot],div[data-ad-unit],'
			+ 'iframe[src*="doubleclick.net"],iframe[src*="googlesyndication"],.ad-banner,.ad-slot,.ad-wrapper,.ad-container,'
			+ '.advert,.advertisement,[aria-label="Advertisement"],[aria-label="advertisement"],[id^="taboola-"],.taboola,'
			+ '.trc_related_container,.OUTBRAIN,[data-widget-id^="taboola"],[data-google-query-id]{display:none!important}';
		(document.head || document.documentElement).appendChild(s);
	})()`
	// Saved passwords: notices sign-ins (to offer saving) and login fields getting focus (to offer
	// filling). It runs apart from the page's own scripts, and talks to Flare with a secret mark.
	readonly property string pwScript: `(() => {
		if (window.__flarePw) return;
		window.__flarePw = true;
		const T = '%1';
		const say = (kind, d) => console.debug(T + JSON.stringify(Object.assign({ kind, host: location.hostname, top: window === window.top }, d || {})));
		const seen = el => { const r = el.getBoundingClientRect(); return r.width > 0 && r.height > 0 && getComputedStyle(el).visibility !== 'hidden'; };
		const texty = i => /^(text|email|tel)?$/i.test(i.type);
		const isUser = i => i instanceof HTMLInputElement && texty(i) && (i.type === 'email' || /username|email/i.test(i.autocomplete)
			|| /user|email|login|account|identifier|mail/i.test(i.name + ' ' + i.id + ' ' + (i.getAttribute('aria-label') || '') + ' ' + (i.placeholder || '')));
		const isPass = i => i instanceof HTMLInputElement && i.type === 'password' && !/new-password/i.test(i.autocomplete);
		const names = i => [i.name, i.id, i.getAttribute('aria-label'), i.placeholder, ...[...(i.labels || [])].map(l => l.textContent)].join(' ');
		// The boxes for a new password (signing up, changing or resetting one) in the form around el; none
		// when it's for signing in
		const newFields = el => {
			const root = scope(el);
			const all = [...root.querySelectorAll('input')].filter(i => seen(i) && !i.disabled && !i.readOnly
				&& (i.type === 'password' || /new-password/i.test(i.autocomplete)));
			const now = i => /current-password/i.test(i.autocomplete) || /current|existing|(^|[^a-z])old([^a-z]|$)|oldpass/i.test(names(i));
			const rest = all.filter(i => !now(i));
			if (rest.some(i => /new-password/i.test(i.autocomplete))) return rest;
			if (all.length >= 3 && rest.length === all.length) return rest.slice(1); // the first is the one you have
			if (rest.length >= 2 || rest.length === 1 && all.length === 2) return rest;
			if (rest.length !== 1) return [];
			if (/(^|[^a-z])new|create|choose|confirm|repeat/i.test(names(rest[0]))) return rest;
			if (/current-password/i.test(rest[0].autocomplete)) return [];
			const button = [...root.querySelectorAll('button, input[type=submit], [role=button]')].filter(seen).map(b => b.textContent + ' ' + (b.value || '')).join(' | ');
			const up = /sign[\\s_-]?up|regist|create[^|]{0,14}account|reset|(new|set|change)[^|]{0,8}password|join/i, on = /(log|sign)[\\s_-]?(in|on)|continue with password/i;
			if (on.test(button) && !up.test(button)) return [];
			return up.test(button) || up.test(location.pathname + ' ' + document.title) ? rest : [];
		};
		// The first of these passwords the site's own rules allow, or -1
		window.__flareFits = list => {
			const f = newFields(window.__flareLast || document.body);
			const i = f[0] || window.__flareLast;
			if (!i) return -1;
			const rules = i.getAttribute('passwordrules') || '';
			const most = Math.min(i.maxLength > 0 ? i.maxLength : 999, +(/max-?length:\\s*(\\d+)/i.exec(rules) || [0, 999])[1]);
			const least = Math.max(i.minLength > 0 ? i.minLength : 0, +(/min-?length:\\s*(\\d+)/i.exec(rules) || [0, 0])[1]);
			let shape = null;
			try { if (i.pattern) shape = new RegExp('^(?:' + i.pattern + ')$', 'v'); } catch (e) {}
			return list.findIndex(p => p.length <= most && p.length >= least && (!shape || shape.test(p)));
		};
		// Fills it into every box for the new password; gives back the user name beside them
		window.__flareUse = pass => {
			const last = window.__flareLast;
			if (!last || !last.isConnected) return null;
			const f = newFields(last), to = f.length ? f : [last];
			for (const i of to) {
				i.focus();
				Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(i, pass);
				i.dispatchEvent(new Event('input', { bubbles: true }));
				i.dispatchEvent(new Event('change', { bubbles: true }));
			}
			const u = userOf(to[0]);
			return { user: u ? u.value.trim() : '' };
		};
		// the user name for a new password: only a box that is one (not the last name, say)
		const userOf = pw => [...scope(pw).querySelectorAll('input')].find(i => isUser(i) && i.value.trim() && (seen(i) || /username/i.test(i.autocomplete))) || null;
		const scope = el => el.form || (el.closest && el.closest('form')) || document;
		const userFor = pw => {
			const before = [...scope(pw).querySelectorAll('input')].filter(i => i !== pw && seen(i) && texty(i) && (i.compareDocumentPosition(pw) & Node.DOCUMENT_POSITION_FOLLOWING));
			return before.find(isUser) || before.pop() || null;
		};
		let sent = '';
		const capture = root => {
			root = root || document;
			const any = [...root.querySelectorAll('input[type=password]')].find(p => p.value && seen(p));
			const fresh = any ? newFields(any).find(p => p.value) : null; // changing it: the new one, not the one you had
			const pw = fresh || any;
			if (pw) {
				const u = fresh ? userOf(pw) : userFor(pw), key = (u ? u.value : '') + '|' + pw.value;
				if (key !== sent) { sent = key; say('save', { user: u ? u.value.trim() : '', pass: pw.value, fresh: !!fresh }); }
				return;
			}
			const u = [...root.querySelectorAll('input')].find(i => isUser(i) && i.value && seen(i));
			if (u) say('user', { user: u.value.trim() });
		};
		document.addEventListener('submit', e => capture(e.target), true);
		document.addEventListener('click', e => {
			const b = e.isTrusted && e.target.closest && e.target.closest('button, input[type=submit], [role=button]');
			if (b) capture(b.form || b.closest('form') || document);
		}, true);
		document.addEventListener('keydown', e => { if (e.isTrusted && e.key === 'Enter' && e.target instanceof HTMLInputElement) capture(scope(e.target)); }, true);
		window.addEventListener('pagehide', () => capture(document), true);
		document.addEventListener('focusin', e => {
			const i = e.target;
			const fresh = i instanceof HTMLInputElement && (i.type === 'password' || /new-password/i.test(i.autocomplete)) && newFields(i).includes(i);
			if (!(fresh || isPass(i) || isUser(i))) return;
			window.__flareLast = i;
			const r = i.getBoundingClientRect();
			say('focus', { filled: !!i.value, field: fresh ? 'new' : isPass(i) ? 'pass' : 'user', x: r.left, y: r.top, w: r.width, h: r.height });
		}, true);
		document.addEventListener('focusout', () => say('blur'), true);
	})()`
	// Fills the login form around the field last focused.
	readonly property string fillScript: `((user, pass) => {
		const el = window.__flareLast;
		const root = el ? (el.form || el.closest('form') || document) : document;
		const set = (i, v) => {
			i.focus();
			Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(i, v);
			i.dispatchEvent(new Event('input', { bubbles: true }));
			i.dispatchEvent(new Event('change', { bubbles: true }));
		};
		const ins = [...root.querySelectorAll('input')].filter(i => i.getBoundingClientRect().width > 0);
		const texty = i => /^(text|email|tel)?$/i.test(i.type);
		const pw = ins.find(i => i.type === 'password');
		const u = pw ? ins.filter(i => i !== pw && texty(i) && (i.compareDocumentPosition(pw) & Node.DOCUMENT_POSITION_FOLLOWING)).pop() : ins.find(texty);
		if (u && user) set(u, user);
		if (pw && pass) set(pw, pass);
	})(%1, %2)`

	function updateScripts(): void {
		profile.userScripts.clear();
		const media = WebEngine.script();
		media.name = "flare-media";
		media.sourceCode = mediaWatch.script;
		media.injectionPoint = WebEngineScript.DocumentCreation;
		media.worldId = WebEngineScript.MainWorld;
		media.runsOnSubFrames = false;
		profile.userScripts.insert(media);
		const pw = WebEngine.script();
		pw.name = "flare-passwords";
		pw.sourceCode = pwScript.arg(tok);
		pw.injectionPoint = WebEngineScript.DocumentReady;
		pw.worldId = WebEngineScript.ApplicationWorld;
		pw.runsOnSubFrames = true;
		profile.userScripts.insert(pw);
		if (!Fl.s("ads")) return;
		const sc = WebEngine.script();
		sc.name = "flare-hide-ads";
		sc.sourceCode = hideAds.arg(JSON.stringify(Fl.s("allowAds")));
		sc.injectionPoint = WebEngineScript.DocumentReady;
		sc.worldId = WebEngineScript.ApplicationWorld;
		sc.runsOnSubFrames = true;
		profile.userScripts.insert(sc);
	}

	// ---------------------------------------------------------------- pages
	Component {
		id: viewComp
		WebEngineView {
			id: v
			property string tabId
			readonly property var bars: win.pageBars
			property var pendingPerm: null
			property int found: 0
			property int foundAt: 0
			property var pendingSave: null
			property var fillOffer: null
			property var picked: null // a suggested password in use here: { host, pass, user, ref, sent }
			property real pageZoom: 1
			// drawn at full size inside the scaled window, so pages stay sharp at any size
			width: parent ? parent.width * win.k : 0
			height: parent ? parent.height * win.k : 0
			scale: 1 / win.k
			transformOrigin: Item.TopLeft
			zoomFactor: win.k * pageZoom
			visible: false
			profile: win.profile
			settings.forceDarkMode: Fl.darkFor(v.url.toString())
			settings.fullScreenSupportEnabled: true
			settings.dnsPrefetchEnabled: !Fl.lowPower
			settings.playbackRequiresUserGesture: false
			settings.screenCaptureEnabled: true
			onTitleChanged: Fl.setInfo(tabId, "title", title)
			onUrlChanged: Fl.setInfo(tabId, "url", url.toString())
			onIconChanged: Fl.setInfo(tabId, "icon", icon.toString())
			onLoadingChanged: r => { if (r.status === WebEngineView.LoadStartedStatus) Native.resetBlocked(Fl.rawHost(r.url.toString())); }
			onNewWindowRequested: req => win.newWindow(req, v)
			onWindowCloseRequested: Fl.closeTab(tabId)
			onFullScreenRequested: req => {
				req.accept();
				win.full = req.toggleOn;
				win.visibility = req.toggleOn ? Window.FullScreen : Window.Windowed;
			}
			onPermissionRequested: p => { if (!win.sharing(p)) v.pendingPerm = p; }
			onDesktopMediaRequested: r => win.shareScreen(r)
			onFindTextFinished: r => { found = r.numberOfMatches; foundAt = r.activeMatch; }
			onJavaScriptConsoleMessage: (level, message) => win.pageMessage(v, message)
			onRenderProcessTerminated: (status, code) => {
				if (status !== WebEngineView.NormalTerminationStatus && v === win.curView) win.say("This page stopped working", "Reload", () => v.reload());
			}
		}
	}

	// Pop-ups a page opens for signing in and the like get a small window of their own.
	Component {
		id: popupComp
		Window {
			id: pw
			property alias view: pv
			property var over: win // the window it was opened from: Flare's, or a web app's
			transientParent: over
			width: 520; height: 680
			visible: false // showAs
			color: Fl.bg
			title: pv.title
			WebEngineView {
				id: pv
				anchors.fill: parent
				profile: win.profile
				settings.screenCaptureEnabled: true
				onPermissionRequested: p => win.sharing(p)
				onDesktopMediaRequested: r => win.shareScreen(r)
				onWindowCloseRequested: pw.destroy()
				onNewWindowRequested: req => win.newWindow(req, null)
			}
			onClosing: pw.destroy()
		}
	}

	// A page wants to share the screen (a call). What to share is picked in awl's own picker, which the
	// desktop opens once the page gets this far (SharePicker.qml): it lists the screens and windows, and
	// closing it shares nothing. So Flare only passes the ask on. The web engine's one "screen" here
	// stands for whatever is picked there.
	function shareScreen(r: var): void {
		const screens = r.screensModel;
		if (screens && screens.rowCount() > 0) r.selectScreen(screens.index(0, 0));
		else { r.cancel(); say("The screen can't be shared right now", "", null); }
	}
	// and it isn't asked about twice: that picker is the asking
	function sharing(p: var): bool {
		const P = WebEnginePermission.PermissionType;
		if (p.permissionType !== P.DesktopVideoCapture && p.permissionType !== P.DesktopAudioVideoCapture) return false;
		p.grant();
		return true;
	}

	// a page drawn anew, its window back in sight (main.cpp watchSight)
	function redraw(v: var): void {
		if (!v || !v.visible) return;
		const typing = v.activeFocus; // the keys stay with the page
		v.visible = false;
		Qt.callLater(() => { v.visible = true; if (typing) v.forceActiveFocus(); });
	}
	Connections {
		target: Native
		function onReappeared(window) { if (window === win) { win.redraw(win.curView); Qt.callLater(win.sync); } }
	}
	function pageMessage(v: var, message: string): void {
		if (!message.startsWith(tok)) return;
		try { pwMessage(v, JSON.parse(message.slice(tok.length))); } catch (e) {}
	}
	function pwMessage(v: var, m: var): void {
		const h = m.host;
		if (m.kind === "user") {
			const l = Object.assign({}, lastUser); l[h] = { user: m.user, t: Date.now() }; lastUser = l;
		} else if (m.kind === "save") {
			const mine = v.picked;
			if (mine && m.pass === mine.pass && same(h, mine.host)) { // the one suggested, sent: kept without asking
				const who = m.user || recentUser(h) || mine.user;
				if (!mine.sent || who !== mine.user) { v.picked = Object.assign({}, mine, { user: who, sent: true }); keepNew(v.picked, mine); }
				return;
			}
			if (!m.pass || Fl.s("neverSave").includes(h.replace(/^www\./, ""))) return;
			const recent = recentUser(h);
			const only = m.fresh && loginsFor(h).length === 1 ? loginsFor(h)[0].user : ""; // a new one, for the login you have
			const user = m.user || recent || only;
			const have = loginsFor(h).find(l => l.user === user);
			const offer = { host: h.replace(/^www\./, ""), user: user, pass: m.pass, update: !!have };
			if (!have) { v.pendingSave = offer; return; }
			Native.password(have.host, user, Fl.ask((ok, pw) => { if (!ok || pw !== m.pass) v.pendingSave = offer; }));
		} else if (m.kind === "focus") {
			const fresh = m.field === "new";
			if (fresh && m.filled) return; // one is in there already
			v.fillOffer = m.top && (fresh || loginsFor(h).length) ? { host: h, x: m.x, y: m.y, w: m.w, h: m.h, pass: m.field !== "user", fresh: fresh, password: "" } : null;
			v.bars.fieldFocused();
			if (fresh && v.fillOffer) suggest(v);
		} else if (m.kind === "blur") v.bars.fieldLeft();
	}
	function recentUser(h: string): string { return lastUser[h] && Date.now() - lastUser[h].t < 600000 ? lastUser[h].user : ""; }

	// ---- New passwords: a site wants one (signing up, or a new one for one forgotten), so a strong one
	// is suggested under the box (PageBars.qml). Picked, it's kept at once: in awl's vault, locked or not
	// (scripts/keeper.py drop), and in Flare, to fill in next time.
	function suggest(v: var): void {
		const o = v.fillOffer;
		if (!o) return;
		const list = Native.newPasswords();
		v.runJavaScript(`window.__flareFits ? window.__flareFits(${JSON.stringify(list)}) : -1`, WebEngineScript.ApplicationWorld, i => {
			const now = v.fillOffer;
			if (now && now.x === o.x && now.y === o.y && i >= 0) v.fillOffer = Object.assign({}, now, { fresh: true, password: list[i] });
		});
	}
	function useNew(v: var): void {
		const o = v.fillOffer;
		if (!o || !o.password) return;
		const h = o.host.replace(/^www\./, ""), logins = loginsFor(o.host);
		const p = { host: h, pass: o.password, user: "", ref: Native.newPasswords()[2], sent: false };
		v.picked = p; // before it's filled in: the page tells of that
		v.fillOffer = null;
		v.runJavaScript(`window.__flareUse ? window.__flareUse(${JSON.stringify(o.password)}) : null`, WebEngineScript.ApplicationWorld, r => {
			if (!r) { v.picked = null; win.say("Couldn't fill it in: the page changed. Try again.", "", null); return; }
			if (v.picked !== p) return;
			v.picked = Object.assign({}, p, { user: r.user || recentUser(o.host) || (logins.length === 1 ? logins[0].user : "") });
			keepNew(v.picked, null);
		});
	}
	// Told when it's picked, and again when the form is sent, by when the user name is known. A login that
	// has a password already gets the new one in Flare only then: the site may never have taken it.
	function keepNew(p: var, was: var): void {
		const have = loginsFor(p.host).some(l => l.user === p.user);
		if (p.sent || !have) {
			Native.saveLogin(p.host, p.user, p.pass, Fl.ask(ok => {
				if (!ok) win.say("Flare couldn't save it: the keyring isn't answering", "", null);
				else if (was && was.kept && was.user !== p.user) Native.removeLogin(p.host, was.user);
			}));
			p.kept = !have || !!(was && was.kept && was.user === p.user);
		}
		putInVault({ site: p.host, name: p.host, user: p.user, secret: p.pass, ref: p.ref }, state => {
			const what = "Password saved" + (p.user ? " for " + p.user : "");
			if (state === "kept") {
				vaultHas(p.ref);
				win.say(what + " in your vault", "Open vault", () => openVault());
			} else {
				Fl.st.toVault = Fl.st.toVault.filter(x => x.ref !== p.ref).concat([{ host: p.host, user: p.user, ref: p.ref }]).slice(-50);
				Fl.changed();
				if (state === "none") win.say(what + " in Flare. Make a vault and it goes there too", "Make one", () => openVault());
				else win.say(what + " in Flare. It goes into your vault when you next unlock it", "Open vault", () => openVault());
			}
		});
	}
	readonly property string vaultDir: Native.env("AWL_KEEPER_DIR") || (Native.env("XDG_DATA_HOME") || Native.home + "/.local/share") + "/awl/keeper"
	function openVault(): void { Native.run(["qs", "-c", "awl", "ipc", "call", "pocket", "vault"]); }
	// then(state): "kept", "none" (there's no vault) or "later" (it isn't ready for it)
	function putInVault(login: var, then: var): void {
		if (!Native.exists(vaultDir + "/vault.gpg")) { then("none"); return; }
		if (!Native.exists(vaultDir + "/inbox.pub")) { then("later"); return; }
		Native.toVault(Fl.awlDir + "/scripts/keeper.py", login, Fl.ask((ok, said) => {
			let r = {};
			try { r = JSON.parse(said); } catch (e) {}
			then(ok && r.kept ? "kept" : r.none ? "none" : "later");
		}));
	}
	// A password you saved or changed yourself: the vault's copy follows, if it has one of that login
	function followInVault(q: var, ref: string): void {
		putInVault({ site: q.host, name: q.host, user: q.user, secret: q.pass, ref: ref, only: "update" }, state => {});
	}
	// The ones the vault couldn't take: again, once it can
	Timer {
		interval: 20000
		repeat: true
		triggeredOnStart: true
		running: Fl.rev >= 0 && Fl.st.toVault.length > 0
		onTriggered: {
			if (!Native.exists(win.vaultDir + "/inbox.pub")) return;
			for (const x of Fl.st.toVault.slice())
				Native.password(x.host, x.user, Fl.ask((ok, pass) => {
					if (!ok) { if (!Native.keyringError) win.vaultHas(x.ref); return; } // deleted since
					win.putInVault({ site: x.host, name: x.host, user: x.user, secret: pass, ref: x.ref }, state => { if (state === "kept") win.vaultHas(x.ref); });
				}));
		}
	}
	function vaultHas(ref: string): void { Fl.st.toVault = Fl.st.toVault.filter(x => x.ref !== ref); Fl.changed(); }

	function fill(v: var, l: var): void {
		v.fillOffer = null;
		Native.password(l.host, l.user, Fl.ask((ok, pass) => {
			if (ok) v.runJavaScript(fillScript.arg(JSON.stringify(l.user)).arg(JSON.stringify(pass)), WebEngineScript.ApplicationWorld);
			else win.say("Couldn't read the password: the keyring isn't answering", "", null);
		}));
	}

	// A tab opened only for a download (a link to a file, as Discord's are) has no page to show and
	// would stay blank: it goes, as in other browsers, and the download shows as usual.
	function dropEmptyTab(d: var): void {
		const bare = u => String(u).split(/[?#]/)[0];
		for (const id in views) {
			const v = views[id], t = Fl.tab(id);
			if (!t || t.kind !== "web" || v.canGoBack) continue;
			if (d.view ? d.view !== v : bare(v.url) !== bare(d.url) && bare(t.url) !== bare(d.url)) continue;
			const keep = Fl.closed;
			Fl.closeTab(id);
			Fl.closed = keep; // not one to bring back with Ctrl+Shift+T
			return;
		}
	}
	function viewFor(id: string, create: bool): var {
		let v = views[id];
		if (!v && create) {
			v = viewComp.createObject(pages, { tabId: id });
			const t = Fl.tab(id);
			if (t && t.url) v.url = t.url;
			views[id] = v;
		}
		return v || null;
	}
	function sync(): void {
		if (!win.visible) return; // pages are made once the window shows
		const t = Fl.tab(Fl.ws().active);
		const cur = t && t.kind === "web" ? viewFor(t.id, true) : null;
		for (const id in views) {
			const v = views[id];
			if (v === cur) {
				v.lifecycleState = WebEngineView.LifecycleState.Active;
				v.visible = true;
			} else {
				v.visible = false;
				v.lifecycleState = Fl.lowPower && !v.recentlyAudible ? WebEngineView.LifecycleState.Frozen : WebEngineView.LifecycleState.Active;
			}
		}
		if (curView !== cur) { curView = cur; bars.find.close(); }
	}
	Connections {
		target: Fl
		function onRevChanged() { win.sync(); }
		function onActivated(id) { win.sync(); }
		function onLowPowerChanged() { win.sync(); }
		function onClosing(id) {
			const v = win.views[id];
			if (v) { delete win.views[id]; if (win.curView === v) win.curView = null; v.destroy(); }
		}
		function onToSidebar(id) { win.sendToSide(id); }
	}
	// "Send to sidebar": the tab's own page moves to awl's side panel (MusicHost.qml, side), still
	// playing where it was; its tab goes. "Open in Flare" there brings it back as a tab (takeBack).
	function sendToSide(id: string): void {
		const v = viewFor(id, true);
		delete views[id];
		if (curView === v) curView = null;
		const keep = Fl.closed;
		Fl.closeTab(id); // not in `views` any more: the page stays
		Fl.closed = keep;
		musicHost.takeSide(v);
	}
	function takeBack(v: var): void {
		const w = Fl.ws();
		const t = { id: Fl.newId("t"), kind: "web", url: v.url.toString(), title: v.title, icon: "", island: "", pinned: false };
		v.tabId = t.id;
		views[t.id] = v;
		v.parent = pages;
		v.width = Qt.binding(() => v.parent ? v.parent.width * win.k : 0);
		v.height = Qt.binding(() => v.parent ? v.parent.height * win.k : 0);
		v.scale = Qt.binding(() => 1 / win.k);
		v.zoomFactor = Qt.binding(() => win.k * v.pageZoom);
		v.settings.fullScreenSupportEnabled = true;
		w.tabs.push(t);
		Fl.activate(t.id);
		if (!win.visible) win.show();
		win.raise();
		win.requestActivate();
	}
	function newWindow(req: var, from: var): void {
		if (req.destination === WebEngineNewWindowRequest.InNewDialog) return popup(req, win, "");
		if (!win.visible) showBrowser(); // from a web app, or a window it opened
		const prev = Fl.ws().active;
		const t = Fl.newTab("", "web", from ? from.tabId : prev);
		req.openIn(viewFor(t.id, true));
		if (req.destination === WebEngineNewWindowRequest.InNewBackgroundTab) Fl.activate(prev);
	}
	function popup(req: var, over: var, app: string): void {
		const p = popupComp.createObject(over, { over: over });
		req.openIn(p.view);
		Native.showAs(p, app);
	}

	// ---------------------------------------------------------------- web apps
	// A site installed from its page: a shortcut in the Start menu (main.cpp) that opens it in a window
	// of its own (WebApp.qml). Signed in as in Flare, being one of its windows.
	property var installed: []  // { id, name, url, scope, icon }
	property var webWindows: [] // the ones open
	readonly property var appHere: installed.find(a => curUrl.startsWith(a.scope)) ?? null // the app the page you're on belongs to
	function refreshApps(): void { installed = Native.webApps(); }
	// Not children of Flare's window: that one appearing would show them all over again, as Flare's
	QtObject { id: webHolder }
	Component { id: webAppComp; WebApp { profile: win.profile; browser: win } }
	// req: a new window asked for by a page of the app; without one, the app itself: the window it has
	// open, or a new one
	function openApp(id: string, req: var): void {
		const app = Native.webApp(id);
		if (!app.id) { showBrowser(); say("That web app isn't installed any more", "", null); return; }
		const open = webWindows.find(w => w.app.id === id);
		if (open && !req) { open.comeForward(); return; }
		const w = webAppComp.createObject(webHolder, { app: app, key: Fl.newId("a") });
		webWindows = webWindows.concat([w]);
		if (req) req.openIn(w.view); else w.view.url = app.url;
		Native.showAs(w, id);
	}
	function appClosed(w: var): void {
		webWindows = webWindows.filter(x => x !== w);
		w.destroy();
		if (!win.visible && !webWindows.length && !musicHost.inUse) { Fl.saveNow(); Qt.quit(); }
	}
	function showBrowser(): void {
		const hidden = !win.visible;
		win.visible = true;
		win.raise(); win.requestActivate();
		toFront.interval = hidden ? 350 : 60; // a window just shown needs a moment to be there
		toFront.restart();
	}
	// What a page says about itself as an app, for Native.webAppLook
	readonly property string pageSays: `(() => {
		const meta = n => { const m = document.querySelector('meta[name="' + n + '"], meta[property="' + n + '"]'); return m ? String(m.content || '') : ''; };
		const links = [...document.querySelectorAll('link[rel][href]')].filter(l => /(^|\\s)(icon|apple-touch-icon(-precomposed)?)(\\s|$)/i.test(l.rel));
		const m = document.querySelector('link[rel~="manifest"][href]');
		return { title: document.title, name: meta('application-name') || meta('apple-mobile-web-app-title') || meta('og:site_name'), manifest: m ? m.href : '',
			icons: links.slice(0, 20).map(l => ({ src: l.href, sizes: l.sizes.value || (/apple/i.test(l.rel) ? '180x180' : /svg/i.test(l.type) || /\\.svg($|\\?)/i.test(l.href) ? 'any' : '32x32') })) };
	})()`
	Connections {
		target: Native
		function onWebAppsChanged() { win.refreshApps(); }
	}

	// Opens an address in the tab you're on (a new-tab page becomes that site).
	function go(url: string): void {
		const t = Fl.tab(Fl.ws().active);
		if (!t) return;
		if (t.kind !== "web") { t.kind = "web"; t.url = url; Fl.changed(); }
		else if (curView) curView.url = url;
		if (curView) curView.forceActiveFocus();
	}
	function open(url: string): void { Fl.newTab(Fl.toUrl(url), "web", Fl.ws().active); }

	// ---- Accounts (awl's scripts/accounts.py): an app sent Flare to the sign-in page of an account
	// you have in awl. The page waits until you say yes in awl's own card (the shell's Accounts.qml,
	// which works out the app and account for itself); then it opens, signed in already. Anything
	// else an app sends opens at once, as before.
	property var signins: ({}) // req → { url, at }
	property var codeWaits: ({}) // req → { at }: allowed, and a code from Gmail may come for it (awl's Accounts.qml)
	function accountProviders(): var {
		try { return JSON.parse(Native.read(Qt.resolvedUrl("../scripts/accounts-providers.json").toString().replace(/^file:\/\//, ""))); } catch (e) { return {}; }
	}
	readonly property string accountAnswers: (Native.env("XDG_RUNTIME_DIR") || "/tmp") + "/awl-accounts"
	function accountFor(url: string): bool {
		let provs = {}, accounts = [];
		try { provs = JSON.parse(Native.read(Qt.resolvedUrl("../scripts/accounts-providers.json").toString().replace(/^file:\/\//, ""))); } catch (e) { return false; }
		try { accounts = JSON.parse(Native.read((Native.env("XDG_DATA_HOME") || Native.env("HOME") + "/.local/share") + "/awl/accounts.json")).accounts ?? []; } catch (e) { return false; }
		const m = String(url).match(/^(https?):\/\/([^\/?#]+)([^?#]*)/i);
		if (!m) return false;
		const host = m[2].toLowerCase().replace(/:\d+$/, ""), path = m[3] || "/", plain = (m[1] + "://" + m[2] + m[3]).toLowerCase().replace(/\/$/, "");
		for (const key in provs) {
			const p = provs[key];
			if (key.startsWith("_") || !accounts.some(a => a.provider === key)) continue;
			if ((p.device ?? []).some(d => { d = d.toLowerCase().replace(/\/$/, ""); return plain === d || plain.startsWith(d + "/"); })) return true;
			if ((p.signinHosts ?? []).includes(host) && (p.authorize ?? []).some(a => a.startsWith("*") ? path.includes(a.slice(1)) : path.startsWith(a))) return true;
		}
		return false;
	}
	// Flare started again: with an address, a web app (--app=ID), or nothing
	function opened(what: string): void {
		if (what.startsWith("--app=")) { openApp(what.slice(6), null); return; }
		const hidden = !win.visible;
		showBrowser();
		if (what) openOutside(what); else if (!hidden) Fl.newTab("", "home", "");
	}
	function openOutside(url: string): void {
		if (!url || !accountFor(url)) { if (url) open(url); return; }
		let req = "";
		for (let i = 0; i < 24; i++) req += "abcdefghijklmnopqrstuvwxyz0123456789"[Math.floor(Math.random() * 36)];
		signins[req] = { url: url, at: Date.now() };
		signinsChanged();
		Native.run(["qs", "-c", "awl", "ipc", "call", "accounts", "ask", req, url]);
		say("Allow this sign-in in awl's card: touch the fingerprint reader.", "", null);
	}
	// A sign-in code awl found in your Gmail for a sign-in you allowed: filled in on the service's own
	// page (its codeHosts), and sent; if no box for it is found, it's shown to copy instead
	Timer {
		interval: 700
		repeat: true
		running: Object.keys(win.codeWaits).length > 0
		onTriggered: {
			const left = {};
			for (const req in win.codeWaits) {
				const f = win.accountAnswers + "/" + req + ".code";
				let got = null;
				if (Native.exists(f)) { try { got = JSON.parse(Native.read(f)); } catch (e) {} }
				if (got && /^\d{4,8}$/.test(got.code ?? "")) win.fillCode(got.code, got.provider, 0);
				else if (Date.now() - win.codeWaits[req].at < 150000) left[req] = win.codeWaits[req];
			}
			win.codeWaits = left;
		}
	}
	readonly property string codeScript: `(function (code) {
		const seen = e => e && e.getClientRects().length > 0 && !e.disabled && !e.readOnly;
		const inputs = Array.from(document.querySelectorAll('input')).filter(e => seen(e) && /^(text|tel|number|)$/.test(e.type));
		const set = (e, v) => {
			Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(e, v);
			e.dispatchEvent(new Event('input', { bubbles: true }));
			e.dispatchEvent(new Event('change', { bubbles: true }));
		};
		const boxes = inputs.filter(e => e.maxLength === 1);
		let last = null;
		if (boxes.length >= code.length) { boxes.slice(0, code.length).forEach((b, i) => set(b, code[i])); last = boxes[code.length - 1]; }
		else {
			last = inputs.find(e => e.autocomplete === 'one-time-code')
				|| inputs.find(e => /otc|otp|code|verif|pin|token/i.test([e.name, e.id, e.placeholder, e.getAttribute('aria-label')].join(' ')));
			if (!last) return 'none';
			set(last, code);
		}
		if (last.form && last.form.requestSubmit) { setTimeout(() => last.form.requestSubmit(), 400); return 'sent'; }
		return 'filled';
	})(%1)`
	function fillCode(code: string, provider: string, tries: int): void {
		const hosts = (accountProviders()[provider]?.codeHosts ?? []).map(h => h.toLowerCase());
		const name = accountProviders()[provider]?.name ?? "the service";
		const pages = Object.values(win.views).filter(v => {
			const m = String(v.url).match(/^https:\/\/([^\/?#:]+)/i);
			return m && hosts.includes(m[1].toLowerCase());
		});
		let left = pages.length, done = false;
		const after = r => {
			left--;
			if (r === "sent" || r === "filled") { if (!done) { done = true; win.say(`Filled in the sign-in code ${name} emailed you.`, "", null); } }
			else if (left <= 0 && !done) {
				if (tries < 3) codeAgain.createObject(win, { code: code, provider: provider, tries: tries + 1 });
				else win.say(`Your ${name} sign-in code is ${code}`, "Copy", () => Native.copy(code));
			}
		};
		if (!pages.length) { after("none"); return; }
		for (const v of pages) v.runJavaScript(codeScript.arg(JSON.stringify(code)), WebEngineScript.ApplicationWorld, after);
	}
	Component {
		id: codeAgain
		Timer {
			required property string code
			required property string provider
			required property int tries
			interval: 2500; running: true
			onTriggered: { win.fillCode(code, provider, tries); destroy(); }
		}
	}
	Timer {
		interval: 300
		repeat: true
		running: Object.keys(win.signins).length > 0
		onTriggered: {
			const left = {};
			for (const req in win.signins) {
				const h = win.signins[req], f = win.accountAnswers + "/" + req;
				const word = Native.exists(f) ? Native.read(f).trim() : "";
				if (word === "yes" || word === "none") win.open(h.url);
				if (word === "yes") { win.codeWaits[req] = { at: Date.now() }; win.codeWaitsChanged(); }
				else if (word === "no") win.say("The sign-in wasn't allowed.", "", null);
				else if (Date.now() - h.at > 100000) win.say("No answer came from awl, so the sign-in didn't open.", "", null);
				else left[req] = h;
			}
			win.signins = left;
		}
	}
	function tabOrder(): var {
		const w = Fl.ws();
		const ids = side.pinnedIds.slice();
		for (const i of side.islandIds) w.tabs.forEach(t => { if (t.island === i && !t.pinned) ids.push(t.id); });
		return ids.concat(side.looseIds);
	}
	function step(d: int): void {
		const o = tabOrder();
		const i = o.indexOf(Fl.ws().active);
		if (o.length) Fl.activate(o[(i + d + o.length) % o.length]);
	}

	Component.onCompleted: {
		profile = proto.instance();
		profile.downloadPath = Native.home + "/Downloads";
		Native.attach(profile);
		Fl.load();
		profile.downloadPath = Fl.saveFolder();
		Native.run(["mkdir", "-p", win.holding]);
		// asked where, and Flare closed before it was settled: it stays in the holding folder, listed there
		for (const e of Fl.st.downloads) if (e.ask) e.ask = false;
		updateScripts();
		Qt.callLater(refreshLogins);
		Native.setLimits(Fl.capMem, Fl.capCpu);
		Native.watchSight(win);
		refreshApps();
		if (startUrl) opened(startUrl);
		sync();
		if (curTab && curTab.kind === "home") Qt.callLater(() => home.focusSearch());
		// for testing: FLARE_TEST_POP=perf|ads|dark|ext|wall|ws opens that panel
		const pop = { perf: perfPop, ads: adsPop, dark: darkPop, ext: extPop, wall: wallPop, ws: wsPop }[Native.env("FLARE_TEST_POP")];
		if (pop) pop === wsPop ? wsPop.start("") : pop.open = true;
		// for testing: FLARE_TEST_JS runs in the open page once it has loaded (stands in for typing)
		if (Native.env("FLARE_TEST_JS")) testJs.start();
	}
	Timer { id: testJs; interval: 4000; onTriggered: if (win.curView) win.curView.runJavaScript(Native.env("FLARE_TEST_JS")) }
	// for testing: FLARE_TEST_STEPS="save,page,back,focus" (each 2.5 s apart) stands in for clicks
	// or "@FILE": the steps put in that file, as they come
	Timer {
		id: testFile
		readonly property string file: Native.env("FLARE_TEST_STEPS").startsWith("@") ? Native.env("FLARE_TEST_STEPS").slice(1) : ""
		interval: 150; repeat: true; running: file !== ""
		onTriggered: if (Native.exists(file)) { testSteps.left = Native.read(file).trim().split(","); testSteps.interval = 50; Native.run(["rm", "-f", "--", file]); }
	}
	Timer {
		id: testSteps
		property var left: Native.env("FLARE_TEST_STEPS").replace(/^@.*/, "").split(",").filter(x => x)
		interval: 2500; repeat: true; running: left.length > 0
		onTriggered: {
			const step = left[0];
			left = left.slice(1);
			console.log("test step", step, "keyring:", Native.keyringError || "ok", "logins:", win.logins.length);
			if (step === "save" && bars.saveBar.p) bars.saveBar.done("save");
			if (step === "page") Fl.openPage("passwords");
			if (step === "side") Fl.toSidebar(Fl.ws().active);
			if (step === "back") Fl.activate("t1");
			if (step === "focus" && win.curView) win.curView.runJavaScript("u.value=''; p.value=''; u.dispatchEvent(new FocusEvent('focusin', { bubbles: true }));");
			if (step === "check" && win.curView) win.curView.runJavaScript("u.value + ' / ' + p.value.length", r => console.log("fields now", r));
			if (step === "new") side.newTab();
			if (step === "app") appPop.start();
			if (step === "offer") { const o = win.curView?.fillOffer; console.log("offer", !o ? "none" : o.fresh ? "new:" + o.password : "logins:" + bars.fillMenu.list.map(l => l.user)); }
			if (step === "keys") win.curView.forceActiveFocus();
			if (step === "use") win.useNew(win.curView);
			if (step === "bar") console.log("bar", bars.saveBar.p ? (bars.saveBar.p.update ? "update " : "save ") + bars.saveBar.p.user : "none");
			if (step === "again") { appPop.again = true; appPop.look(); }
			if (step === "install") appPop.install();
			if (step.startsWith("web") && webWindows.length) { // the newest web app window: its buttons
				const w = webWindows[webWindows.length - 1];
				if (step === "webmenu") w.menu.open = !w.menu.open;
				if (step === "webmax") w.maximize();
				if (step === "webmin") win.sendAway(w.app.id);
				if (step === "webclose") w.close();
			}
			if (step === "slim") side.toggle();
			if (step === "full") win.full = !win.full;
			if (step === "music") Fl.set("music", !Fl.s("music"));
			if (["perf", "ext", "downloads", "settings"].includes(step)) side.tool(step);
			if (step === "fill") console.log("fill menu shows", bars.fillMenu.visible, bars.fillMenu.list.length);
			if (step === "fill" && bars.fillMenu.list.length) win.fill(win.curView, bars.fillMenu.list[0]);
		}
	}
	// Closed while awl's built-in music is in use, or a web app is open: the window goes and its pages
	// stop, but Flare stays for those (MusicHost.qml, WebApp.qml). Otherwise it quits.
	onClosing: close => {
		Fl.saveNow();
		if (!musicHost.inUse && !webWindows.length) { Qt.quit(); return; }
		close.accepted = false;
		win.full = false;
		win.visible = false;
		for (const id in win.views) win.views[id].destroy();
		win.views = {};
		win.curView = null;
		music.ytUsed = false;
		music.spUsed = false;
	}
	onVisibleChanged: if (visible) { sync(); if (music.shown) music.use(); }
	Connections {
		target: Native
		function onOpened(url) { win.opened(url); }
		function onBlockedChanged() { win.adRev++; }
		function onExtensionError(m) { win.say(m, "", null); }
		function onExtensionsChanged() { ext.rev++; }
		function onLoginsChanged() { win.refreshLogins(); }
		function onLoginsListed(list) { win.logins = list; }
	}

	// ---------------------------------------------------------------- keys
	Shortcut { sequence: "Ctrl+T"; onActivated: win.newTab() }
	function newTab(): void { Fl.newTab("", "home", ""); Qt.callLater(() => home.focusSearch()); }
	Shortcut { sequence: "Ctrl+W"; onActivated: Fl.closeTab(Fl.ws().active) }
	Shortcut { sequence: "Ctrl+Shift+T"; onActivated: Fl.reopen() }
	Shortcut { sequences: ["Ctrl+L", "F6", "Alt+D"]; onActivated: { address.forceActiveFocus(); address.selectAll(); } }
	Shortcut { sequences: ["Ctrl+R", "F5"]; onActivated: win.curView && win.curView.reload() }
	Shortcut { sequences: ["Ctrl+Shift+R", "Shift+F5"]; onActivated: win.curView && win.curView.reloadAndBypassCache() }
	Shortcut { sequence: "Alt+Left"; onActivated: win.curView && win.curView.goBack() }
	Shortcut { sequence: "Alt+Right"; onActivated: win.curView && win.curView.goForward() }
	Shortcut { sequence: "Ctrl+Tab"; onActivated: win.step(1) }
	Shortcut { sequence: "Ctrl+Shift+Tab"; onActivated: win.step(-1) }
	Shortcut { sequence: "Ctrl+F"; onActivated: bars.find.openIt() }
	Shortcut { sequence: "Ctrl+B"; onActivated: side.toggle() }
	Shortcut { sequence: "Ctrl+J"; onActivated: Fl.openDownloads() }
	Shortcut { sequence: "Ctrl+,"; onActivated: Fl.openSettings() }
	Shortcut { sequence: "Ctrl+M"; onActivated: Fl.set("music", !Fl.s("music")) }
	function closePanels(): void {
		for (const p of [perfPop, adsPop, darkPop, appPop, extPop, extPage, wallPop, wsPop]) p.open = false;
		if (Fl.s("music")) Fl.set("music", false); // it keeps playing
		if (win.curView) win.curView.fillOffer = null;
	}
	// a short message at the bottom, with an optional button
	function say(text: string, actionText: string, action: var): void {
		// in the web app you're in, if you're in one; what the button does is in Flare's own window
		const w = webWindows.find(w => w.active);
		if (w) w.say(text, actionText, action ? () => { win.showBrowser(); action(); } : null);
		else toast.say(text, actionText, action);
	}
	function setScale(v: real): void { Fl.set("uiScale", Math.round(Math.max(0.6, Math.min(2, v)) * 10) / 10); say("Size " + Math.round(Fl.s("uiScale") * 100) + "%", "Reset", () => win.setScale(1)); }
	function zoomPage(d: real): void { if (win.curView) { win.curView.pageZoom = Math.round(Math.max(0.3, Math.min(3, d ? win.curView.pageZoom + d : 1)) * 10) / 10; say("Page " + Math.round(win.curView.pageZoom * 100) + "%", "", null); } }
	Shortcut { sequences: ["Ctrl+=", "Ctrl++"]; onActivated: win.setScale(win.k + 0.1) }
	Shortcut { sequence: "Ctrl+-"; onActivated: win.setScale(win.k - 0.1) }
	Shortcut { sequence: "Ctrl+0"; onActivated: { win.setScale(1); win.zoomPage(0); } }
	Shortcut { sequences: ["Ctrl+Shift+=", "Ctrl+Shift++"]; onActivated: win.zoomPage(0.1) }
	Shortcut { sequences: ["Ctrl+Shift+-", "Ctrl+_"]; onActivated: win.zoomPage(-0.1) }
	Shortcut { sequence: "F11"; onActivated: win.toggleFull() }
	function toggleFull(): void { win.visibility = win.visibility === Window.FullScreen ? Window.Windowed : Window.FullScreen; }
	// Cover the screen, or back to the size it had (awl_maximize in hyprland.lua)
	function maximize(): void { onWindow("awl-flare", "awl_maximize(window.address)"); }
	function splitPick(): void { Native.run(["hyprctl", "eval", `awl_split_pick_pid(${Native.pid})`]); } // maximize held: split screen
	// Runs `what` (Lua, for Hyprland) on Flare's window with that app id: the one you're in, if it has several
	function onWindow(appId: string, what: string): void {
		Native.run(["hyprctl", "eval", `local window
		local function ours(w) return w and w.pid == ${Native.pid} and w.class == "${appId}" end
		for _, w in ipairs(hl.get_windows()) do if ours(w) then window = window or w end end
		if ours(hl.get_active_window()) then window = hl.get_active_window() end
		if window then ${what} end`]);
	}
	// Opened from another app (a link in Discord): Hyprland doesn't let a window bring itself
	// forward, so it's asked to, as awl's dock does: back from minimized, and focused
	Timer { id: toFront; onTriggered: win.comeForward() }
	function comeForward(): void { bringForward("awl-flare"); }
	function bringForward(appId: string): void {
		onWindow(appId, `if window.workspace.name:find("special:minimized", 1, true) then
				hl.dispatch(hl.dsp.window.move({ workspace = hl.get_active_workspace().id, follow = false, window = "address:" .. window.address }))
			end
			hl.dispatch(hl.dsp.focus({ window = "address:" .. window.address }))`);
	}
	// Out of sight until the dock or Alt+Tab brings it back (awl's way of minimizing)
	function minimize(): void { sendAway("awl-flare"); }
	function sendAway(appId: string): void {
		onWindow(appId, `hl.dispatch(hl.dsp.window.move({ workspace = "special:minimized-" .. window.address, follow = false, window = "address:" .. window.address }))`);
	}
	Repeater {
		model: 9
		Item {
			required property int index
			Shortcut { sequence: "Ctrl+" + (index + 1); onActivated: { const w = Fl.st.workspaces[index]; if (w) Fl.switchWs(w.id); } }
		}
	}
	Shortcut {
		sequence: "Esc"
		onActivated: {
			for (const p of [perfPop, adsPop, darkPop, appPop, extPop, wallPop, wsPop, extPage]) if (p.open) { p.open = false; return; }
			if (bars.find.visible) { bars.find.close(); return; }
			if (win.full && win.curView) { win.curView.triggerWebAction(WebEngineView.ExitFullScreen); return; }
			if (win.curView && win.curView.loading) win.curView.stop();
		}
	}

	component FSlider: Slider {
		id: sl
		background: Rectangle {
			x: sl.leftPadding; y: sl.topPadding + sl.availableHeight / 2 - 2
			width: sl.availableWidth; height: 4; radius: 2
			color: Fl.raised
			Rectangle { width: sl.visualPosition * parent.width; height: 4; radius: 2; color: Fl.accent }
		}
		handle: Rectangle {
			x: sl.leftPadding + sl.visualPosition * (sl.availableWidth - width)
			y: sl.topPadding + sl.availableHeight / 2 - 8
			width: 16; height: 16; radius: 8
			color: "white"
		}
	}
	component Meter: Column {
		property string name
		property string value
		property real part: 0
		width: parent.width
		spacing: 6
		Item {
			width: parent.width; height: 16
			FText { text: parent.parent.name; kind: "small"; color: Fl.text }
			FText { anchors.right: parent.right; text: parent.parent.value; kind: "small" }
		}
		Rectangle {
			width: parent.width; height: 6; radius: 3; color: Fl.raised
			Rectangle { height: 6; radius: 3; color: Fl.accent; width: parent.width * Math.max(0.02, Math.min(1, parent.parent.part)) }
		}
	}
	// under the address bar
	component TopPop: Pop {
		box.x: Math.max(8, width - box.width - 14)
		box.y: Math.max(8, Math.min(topBar.height + 50, height - box.height - 8))
	}
	// beside the side panel's tools
	component SidePop: Pop {
		box.x: Math.max(8, Math.min(side.slim ? side.x + side.width + 8 : side.x + 8, width - box.width - 8))
		box.y: Math.max(8, height - box.height - (side.slim ? 16 : 62))
	}

	// Everything you see, drawn at the size picked with Ctrl+plus / Ctrl+minus
	Item {
	id: ui
	width: win.width / win.k
	height: win.height / win.k
	scale: win.k
	transformOrigin: Item.TopLeft

	// ---------------------------------------------------------------- top bar
	Item {
		id: topBar
		visible: !win.full
		width: parent.width
		height: 40
		// the empty parts of the bar: drag to move the window, double-click for full screen
		MouseArea {
			anchors.fill: parent
			property point start
			onPressed: m => start = Qt.point(m.x, m.y)
			onPositionChanged: m => { if (pressed && Math.abs(m.x - start.x) + Math.abs(m.y - start.y) > 6) win.startSystemMove(); }
			onDoubleClicked: win.maximize()
		}
		Btn {
			id: sideButton
			x: 10
			anchors.verticalCenter: parent.verticalCenter
			icon: "sidebar"; iconSize: 17; tint: Fl.muted
			tip: (side.slim ? "Show the tab list" : "Shrink to icons") + " (Ctrl+B)"
			onClicked: side.toggle()
		}
		Text {
			anchors.centerIn: parent
			width: Math.min(implicitWidth, parent.width - 2 * Math.max(sideButton.x + sideButton.width, tools.width + 8) - 24)
			elide: Text.ElideRight
			text: win.title.replace(/ — Flare$/, "")
			color: Fl.muted
			font.pixelSize: 12
		}
		Row {
			id: tools
			anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
			spacing: 2
			Btn { width: 40; height: 30; icon: "minimize"; iconSize: 15; tint: Fl.muted; tip: "Minimize"; onClicked: win.minimize() }
			Btn { width: 40; height: 30; icon: "expand"; iconSize: 14; tint: Fl.muted; tip: "Cover the screen, or back · hold for split screen"; holdable: true; onClicked: win.maximize(); onHeld: win.splitPick() }
			Btn { width: 40; height: 30; icon: "close"; iconSize: 14; tint: hovered ? "white" : Fl.muted; color: hovered ? "#e5484d" : "transparent"; tip: "Close"; onClicked: win.close() }
		}
	}

	// ---------------------------------------------------------------- body
	Item {
		id: body
		anchors { left: parent.left; right: parent.right; bottom: parent.bottom; top: win.full ? parent.top : topBar.bottom }
		Sidebar {
			id: side
			visible: !win.full
			narrow: win.narrow
			anchors { left: parent.left; top: parent.top; bottom: parent.bottom; leftMargin: 8; bottomMargin: 8 }
			z: 2 // its resize grip lies over the gap
			music: music
			openTool: perfPop.open ? "perf" : extPop.open ? "ext" : ""
			onNewTab: win.newTab()
			onTool: name => {
				if (name === "perf") perfPop.open = !perfPop.open;
				else if (name === "ext") extPop.open = !extPop.open;
				else if (name === "downloads") Fl.openDownloads();
				else if (name === "settings") Fl.openSettings();
				else Fl.openPage(name);
			}
			onNewWorkspace: wsPop.start("")
			onEditWorkspace: id => wsPop.start(id)
		}
		// the page's card
		Rectangle {
			id: card
			anchors { left: win.full ? parent.left : side.right; right: parent.right; top: parent.top; bottom: parent.bottom; margins: win.full ? 0 : 8; topMargin: 0 }
			color: win.full ? "black" : Fl.panel
			radius: win.full ? 0 : 12
			border.width: win.full ? 0 : 1
			border.color: Qt.rgba(1, 1, 1, 0.08)
		}
		Item {
			id: toolbar
			visible: !win.full
			anchors { left: card.left; right: card.right; top: card.top }
			height: 48
			z: 1
			Row {
				id: nav
				x: 6
				anchors.verticalCenter: parent.verticalCenter
				spacing: 2
				Btn { icon: "back"; tip: "Back (Alt+←)"; tint: win.curView && win.curView.canGoBack ? Fl.text : Fl.dim; onClicked: win.curView && win.curView.goBack() }
				Btn { icon: "forward"; tip: "Forward (Alt+→)"; tint: win.curView && win.curView.canGoForward ? Fl.text : Fl.dim; onClicked: win.curView && win.curView.goForward() }
				Btn {
					icon: win.curView && win.curView.loading ? "stop" : "reload"
					iconSize: 17
					tip: win.curView && win.curView.loading ? "Stop" : "Reload (Ctrl+R)"
					tint: win.curView ? Fl.text : Fl.dim
					onClicked: if (win.curView) win.curView.loading ? win.curView.stop() : win.curView.reload()
				}
			}
			Rectangle {
				id: bar
				anchors { left: nav.right; leftMargin: 6; right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
				height: 34
				radius: 9
				color: Fl.bg
				border.width: 1
				border.color: address.activeFocus ? Qt.alpha(Fl.accent, 0.6) : "transparent"
				Ico {
					id: lens
					x: 12
					anchors.verticalCenter: parent.verticalCenter
					readonly property bool web: address.shown !== "" && !address.activeFocus
					d: web && win.curUrl.startsWith("https:") ? Fl.icons.lock : web && win.curUrl.startsWith("http:") ? Fl.wsIcons.globe : Fl.icons.search
					size: 14
					color: Fl.muted
				}
				TextInput {
					id: address
					anchors { left: lens.right; leftMargin: 10; right: siteTools.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
					color: activeFocus ? Fl.text : "transparent" // the address is drawn below, its site brighter than the rest
					font.pixelSize: 13
					clip: true
					selectByMouse: true
					selectionColor: Qt.alpha(Fl.accent, 0.4)
					readonly property string shown: {
						const t = win.curTab;
						if (!t || t.kind === "home") return "";
						if (t.kind !== "web") return "flare://" + t.kind;
						return win.curUrl.replace(/^https?:\/\/(www\.)?/, "").replace(/\/$/, "");
					}
					text: activeFocus ? text : shown
					onActiveFocusChanged: { sugg.typed = ""; if (activeFocus) { text = win.curTab && win.curTab.kind === "web" ? win.curUrl : ""; selectAll(); } }
					onTextEdited: sugg.ask(text)
					onAccepted: { const pick = sugg.chosen(); const u = pick ? pick.url : Fl.toUrl(text); focus = false; win.go(u); }
					Keys.onEscapePressed: { if (sugg.shown) { sugg.typed = ""; return; } focus = false; if (win.curView) win.curView.forceActiveFocus(); }
					Keys.onDownPressed: sugg.move(1)
					Keys.onUpPressed: sugg.move(-1)
					Text {
						visible: !address.text
						anchors.fill: parent
						verticalAlignment: Text.AlignVCenter
						text: "Search or type an address"
						elide: Text.ElideRight
						color: Fl.muted
						font.pixelSize: 13
					}
					Row {
						visible: !address.activeFocus
						anchors.verticalCenter: parent.verticalCenter
						readonly property int cut: { const i = address.shown.replace("://", "___").search(/[\/?#]/); return i < 0 ? address.shown.length : i; }
						Text { id: site; text: address.shown.slice(0, parent.cut); textFormat: Text.PlainText; color: Fl.text; font.pixelSize: 13 }
						Text { width: Math.max(0, address.width - site.width); elide: Text.ElideRight; text: address.shown.slice(parent.cut); textFormat: Text.PlainText; color: Fl.muted; font.pixelSize: 13 }
					}
				}
				Row {
					id: siteTools
					anchors { right: parent.right; rightMargin: 3; verticalCenter: parent.verticalCenter }
					spacing: 2
					// on a Chrome Web Store page: install the extension here
					Rectangle {
						readonly property string storeId: { const m = /chromewebstore\.google\.com\/detail\/(?:[^\/]+\/)?([a-p]{32})/.exec(win.curUrl); return m ? m[1] : ""; }
						visible: storeId !== ""
						anchors.verticalCenter: parent.verticalCenter
						width: addT.width + 22; height: 28; radius: 14
						color: addHit.containsMouse ? "#ff9d5c" : Fl.accent
						Text { id: addT; anchors.centerIn: parent; text: "Add to Flare"; color: Fl.accentInk; font.pixelSize: 12; font.weight: Font.Bold }
						MouseArea { id: addHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { Native.installFromStore(parent.storeId); win.say("Adding the extension…", "", null); } }
					}
					Btn {
						width: 28; height: 28; iconSize: 15; icon: "install"
						visible: win.curTab && win.curTab.kind === "web" && /^https?:/.test(win.curUrl) && bar.width > 280 // else the address needs the room
						on: win.appHere !== null
						plate: appPop.open
						tip: win.appHere ? win.appHere.name + " is installed" : "Install this site as an app"
						onClicked: appPop.open ? appPop.open = false : appPop.start()
					}
					Btn {
						width: 28; height: 28; iconSize: 15; icon: "shield"
						readonly property int n: { win.adRev; return win.curView ? Native.blockedOn(Fl.rawHost(win.curUrl)) : 0; }
						readonly property bool allowed: { Fl.rev; return Fl.s("allowAds").includes(Fl.host(win.curUrl)); }
						on: Fl.s("ads") && !allowed
						plate: adsPop.open
						tip: !Fl.s("ads") ? "Ad blocker is off" : allowed ? "Ads allowed on this site" : n + (n === 1 ? " ad or tracker blocked" : " ads and trackers blocked")
						onClicked: adsPop.open = !adsPop.open
						Rectangle {
							visible: parent.on && parent.n > 0
							anchors { right: parent.right; top: parent.top; rightMargin: -2; topMargin: -1 }
							width: Math.max(14, cnt.width + 6); height: 14; radius: 7
							color: Fl.accent
							Text { id: cnt; anchors.centerIn: parent; text: parent.parent.n > 99 ? "99+" : parent.parent.n; color: Fl.accentInk; font.pixelSize: 9; font.weight: Font.Bold }
						}
					}
					Btn {
						width: 28; height: 28; iconSize: 14; icon: "moon"
						on: Fl.darkFor(win.curUrl)
						plate: darkPop.open
						tip: on ? "Force dark is on here" : "Force dark is off here"
						onClicked: darkPop.open = !darkPop.open
					}
				}
				Rectangle {
					anchors { left: parent.left; bottom: parent.bottom; leftMargin: 9; bottomMargin: 0 }
					height: 2; radius: 1
					width: (parent.width - 18) * ((win.curView ? win.curView.loadProgress : 100) / 100)
					visible: win.curView ? win.curView.loading : false
					color: Fl.accent
				}
			}
		}
		// over the page, not beside it (z), so the page keeps its whole width
		// What plays, for the desktop's media controls
		MediaWatch { id: mediaWatch; window: win; music: music; host: musicHost }
		// awl's built-in Spotify and YouTube Music (a window of its own, laid over awl's panel)
		MusicHost {
			id: musicHost
			profile: win.profile
			browser: win
			onBackToFlare: v => win.takeBack(v)
			playing: mediaWatch.last ? mediaWatch.last.playing === true : false
		}
		MusicPanel {
			id: music
			z: 4
			visible: shown && !win.full
			profile: win.profile
			room: pageArea.width
			anchors { left: pageArea.left; top: pageArea.top; bottom: pageArea.bottom }
		}
		Item {
			id: pageArea
			anchors { fill: card; margins: win.full ? 0 : 6; topMargin: win.full ? 0 : toolbar.height }
			Item {
				id: pages
				anchors.fill: parent
				visible: win.curTab && win.curTab.kind === "web"
			}
			// A click on the page closes whatever is open over it (panels, the music panel, the saved
			// logins menu), then goes on to the page.
			MouseArea {
				anchors.fill: parent
				z: 1 // under the bars and menus drawn over the page, which take their own clicks
				acceptedButtons: Qt.AllButtons
				onPressed: m => { win.closePanels(); m.accepted = false; }
			}
			// round the page's corners into the window
			Rectangle {
				visible: (pages.visible || home.visible) && !win.full
				z: 1
				anchors { fill: parent; margins: -5 }
				radius: 13
				color: "transparent"
				border.width: 5
				border.color: Fl.panel
			}
			HomePage {
				id: home
				anchors.fill: parent
				visible: win.curTab && win.curTab.kind === "home"
				onGo: url => win.go(url)
				onPickWallpaper: wallPop.open = !wallPop.open
			}
			DownloadsPage {
				anchors.fill: parent
				visible: win.curTab && win.curTab.kind === "downloads"
				live: win.live
				tick: win.dlTick
			}

			SettingsPage {
				anchors.fill: parent
				visible: win.curTab && win.curTab.kind === "settings"
				onAdsSwitched: win.updateScripts()
				apps: win.installed
				onOpenApp: id => win.openApp(id, null)
			}
			PasswordsPage {
				anchors.fill: parent
				visible: win.curTab && win.curTab.kind === "passwords"
				logins: win.logins
				onChanged: win.refreshLogins()
			}

			// what a page asks, over it: save a password, fill one in, use the camera..., and find in page
			PageBars {
				id: bars
				anchors.fill: parent
				z: 5
				browser: win
				view: win.curView
				windowActive: win.active
				onOpenPasswords: Fl.openPage("passwords")
			}
		}
	}

	// ---------------------------------------------------------------- toast
	Toast { id: toast; anchors { horizontalCenter: body.horizontalCenter; bottom: parent.bottom; bottomMargin: 22 } }

	// ---------------------------------------------------------------- suggestions while typing in the address bar
	// Sites you visit often that match, then DuckDuckGo's suggestions for what's typed (what a search
	// there would be sent anyway). Up and Down pick one, Enter or a click opens it.
	Rectangle {
		id: sugg
		property string typed: ""   // what was typed, while suggestions are wanted
		property var remote: []
		property int index: -1      // the one picked with the arrows; -1: what's typed
		property int asked: 0
		readonly property var items: {
			const q = typed.trim().toLowerCase();
			if (!q) return [];
			const out = [{ kind: Fl.toUrl(typed).startsWith("https://duckduckgo.com/?q=") ? "search" : "go", text: typed.trim(), url: Fl.toUrl(typed) }];
			const sites = Object.keys(Fl.st.top).map(h => Object.assign({ host: h }, Fl.st.top[h]))
				.filter(e => e.host.includes(q) || String(e.title || "").toLowerCase().includes(q))
				.sort((a, b) => (b.host.startsWith(q) - a.host.startsWith(q)) || b.n - a.n).slice(0, 3);
			for (const e of sites) out.push({ kind: "site", text: e.title && e.title !== e.host ? e.title : e.host, extra: e.host, url: e.url });
			for (const r of remote) if (r.toLowerCase() !== q) out.push({ kind: "search", text: r, url: "https://duckduckgo.com/?q=" + encodeURIComponent(r) });
			return out.slice(0, 9);
		}
		readonly property bool shown: address.activeFocus && items.length > 1
		function ask(text: string): void {
			typed = text;
			index = -1;
			remote = [];
			later.restart();
		}
		function move(by: int): void { if (shown) index = Math.max(-1, Math.min(items.length - 1, index + by)); }
		function chosen(): var { const it = shown && index > 0 ? items[index] : null; typed = ""; return it; }
		Timer {
			id: later
			interval: 120 // not for every key while typing fast
			onTriggered: {
				const q = sugg.typed.trim();
				if (!q || /^[a-z]+:\/\//i.test(q)) return;
				const n = ++sugg.asked, x = new XMLHttpRequest();
				x.onreadystatechange = () => {
					if (x.readyState !== XMLHttpRequest.DONE || n !== sugg.asked || x.status !== 200) return;
					try { const a = JSON.parse(x.responseText); sugg.remote = (Array.isArray(a[1]) ? a[1] : a.map(e => e.phrase)).filter(t => typeof t === "string").slice(0, 6); } catch (e) {}
				};
				x.open("GET", "https://duckduckgo.com/ac/?type=list&q=" + encodeURIComponent(q));
				x.send();
			}
		}
		visible: shown
		z: 60
		x: card.x + bar.x
		y: topBar.height + toolbar.height - 4
		width: bar.width
		height: list.height + 12
		radius: 16
		color: Fl.panel
		border.width: 1
		border.color: Qt.rgba(1, 1, 1, 0.1)
		Column {
			id: list
			x: 6; y: 6
			width: parent.width - 12
			Repeater {
				model: sugg.items
				Rectangle {
					id: row
					required property var modelData
					required property int index
					width: list.width
					height: 36
					radius: 10
					color: (sugg.index === index || (sugg.index < 0 && index === 0)) ? Qt.alpha(Fl.accent, 0.18) : rowHit.containsMouse ? Qt.rgba(1, 1, 1, 0.06) : "transparent"
					Ico {
						id: rowIco
						x: 12; anchors.verticalCenter: parent.verticalCenter
						d: row.modelData.kind === "search" ? Fl.icons.search : Fl.icons.globe ?? Fl.icons.search
						size: 14
						color: Fl.muted
					}
					Text {
						anchors { left: rowIco.right; leftMargin: 10; right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
						text: row.modelData.text + (row.modelData.extra ? "  <font color='" + Fl.muted + "'>" + row.modelData.extra + "</font>" : "")
							+ (row.index === 0 ? "  <font color='" + Fl.muted + "'>" + (row.modelData.kind === "go" ? "— go there" : "— search") + "</font>" : "")
						textFormat: Text.StyledText
						elide: Text.ElideRight
						color: Fl.text
						font.pixelSize: 14
					}
					MouseArea {
						id: rowHit
						anchors.fill: parent
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onClicked: { const u = row.modelData.url; sugg.typed = ""; address.focus = false; win.go(u); }
					}
				}
			}
		}
	}

	// ---------------------------------------------------------------- panels
	SidePop {
		id: perfPop
		property int used: -1
		Timer { interval: 2000; repeat: true; running: perfPop.open; triggeredOnStart: true; onTriggered: perfPop.used = Native.memoryMB() }
		Item {
			width: parent.width; height: 22
			FText { text: "Performance limits"; kind: "title" }
			FText { anchors { right: parent.right; verticalCenter: parent.verticalCenter } kind: "small"; text: Fl.levels[Fl.levelIndex].name + (Fl.gaming && Fl.s("level") !== Fl.levelIndex ? " · game mode" : "") }
		}
		Grid {
			width: parent.width
			columns: 3
			spacing: 4
			Repeater {
				model: Fl.levels
				Pill {
					required property var modelData
					required property int index
					width: (parent.width - 8) / 3
					text: modelData.name
					on: Fl.levelIndex === index
					onClicked: Fl.set("level", index)
				}
			}
		}
		Column {
			visible: Fl.levelIndex === 5
			width: parent.width
			spacing: 4
			FText { kind: "small"; text: "Memory: " + (Fl.s("customMem") >= 16384 ? "no cap" : (Fl.s("customMem") / 1024).toFixed(1) + " GB") }
			FSlider { width: parent.width; from: 512; to: 16384; stepSize: 256; value: Fl.s("customMem"); onMoved: Fl.set("customMem", value >= 16384 ? 0 : value) }
			FText { kind: "small"; text: "Processor: " + (Fl.s("customCpu") >= 100 ? "no cap" : Fl.s("customCpu") + "%") }
			FSlider { width: parent.width; from: 5; to: 100; stepSize: 5; value: Fl.s("customCpu"); onMoved: Fl.set("customCpu", value >= 100 ? 0 : value) }
		}
		Meter {
			name: "Memory"
			value: (perfPop.used >= 0 ? (perfPop.used / 1024).toFixed(1) + " GB used" : "") + (Fl.capMem > 0 ? " of " + (Fl.capMem / 1024).toFixed(1) + " GB" : " · no cap")
			part: Fl.capMem > 0 ? perfPop.used / Fl.capMem : perfPop.used / 16384
		}
		Meter { name: "Processor"; value: Fl.capCpu > 0 ? "Up to " + Fl.capCpu + "% of the computer" : "No cap"; part: Fl.capCpu > 0 ? Fl.capCpu / 100 : 1 }
		Rectangle {
			width: parent.width
			height: gameCol.height + 24
			radius: 12
			color: Fl.panel2
			Column {
				id: gameCol
				x: 12; y: 12
				width: parent.width - 24
				spacing: 8
				FText { text: "When awl's game mode is on"; font.weight: Font.DemiBold }
				Row {
					spacing: 6
					Pill { text: "Lowest"; on: Fl.s("gameLevel") === 0; onClicked: Fl.set("gameLevel", 0) }
					Pill { text: "Low"; on: Fl.s("gameLevel") === 1; onClicked: Fl.set("gameLevel", 1) }
				}
				FText { width: parent.width; kind: "small"; text: Fl.gaming ? "Game mode is on now (Super+G)." : "Game mode is off. Super+G turns it on." }
			}
		}
		FText { visible: !Native.scoped; width: parent.width; kind: "small"; color: "#ffb380"; text: "Limits can't be set: Flare isn't running in a systemd scope of its own." }
	}

	TopPop {
		id: adsPop
		readonly property string site: Fl.host(win.curUrl)
		Item {
			width: parent.width; height: 26
			FText { anchors.verticalCenter: parent.verticalCenter; text: "Ad blocker"; kind: "title" }
			Toggle { anchors.right: parent.right; on: Fl.s("ads"); onToggled: { Fl.set("ads", !Fl.s("ads")); win.updateScripts(); } }
		}
		Row {
			width: parent.width
			spacing: 8
			Repeater {
				model: [
					{ n: (win.adRev, win.curView ? Native.blockedOn(Fl.rawHost(win.curUrl)) : 0), what: "on this page" },
					{ n: (win.adRev, Native.blockedTotal), what: "since Flare opened" }
				]
				Rectangle {
					required property var modelData
					width: (parent.width - 8) / 2; height: 70; radius: 12; color: Fl.panel2
					Column {
						x: 12; anchors.verticalCenter: parent.verticalCenter
						Text { text: parent.parent.modelData.n; color: Fl.text; font.pixelSize: 24; font.weight: Font.Bold }
						FText { text: parent.parent.modelData.what; kind: "small" }
					}
				}
			}
		}
		FText { width: parent.width; kind: "small"; text: "Ads and trackers are stopped before they load; boxes they leave are hidden. Video ads inside sites like YouTube aren't caught yet." }
		Pill {
			visible: adsPop.site !== ""
			width: parent.width
			readonly property bool allowed: { Fl.rev; return Fl.s("allowAds").includes(adsPop.site); }
			text: allowed ? "Block ads on " + adsPop.site + " again" : "Allow ads on " + adsPop.site
			onClicked: { Fl.toggleIn("allowAds", adsPop.site); win.updateScripts(); if (win.curView) win.curView.reload(); }
		}
	}

	// The site as an app: its name and picture looked up, then put in the Start menu
	TopPop {
		id: appPop
		property var found: null // { name, url, scope, icon }
		property int asked: 0
		property bool again: false // the site is installed, and this page is to be another one
		function start(): void {
			found = null;
			again = false;
			open = true;
			if (!win.appHere) look();
		}
		function look(): void {
			const n = ++asked, at = win.curUrl;
			if (win.curView) win.curView.runJavaScript(win.pageSays, WebEngineScript.ApplicationWorld, r => { if (n === asked) Native.webAppLook(at, r ?? {}, n); });
		}
		function install(): void {
			if (!found) return;
			const name = appName.text.trim() || found.name;
			const id = Native.installWebApp(Object.assign({}, found, { name: name }));
			open = false;
			if (!id) { win.say("Couldn't install it: the Start menu's folder can't be written to", "", null); return; }
			win.openApp(id, null);
		}
		onOpenChanged: if (!open) asked++
		Connections {
			target: Native
			function onWebAppLooked(id, app) { if (id === appPop.asked && appPop.open) { appPop.found = app; appName.text = app.name; appName.forceActiveFocus(); appName.selectAll(); } }
		}
		Connections { target: win; function onCurUrlChanged() { appPop.open = false; } }
		readonly property bool have: win.appHere !== null && !again
		FText { text: appPop.have ? win.appHere.name + " is installed" : "Install as an app"; kind: "title"; width: parent.width }
		Row {
			visible: !appPop.have
			width: parent.width
			spacing: 14
			Rectangle {
				width: 56; height: 56; radius: 14
				color: appPop.found ? "transparent" : Fl.raised
				Image { anchors.fill: parent; source: appPop.found ? appPop.found.icon : ""; sourceSize: Qt.size(128, 128); fillMode: Image.PreserveAspectFit }
			}
			Column {
				width: parent.width - 70
				spacing: 6
				Rectangle {
					width: parent.width; height: 34; radius: 9
					color: Fl.panel2
					border.width: 1
					border.color: appName.activeFocus ? Qt.alpha(Fl.accent, 0.6) : Fl.line
					TextInput {
						id: appName
						anchors { fill: parent; leftMargin: 12; rightMargin: 12 }
						verticalAlignment: TextInput.AlignVCenter
						color: Fl.text; font.pixelSize: 14; clip: true; selectByMouse: true
						maximumLength: 60
						enabled: appPop.found !== null
						onAccepted: appPop.install()
						Text { visible: !appName.text; anchors.verticalCenter: parent.verticalCenter; text: appPop.found ? "Name" : "Looking at the site…"; color: Fl.muted; font.pixelSize: 14 }
					}
				}
				FText { width: parent.width; kind: "small"; wrapMode: Text.NoWrap; elide: Text.ElideRight; text: "Opens " + (appPop.found ? appPop.found.url.replace(/^https?:\/\/(www\.)?/, "").replace(/\/$/, "") : Fl.host(win.curUrl)) }
			}
		}
		FText {
			width: parent.width; kind: "small"
			text: appPop.have ? "It has its own window, and an icon in the Start menu." : "It gets its own window and an icon in the Start menu. You're signed in there as you are in Flare."
		}
		Row {
			anchors.right: parent.right
			spacing: 8
			Pill { text: appPop.have ? "Install this page too" : "Cancel"; onClicked: { if (!appPop.have) { appPop.open = false; return; } appPop.again = true; appPop.look(); } }
			Pill {
				text: appPop.have ? "Open it" : "Install"; primary: true
				opacity: appPop.have || appPop.found ? 1 : 0.5
				onClicked: { if (!appPop.have) { appPop.install(); return; } appPop.open = false; win.openApp(win.appHere.id, null); }
			}
		}
	}

	TopPop {
		id: darkPop
		readonly property string site: Fl.host(win.curUrl)
		Item {
			width: parent.width; height: 26
			FText { anchors.verticalCenter: parent.verticalCenter; text: "Force dark"; kind: "title" }
			Toggle { anchors.right: parent.right; on: Fl.s("dark"); onToggled: Fl.set("dark", !Fl.s("dark")) }
		}
		FText { width: parent.width; kind: "small"; text: "Light pages are shown dark: only brightness flips, colours keep their hue, and photos and videos are left alone." }
		Pill {
			visible: darkPop.site !== "" && Fl.s("dark")
			width: parent.width
			readonly property bool off: { Fl.rev; return Fl.s("darkOff").includes(darkPop.site); }
			text: off ? "Use force dark on " + darkPop.site : "Never on " + darkPop.site
			onClicked: { Fl.toggleIn("darkOff", darkPop.site); if (win.curView) win.curView.reload(); }
		}
	}

	QtObject { id: ext; property int rev: 0 }
	SidePop {
		id: extPop
		readonly property var list: { ext.rev; return open ? Native.extensions() : []; }
		FText { text: "Extensions"; kind: "title" }
		FText { visible: extPop.list.length === 0; width: parent.width; kind: "small"; text: "None yet. Open the Chrome Web Store, go to an extension and press Add to Flare in the address bar." }
		Repeater {
			model: extPop.list
			Item {
				required property var modelData
				width: parent.width
				height: 40
				Rectangle {
					id: eTile
					width: 32; height: 32; radius: 8
					anchors.verticalCenter: parent.verticalCenter
					color: Fl.pastels[Math.abs((parent.modelData.name || "?").charCodeAt(0)) % Fl.pastels.length]
					Text { anchors.centerIn: parent; text: (parent.parent.modelData.name || "?").charAt(0); color: "#14121c"; font.weight: Font.Bold }
				}
				Column {
					anchors { left: eTile.right; leftMargin: 10; right: eTools.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
					Text { width: parent.width; elide: Text.ElideRight; text: parent.parent.modelData.name; color: Fl.text; font.pixelSize: 13; font.weight: Font.DemiBold }
					Text { width: parent.width; elide: Text.ElideRight; text: parent.parent.modelData.error || parent.parent.modelData.about; color: parent.parent.modelData.error ? "#ffb380" : Fl.muted; font.pixelSize: 11 }
				}
				Row {
					id: eTools
					anchors { right: parent.right; verticalCenter: parent.verticalCenter }
					spacing: 2
					Btn {
						visible: parent.parent.modelData.popup.toString() !== "" && parent.parent.modelData.enabled
						width: 30; height: 30; icon: "open"; iconSize: 14; tint: Fl.muted; tip: "Open"
						onClicked: { extPage.url = parent.parent.modelData.popup; extPage.open = true; extPop.open = false; }
					}
					Btn { width: 30; height: 30; icon: "trash"; iconSize: 14; tint: Fl.muted; tip: "Remove"; onClicked: Native.removeExtension(parent.parent.modelData.id) }
					Toggle { anchors.verticalCenter: parent.verticalCenter; on: parent.parent.modelData.enabled; onToggled: Native.setExtensionEnabled(parent.parent.modelData.id, !on) }
				}
			}
		}
		Flow {
			width: parent.width
			spacing: 6
			Pill { text: "Chrome Web Store"; primary: true; onClicked: { extPop.open = false; win.open("https://chromewebstore.google.com/"); } }
			Pill { text: "From a file…"; onClicked: extFile.open() }
			Pill { text: "From a folder…"; onClicked: extFolder.open() }
		}
	}
	FileDialog {
		id: extFile
		title: "Add an extension"
		nameFilters: ["Extensions (*.crx *.zip)"]
		onAccepted: Native.installExtension(selectedFile.toString())
	}
	FolderDialog {
		id: extFolder
		title: "Add an unpacked extension"
		onAccepted: Native.installExtension(selectedFolder.toString())
	}
	SidePop {
		id: extPage
		property url url
		boxWidth: 380
		Rectangle {
			width: parent.width; height: 480; radius: 10; color: "white"; clip: true
			Loader {
				anchors.fill: parent
				active: extPage.open
				sourceComponent: WebEngineView { profile: win.profile; url: extPage.url }
			}
		}
	}

	Pop {
		id: wallPop
		box.x: width - box.width - 28
		box.y: height - box.height - 70
		FText { text: "Wallpaper"; kind: "title" }
		Grid {
			width: parent.width
			columns: 3
			spacing: 8
			Repeater {
				model: [{ id: "desktop", name: "Desktop" }, { id: "own", name: "Your image" }].concat(Fl.scenes)
				Rectangle {
					id: wt
					required property var modelData
					width: (parent.width - 16) / 3
					height: width * 0.62 + 24
					radius: 11
					color: Fl.panel2
					border.width: 2
					border.color: Fl.s("wall") === modelData.id ? Fl.accent : "transparent"
					clip: true
					Item {
						x: 2; y: 2; width: parent.width - 4; height: parent.height - 26
						clip: true
						Scene { anchors.fill: parent; visible: wt.modelData.sky !== undefined; scene: wt.modelData.sky ? wt.modelData : Fl.scenes[0] }
						Image {
							anchors.fill: parent
							visible: wt.modelData.id === "desktop" || (wt.modelData.id === "own" && Fl.s("ownImage") !== "")
							source: wt.modelData.id === "desktop" ? Fl.desktopWall : wt.modelData.id === "own" ? Fl.s("ownImage") : ""
							fillMode: Image.PreserveAspectCrop
							sourceSize.width: 240
							asynchronous: true
						}
						Ico { visible: wt.modelData.id === "own" && !Fl.s("ownImage"); anchors.centerIn: parent; d: Fl.icons.plus; size: 20; color: Fl.muted }
					}
					Text { anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 5 } text: wt.modelData.name; color: Fl.text; font.pixelSize: 11 }
					MouseArea {
						anchors.fill: parent
						cursorShape: Qt.PointingHandCursor
						onClicked: (wt.modelData.id === "own" && (!Fl.s("ownImage") || Fl.s("wall") === "own")) ? wallFile.open() : Fl.set("wall", wt.modelData.id)
					}
				}
			}
		}
		FText { width: parent.width; kind: "small"; text: "Desktop follows the wallpaper you pick in awl." }
	}
	FileDialog {
		id: wallFile
		title: "Pick a picture"
		nameFilters: ["Pictures (*.jpg *.jpeg *.png *.webp *.avif *.bmp)"]
		onAccepted: { Fl.st.settings.ownImage = selectedFile.toString(); Fl.set("wall", "own"); }
	}

	Pop {
		id: wsPop
		property string editing: ""
		property string pickIcon: "star"
		property string pickColor: Fl.pastels[0]
		boxWidth: 320
		box.x: 16
		box.y: 80
		function start(id: string): void {
			editing = id;
			const w = id ? Fl.wsById(id) : null;
			wsName.text = w ? w.name : "";
			pickIcon = w ? w.icon : "star";
			pickColor = w ? w.color : Fl.pastels[Fl.st.workspaces.length % Fl.pastels.length];
			open = true;
			wsName.forceActiveFocus();
		}
		function finish(): void {
			if (editing) {
				const w = Fl.wsById(editing);
				w.name = wsName.text.trim() || w.name; w.icon = pickIcon; w.color = pickColor;
				Fl.changed();
			} else Fl.createWs(wsName.text.trim() || "Workspace", pickIcon, pickColor);
			open = false;
		}
		FText { text: wsPop.editing ? "Edit workspace" : "New workspace"; kind: "title" }
		Rectangle {
			width: parent.width; height: 38; radius: 9
			color: Fl.panel2
			border.width: 1
			border.color: wsName.activeFocus ? Qt.alpha(Fl.accent, 0.6) : Fl.line
			TextInput {
				id: wsName
				anchors { fill: parent; leftMargin: 12; rightMargin: 12 }
				verticalAlignment: TextInput.AlignVCenter
				color: Fl.text; font.pixelSize: 14; clip: true; selectByMouse: true
				onAccepted: wsPop.finish()
				Text { visible: !wsName.text; anchors.verticalCenter: parent.verticalCenter; text: "Name"; color: Fl.muted; font.pixelSize: 14 }
			}
		}
		Grid {
			width: parent.width
			columns: 6
			spacing: 4
			Repeater {
				model: Object.keys(Fl.wsIcons)
				Btn {
					required property string modelData
					width: (parent.width - 20) / 6; height: 40
					path: Fl.wsIcons[modelData]
					tint: wsPop.pickColor
					border.width: 1
					border.color: wsPop.pickIcon === modelData ? Fl.accent : Fl.line
					color: wsPop.pickIcon === modelData ? Qt.alpha(Fl.accent, 0.14) : hovered ? Qt.rgba(1, 1, 1, 0.05) : "transparent"
					onClicked: wsPop.pickIcon = modelData
				}
			}
		}
		Row {
			spacing: 10
			Repeater {
				model: Fl.pastels
				Rectangle {
					required property string modelData
					width: 26; height: 26; radius: 13
					color: modelData
					border.width: wsPop.pickColor === modelData ? 3 : 0
					border.color: Fl.text
					MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: wsPop.pickColor = parent.modelData }
				}
			}
		}
		Row {
			anchors.right: parent.right
			spacing: 8
			Pill { text: "Cancel"; onClicked: wsPop.open = false }
			Pill { text: wsPop.editing ? "Save" : "Create"; primary: true; onClicked: wsPop.finish() }
		}
	}
	} // ui
}
