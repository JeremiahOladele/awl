import Quickshell
import QtQuick
import QtQuick.Effects

// The Media tab's built-in Spotify: your account in awl's own look. Home (the last songs you played),
// Search, your playlists (make new ones, add songs, play one or queue all of it) and the queue, with
// what plays along the bottom. It plays right here: Flare keeps Spotify's web player, signed in
// (flare/MusicHost.qml), and every call goes through that page as you (FlareLink.spotify), to
// Spotify's Web API; starting songs, the queue and the like need Premium. The first time, you sign
// in on Spotify's own page, which Flare lays over this tab; "the site" (globe) shows it again.
Item {
	id: root
	property bool shown: false
	property var dash: null
	readonly property bool wantsKeys: shown && phase === "ready" && !siteOpen
	// The tab grows and shrinks to what this shows: the top, the rows (with the search box or a
	// playlist's top above them), what plays. Spotify's own page gets a fixed size.
	// Spotify's own page (to sign in, or to look) gets room. While Flare starts again (Restart Flare)
	// the tab keeps the height it had.
	readonly property real fitHeight: Math.max(380, Math.min(680, head.height + 10 + (section === "search" || section === "lists" ? 62 : 10)
		+ rows.contentHeight + 10 + 10 + (drmNote.visible ? drmNote.height + 10 : 0) + bar.height))
	property real lastFit: 0
	onFitHeightChanged: if (phase === "ready" && !siteOpen) lastFit = fitHeight
	onPhaseChanged: if (phase === "ready" && !siteOpen) lastFit = fitHeight
	readonly property real wantHeight: siteOpen ? 640 : phase === "ready" ? fitHeight : phase === "starting" && lastFit > 0 ? lastFit : 440

	Binding { target: FlareLink; property: "wanted"; value: root.shown }

	// ---------------------------------------------------------------- state
	property string phase: "starting" // starting, signin, ready
	property bool siteOpen: false      // Spotify's own page laid over the tab (to sign in, or to look)
	property string section: "home"    // home, search, lists, queue
	property var me: null              // { id, display_name, product }
	property var recent: []
	property var found: ({ tracks: [], lists: [] })
	property bool searching: false
	property var lists: []
	property var openList: null        // a list row, its songs in `listSongs`
	property var listSongs: []
	property var queue: ({ now: null, next: [] })
	property var player: null          // GET /v1/me/player
	property real playerAt: 0
	property string deviceHint: ""     // the player in Flare's page, as it told Spotify
	property string note: ""
	property var drm: null             // Flare can play protected music (Widevine); null: not known yet
	property real now: Date.now()

	function say(text: string): void { note = text; noteTimer.restart(); }
	Timer { id: noteTimer; interval: 4500; onTriggered: root.note = "" }

	function ok(r: var): bool { return r && r.status >= 200 && r.status < 300; }
	// Every call: as the page, signed in. Some answers say something to you.
	function call(method: string, path: string, body: var, done: var): void {
		FlareLink.spotify(method, path, body, r => {
			r = r ?? { status: 0, error: "none" };
			if (r.status === 401 && root.phase === "ready") root.phase = "signin";
			else if (r.status === 403 && /premium/i.test(JSON.stringify(r.data ?? ""))) root.say("That needs Spotify Premium");
			else if (r.status === 404 && /device/i.test(JSON.stringify(r.data ?? ""))) root.say("Spotify's player here isn't ready yet: try again in a moment");
			else if (r.status === 429) root.say("Spotify asks to slow down: try again in a moment");
			if (done) done(r);
		});
	}

	// ---------------------------------------------------------------- signed in?
	function check(): void {
		if (!FlareLink.up) return;
		call("GET", "/v1/me", null, r => {
			if (root.ok(r) && r.data?.id) {
				const first = root.phase !== "ready";
				root.me = r.data;
				root.phase = "ready";
				if (root.siteOpen && root.signing) { root.siteOpen = false; root.signing = false; }
				if (first) root.arrive();
			} else if (r.status === 401 || r.status === 403 || r.status === 400) root.phase = "signin";
			else retry.restart(); // the page is still opening
		});
	}
	Timer { id: retry; interval: 2000; onTriggered: root.check() }
	property bool signing: false // the site is open to sign in: look every few seconds whether that's done
	Timer { interval: 3000; repeat: true; running: root.shown && root.signing && FlareLink.up; onTriggered: root.check() }
	onShownChanged: if (shown) check()
	Connections {
		target: FlareLink
		function onUpChanged() { if (FlareLink.up) { FlareLink.load("sp"); root.check(); } else { root.phase = "starting"; root.drm = null; } }
	}
	Component.onCompleted: if (FlareLink.up) { FlareLink.load("sp"); check(); }

	function arrive(): void {
		FlareLink.spotifyInfo(i => { if (i?.device) root.deviceHint = i.device; root.drm = i?.drm ?? null; });
		load(section);
		readPlayer();
	}
	Timer { // the page hadn't found out yet
		interval: 2000; repeat: true
		running: root.shown && root.phase === "ready" && root.drm === null && FlareLink.up
		onTriggered: FlareLink.spotifyInfo(i => { root.drm = i?.drm ?? null; })
	}
	function goTo(s: string): void {
		section = s;
		if (s !== "lists") openList = null;
		load(s);
		if (s === "search") Qt.callLater(() => query.take());
	}
	function load(s: string): void {
		if (phase !== "ready") return;
		if (s === "home") loadRecent();
		else if (s === "lists") loadLists();
		else if (s === "queue") loadQueue();
	}

	// ---------------------------------------------------------------- what Spotify answers, as rows
	function picture(images: var): string {
		if (!images || images.length === 0) return "";
		const small = images.filter(i => (i.width ?? 300) >= 60).sort((a, b) => (a.width ?? 300) - (b.width ?? 300));
		return (small[0] ?? images[images.length - 1]).url ?? "";
	}
	function songRow(t: var, context: string): var {
		return {
			kind: "track", id: t.id, uri: t.uri, title: t.name ?? "", sub: (t.artists ?? []).map(a => a.name).join(", "),
			album: t.album?.name ?? "", image: picture(t.album?.images), length: (t.duration_ms ?? 0) / 1000, context: context ?? ""
		};
	}
	function listRow(p: var): var {
		const count = p.tracks?.total ?? p.items?.total ?? 0;
		return {
			kind: "list", id: p.id, uri: p.uri, title: p.name ?? "", image: picture(p.images), owner: p.owner?.id ?? "",
			sub: `${count} ${count === 1 ? "song" : "songs"}` + (p.owner?.display_name ? " · " + p.owner.display_name : "")
		};
	}
	function clock(seconds: real): string {
		const s = Math.max(0, Math.floor(seconds));
		return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0");
	}

	// ---------------------------------------------------------------- reading
	function loadRecent(): void {
		call("GET", "/v1/me/player/recently-played?limit=30", null, r => {
			if (!root.ok(r)) return;
			const seen = new Set(), rows = [];
			for (const it of r.data?.items ?? []) {
				const t = it.track;
				if (!t || seen.has(t.id)) continue;
				seen.add(t.id);
				rows.push(root.songRow(t, ""));
				if (rows.length === 6) break;
			}
			root.recent = rows;
		});
	}
	function search(): void {
		const q = query.text.trim();
		if (q === "") { found = { tracks: [], lists: [] }; return; }
		searching = true;
		call("GET", "/v1/search?type=track,playlist&limit=10&q=" + encodeURIComponent(q), null, r => {
			if (q !== query.text.trim()) return; // typed on since
			root.searching = false;
			if (!root.ok(r)) return;
			root.found = {
				tracks: (r.data?.tracks?.items ?? []).filter(t => t).map(t => root.songRow(t, "")),
				lists: (r.data?.playlists?.items ?? []).filter(p => p).slice(0, 6).map(p => root.listRow(p))
			};
		});
	}
	Timer { id: searchSoon; interval: 450; onTriggered: root.search() }
	function loadLists(): void {
		call("GET", "/v1/me/playlists?limit=50", null, r => { if (root.ok(r)) root.lists = (r.data?.items ?? []).filter(p => p).map(p => root.listRow(p)); });
	}
	function openPlaylist(row: var): void {
		section = "lists";
		openList = row;
		listSongs = [];
		const read = (path, fallback) => call("GET", path, null, r => {
			if (!root.ok(r)) { if (fallback) read(fallback, ""); return; }
			if (root.openList?.id !== row.id) return;
			root.listSongs = (r.data?.items ?? []).map(i => i.track ?? i.item).filter(t => t && t.uri && t.type !== "episode").map(t => root.songRow(t, row.uri));
		});
		read(`/v1/playlists/${row.id}/tracks?limit=100`, `/v1/playlists/${row.id}/items?limit=100`);
	}
	function loadQueue(): void {
		call("GET", "/v1/me/player/queue", null, r => {
			if (!root.ok(r)) return;
			root.queue = {
				now: r.data?.currently_playing ? root.songRow(r.data.currently_playing, "") : null,
				next: (r.data?.queue ?? []).filter(t => t && t.uri).slice(0, 30).map(t => root.songRow(t, ""))
			};
		});
	}
	function readPlayer(): void {
		call("GET", "/v1/me/player", null, r => {
			if (r.status === 204) { root.player = null; return; }
			if (!root.ok(r)) return;
			root.player = r.data;
			root.playerAt = Date.now();
		});
	}
	Timer { interval: 2000; repeat: true; running: root.shown && root.phase === "ready" && !root.siteOpen; onTriggered: root.readPlayer() }
	Timer { interval: 5000; repeat: true; running: root.shown && root.phase === "ready" && root.section === "queue"; onTriggered: root.loadQueue() }
	Timer { interval: 250; repeat: true; running: root.shown && (root.player?.is_playing ?? false); onTriggered: root.now = Date.now() }
	Timer { id: soon; interval: 450; onTriggered: { root.readPlayer(); if (root.section === "queue") root.loadQueue(); } }

	// ---------------------------------------------------------------- playing (Premium)
	readonly property var song: player?.item ?? null
	readonly property real length: (song?.duration_ms ?? 0) / 1000
	readonly property real position: player ? Math.min(length, ((player.progress_ms ?? 0) + (player.is_playing ? now - playerAt : 0)) / 1000) : 0
	function ours(d: var): bool { return !!d && (d.id === deviceHint || (deviceHint === "" && /web player/i.test(d.name ?? ""))); }
	readonly property bool elsewhere: player?.device ? !ours(player.device) : false
	// Spotify's player in Flare's page, by its id
	function here(then: var): void {
		if (player?.device && ours(player.device)) { then(player.device.id); return; }
		call("GET", "/v1/me/player/devices", null, r => {
			const ds = r.data?.devices ?? [];
			const d = ds.find(x => x.id === root.deviceHint) ?? ds.find(x => /web player/i.test(x.name ?? "") && x.is_active) ?? ds.find(x => /web player/i.test(x.name ?? ""));
			if (d) then(d.id);
			else { root.say("Spotify's player here isn't ready yet: try again in a moment"); FlareLink.load("sp"); }
		});
	}
	function play(row: var): void {
		here(id => call("PUT", "/v1/me/player/play?device_id=" + id,
			row.context ? { context_uri: row.context, offset: { uri: row.uri } } : { uris: [row.uri] }, r => soon.restart()));
	}
	function playAll(list: var): void { here(id => call("PUT", "/v1/me/player/play?device_id=" + id, { context_uri: list.uri }, r => soon.restart())); }
	function enqueue(rows: var): void {
		if (rows.length === 0) return;
		here(id => {
			let i = 0, failed = 0;
			const next = () => {
				if (i >= rows.length) {
					root.say(failed ? "Some songs couldn't be queued" : rows.length === 1 ? "Added to the queue" : `${rows.length} songs added to the queue`);
					soon.restart();
					return;
				}
				const row = rows[i++];
				call("POST", `/v1/me/player/queue?device_id=${id}&uri=${encodeURIComponent(row.uri)}`, null, r => { if (!root.ok(r)) failed++; next(); });
			};
			next();
		});
	}
	function addTo(list: var, row: var): void {
		const put = (path, fallback) => call("POST", path, { uris: [row.uri] }, r => {
			if (root.ok(r)) { root.say(`Added to ${list.title}`); if (root.openList?.id === list.id) root.openPlaylist(list); return; }
			if (fallback && (r.status === 404 || r.status === 405)) put(fallback, "");
			else root.say(`Couldn't add it to ${list.title}`);
		});
		put(`/v1/playlists/${list.id}/tracks`, `/v1/playlists/${list.id}/items`);
	}
	function makeList(name: string, row: var): void {
		const body = { name: name, public: false, description: "Made in awl" };
		const done = r => {
			if (!root.ok(r)) { root.say("Couldn't make the playlist"); return; }
			const made = root.listRow(r.data);
			root.say(`Made ${made.title}`);
			if (row) root.addTo(made, row);
			root.loadLists();
		};
		call("POST", "/v1/me/playlists", body, r => {
			if ((r.status === 404 || r.status === 405) && root.me?.id) call("POST", `/v1/users/${encodeURIComponent(root.me.id)}/playlists`, body, done);
			else done(r);
		});
	}
	function toggle(): void {
		if (player?.is_playing) call("PUT", "/v1/me/player/pause", null, r => soon.restart());
		else if (player?.device) call("PUT", "/v1/me/player/play", null, r => soon.restart());
		else here(id => call("PUT", "/v1/me/player/play?device_id=" + id, null, r => soon.restart()));
		if (player) { player.is_playing = !player.is_playing; player.progress_ms = position * 1000; playerAt = Date.now(); playerChanged(); }
	}
	function skip(forward: bool): void { call("POST", forward ? "/v1/me/player/next" : "/v1/me/player/previous", null, r => soon.restart()); }
	function seek(seconds: real): void {
		call("PUT", "/v1/me/player/seek?position_ms=" + Math.round(seconds * 1000), null, r => soon.restart());
		if (player) { player.progress_ms = seconds * 1000; playerAt = Date.now(); playerChanged(); }
	}
	property real wantVolume: -1
	Timer { id: volumeSoon; interval: 200; onTriggered: root.call("PUT", "/v1/me/player/volume?volume_percent=" + Math.round(root.wantVolume * 100), null, r => root.soon.restart()) }
	function setVolume(v: real): void {
		wantVolume = v;
		volumeSoon.restart();
		if (player?.device) { player.device.volume_percent = Math.round(v * 100); playerChanged(); }
	}
	function setShuffle(on: bool): void { call("PUT", "/v1/me/player/shuffle?state=" + on, null, r => soon.restart()); }
	function cycleRepeat(): void {
		const to = ({ off: "context", context: "track", track: "off" })[player?.repeat_state ?? "off"] ?? "off";
		call("PUT", "/v1/me/player/repeat?state=" + to, null, r => soon.restart());
	}
	function playHere(): void { here(id => call("PUT", "/v1/me/player", { device_ids: [id], play: true }, r => soon.restart())); }

	// ---------------------------------------------------------------- the look
	component Label: Text {
		color: Theme.text
		textFormat: Text.PlainText
		elide: Text.ElideRight
		font.pixelSize: 13
	}
	component Card: Rectangle {
		radius: 20
		color: Qt.alpha(Theme.text, 0.065)
	}
	// A picture with rounded corners (songs' covers and playlists')
	component Cover: Item {
		property string url
		property real round: 8
		Rectangle { anchors.fill: parent; radius: parent.round; color: Qt.alpha(Theme.text, 0.1) }
		Icon { visible: pic.status !== Image.Ready; anchors.centerIn: parent; name: "music"; size: parent.width * 0.4; color: Theme.textDim }
		Image {
			id: pic
			anchors.fill: parent
			visible: false
			source: parent.url
			sourceSize: Qt.size(128, 128)
			fillMode: Image.PreserveAspectCrop
			asynchronous: true
		}
		Rectangle { id: coverMask; anchors.fill: parent; radius: parent.round; visible: false; layer.enabled: true }
		MultiEffect { anchors.fill: parent; visible: pic.status === Image.Ready; source: pic; maskEnabled: true; maskSource: coverMask }
	}
	component Badge: Rectangle {
		width: 26; height: 26; radius: 13
		color: "#1ed760"
		Icon { anchors.centerIn: parent; name: "music"; size: 14; color: "#0b0b0b" }
	}

	// ---- Top: the mark, the parts, the site, where it comes from ----
	Item {
		id: head
		anchors { left: parent.left; right: parent.right; top: parent.top }
		height: 46
		Row {
			id: mark
			anchors.verticalCenter: parent.verticalCenter
			spacing: 10
			Badge { anchors.verticalCenter: parent.verticalCenter }
			Label { anchors.verticalCenter: parent.verticalCenter; text: "Spotify"; font { pixelSize: 17; weight: Font.DemiBold } }
		}
		Row {
			id: parts
			visible: root.phase === "ready" && !root.siteOpen
			anchors { left: mark.right; leftMargin: 22; verticalCenter: parent.verticalCenter }
			spacing: 4
			Repeater {
				model: [{ id: "home", name: "Home", icon: "home" }, { id: "search", name: "Search", icon: "search" },
					{ id: "lists", name: "Playlists", icon: "list" }, { id: "queue", name: "Queue", icon: "history" }]
				Rectangle {
					required property var modelData
					readonly property bool on: root.section === modelData.id
					width: partRow.width + 26
					height: 36
					radius: 18
					color: on ? Qt.alpha(Theme.slider, 0.45) : Qt.alpha(Theme.text, partArea.containsMouse ? 0.1 : 0)
					Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
					Row {
						id: partRow
						anchors.centerIn: parent
						spacing: 7
						Icon { anchors.verticalCenter: parent.verticalCenter; name: parent.parent.modelData.icon; size: 15 }
						Label { anchors.verticalCenter: parent.verticalCenter; text: parent.parent.modelData.name; font { pixelSize: 13; weight: Font.DemiBold } }
					}
					MouseArea { id: partArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.goTo(parent.modelData.id) }
				}
			}
		}
		// While the site is open: what to do there, and back
		Row {
			visible: root.siteOpen
			anchors { left: mark.right; leftMargin: 22; verticalCenter: parent.verticalCenter }
			spacing: 12
			Label {
				anchors.verticalCenter: parent.verticalCenter
				text: root.signing ? "Sign in on Spotify's page below. awl carries on by itself once you're in." : "Spotify's own page"
				color: Theme.textDim
			}
			PillButton {
				anchors.verticalCenter: parent.verticalCenter
				height: 32
				text: root.signing ? "Cancel" : "Back"
				onClicked: { root.siteOpen = false; root.signing = false; root.check(); }
			}
		}
		Row {
			anchors { right: pick.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
			spacing: 8
			Label {
				anchors.verticalCenter: parent.verticalCenter
				visible: root.phase === "ready" && !root.siteOpen
				text: root.me?.display_name ?? ""
				color: Theme.textDim
			}
			RoundIcon {
				id: siteButton
				width: 38; height: 38
				icon: "globe"
				iconSize: 16
				lit: root.siteOpen
				usable: FlareLink.up
				onClicked: { root.siteOpen = !root.siteOpen; root.signing = false; }
				Tip { visible: siteButton.hovered; text: root.siteOpen ? "Back to awl's look" : "Spotify's own page" }
			}
		}
		SourcePick {
			id: pick
			anchors { right: parent.right; rightMargin: 46; verticalCenter: parent.verticalCenter }
			width: 200
			height: 42
			up: false
			room: root.height - 60
			listWidth: 300
		}
		CloseBuiltIn { anchors { right: parent.right; verticalCenter: parent.verticalCenter } }
	}

	// ---- Spotify's own page, laid over the rest by Flare ----
	WebSpot {
		id: site
		site: "sp"
		visible: root.siteOpen
		anchors { left: parent.left; right: parent.right; top: head.bottom; topMargin: 10; bottom: parent.bottom }
		active: root.siteOpen && root.shown && (root.dash?.still ?? false) && FlareLink.up && !pick.open
		waiting: FlareLink.up ? "Opening Spotify…" : "Starting Flare…"
	}

	// ---- Not ready yet, or not signed in ----
	Card {
		visible: !root.siteOpen && root.phase !== "ready"
		anchors { left: parent.left; right: parent.right; top: head.bottom; topMargin: 10; bottom: parent.bottom }
		Column {
			anchors.centerIn: parent
			width: Math.min(parent.width - 60, 440)
			spacing: 10
			Rectangle {
				anchors.horizontalCenter: parent.horizontalCenter
				width: 56; height: 56; radius: 28
				color: "#1ed760"
				opacity: root.phase === "starting" ? 0.5 + 0.5 * Math.abs(Math.sin(root.pulse)) : 1
				Icon { anchors.centerIn: parent; name: "music"; size: 28; color: "#0b0b0b" }
			}
			Label {
				width: parent.width
				horizontalAlignment: Text.AlignHCenter
				text: root.phase === "starting" ? "Opening Spotify…" : "Sign in to Spotify"
				font { pixelSize: 18; weight: Font.DemiBold }
			}
			Label {
				width: parent.width
				horizontalAlignment: Text.AlignHCenter
				wrapMode: Text.Wrap
				text: root.phase === "starting" ? "Flare keeps Spotify's player for awl; it's starting."
					: "Spotify's sign-in page opens right here. Sign in once and you stay signed in (Flare keeps it, like the music panel)."
				color: Theme.textDim
			}
			PillButton {
				anchors.horizontalCenter: parent.horizontalCenter
				visible: root.phase === "signin"
				height: 36
				text: "Sign in"
				onClicked: { root.signing = true; root.siteOpen = true; }
			}
		}
	}
	property real pulse: 0
	NumberAnimation on pulse { running: root.shown && root.phase === "starting"; from: 0; to: Math.PI; duration: 1200; loops: Animation.Infinite }

	// ================================================================ signed in
	Item {
		id: body
		visible: root.phase === "ready" && !root.siteOpen
		anchors { left: parent.left; right: parent.right; top: head.bottom; topMargin: 10; bottom: drmNote.visible ? drmNote.top : bar.top; bottomMargin: 10 }

		Card {
			anchors.fill: parent

			// ---- Search box ----
			Field {
				id: query
				visible: root.section === "search"
				anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
				height: 40
				icon: "search"
				hint: "Songs, artists or playlists"
				onTextChanged: searchSoon.restart()
				onAccepted: { searchSoon.stop(); root.search(); }
			}

			// ---- A playlist's top: back, its name, play, queue it all ----
			Item {
				id: listHead
				visible: root.section === "lists"
				anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
				height: 40
				RoundIcon {
					id: listBack
					visible: root.openList !== null
					anchors.verticalCenter: parent.verticalCenter
					width: 36; height: 36
					icon: "left"
					iconSize: 15
					onClicked: { root.openList = null; root.loadLists(); }
				}
				Label {
					anchors { left: root.openList ? listBack.right : parent.left; leftMargin: root.openList ? 10 : 4; right: listButtons.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
					text: root.openList ? root.openList.title : "Your playlists"
					font { pixelSize: 16; weight: Font.DemiBold }
				}
				Row {
					id: listButtons
					anchors { right: parent.right; verticalCenter: parent.verticalCenter }
					spacing: 8
					PillButton { visible: root.openList !== null; height: 34; text: "Play"; onClicked: root.playAll(root.openList) }
					PillButton { visible: root.openList !== null; height: 34; text: "Queue all"; onClicked: root.enqueue(root.listSongs) }
					PillButton { visible: root.openList === null && !naming.visible; height: 34; text: "New playlist"; onClicked: { naming.visible = true; newName.text = ""; newName.take(); } }
					Row {
						id: naming
						visible: false
						spacing: 8
						Field {
							id: newName
							width: 220
							height: 34
							hint: "Its name"
							onAccepted: if (text.trim() !== "") { root.makeList(text.trim(), null); naming.visible = false; }
						}
						PillButton { height: 34; text: "Make"; onClicked: if (newName.text.trim() !== "") { root.makeList(newName.text.trim(), null); naming.visible = false; } }
						PillButton { height: 34; text: "Cancel"; onClicked: naming.visible = false }
					}
				}
			}

			// ---- Home, the results, the playlists, a playlist's songs, the queue: one list of rows ----
			ListView {
				id: rows
				anchors {
					left: parent.left; right: parent.right; bottom: parent.bottom
					top: root.section === "search" ? query.bottom : root.section === "lists" ? listHead.bottom : parent.top
					margins: 10; topMargin: root.section === "search" || root.section === "lists" ? 8 : 10
				}
				clip: true
				boundsBehavior: Flickable.StopAtBounds
				model: {
					const head = (t) => ({ kind: "head", title: t });
					const empty = (t) => ({ kind: "empty", title: t });
					if (root.section === "home")
						return [head("Recently played")].concat(root.recent.length ? root.recent : [empty("Nothing played yet")]);
					if (root.section === "search") {
						if (query.text.trim() === "") return [empty("Find songs and playlists on Spotify")];
						if (root.searching && root.found.tracks.length === 0) return [empty("Looking…")];
						const out = [];
						if (root.found.tracks.length) out.push(head("Songs"), ...root.found.tracks);
						if (root.found.lists.length) out.push(head("Playlists"), ...root.found.lists);
						return out.length ? out : [empty("Nothing found")];
					}
					if (root.section === "lists") {
						if (root.openList) return root.listSongs.length ? root.listSongs : [empty("No songs in it yet")];
						return root.lists.length ? root.lists : [empty("No playlists yet")];
					}
					const out = [head("Playing now"), root.queue.now ?? empty("Nothing")];
					out.push(head("Next up"));
					return out.concat(root.queue.next.length ? root.queue.next : [empty("Nothing queued: add songs with the queue button on any song")]);
				}
				delegate: Item {
					id: line
					required property var modelData
					required property int index
					readonly property string kind: modelData.kind
					readonly property bool playingNow: kind === "track" && root.song?.id === modelData.id
					width: rows.width
					height: kind === "head" ? 34 : kind === "empty" ? 44 : 54
					// The whole row, its buttons too: a MouseArea's hover goes to whichever button is on top,
					// and the buttons hid (and the click fell through to the row, playing the song)
					HoverHandler { id: rowHover }

					Label {
						visible: line.kind === "head" || line.kind === "empty"
						x: 8
						anchors.verticalCenter: parent.verticalCenter
						width: parent.width - 16
						text: line.modelData.title
						color: line.kind === "head" ? Theme.text : Theme.textDim
						font { pixelSize: line.kind === "head" ? 15 : 13; weight: line.kind === "head" ? Font.DemiBold : Font.Normal }
					}
					Rectangle {
						visible: line.kind === "track" || line.kind === "list"
						anchors.fill: parent
						radius: 12
						color: Qt.alpha(Theme.text, rowHover.hovered ? 0.08 : line.playingNow ? 0.05 : 0)
						MouseArea {
							id: lineArea
							anchors.fill: parent
							hoverEnabled: true
							cursorShape: Qt.PointingHandCursor
							onClicked: line.kind === "track" ? root.play(line.modelData) : root.openPlaylist(line.modelData)
						}
						Cover { id: cover; x: 8; anchors.verticalCenter: parent.verticalCenter; width: 40; height: 40; url: line.modelData.image ?? "" }
						Column {
							anchors { left: cover.right; leftMargin: 12; right: tail.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
							Label {
								width: parent.width
								text: line.modelData.title ?? ""
								color: line.playingNow ? Theme.slider : Theme.text
								font { pixelSize: 14; weight: Font.DemiBold }
							}
							Label {
								width: parent.width
								text: (line.modelData.sub ?? "") + (line.modelData.album ? " · " + line.modelData.album : "")
								color: Theme.textDim
								font.pixelSize: 12
							}
						}
						Row {
							id: tail
							anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
							spacing: 6
							RoundIcon {
								visible: line.kind === "track" && (rowHover.hovered || hovered)
								anchors.verticalCenter: parent.verticalCenter
								width: 32; height: 32
								icon: "history"
								iconSize: 14
								onClicked: root.enqueue([line.modelData])
								Tip { visible: parent.hovered; text: "Add to the queue" }
							}
							RoundIcon {
								id: plus
								visible: line.kind === "track" && (rowHover.hovered || hovered || adding.row === line.modelData)
								anchors.verticalCenter: parent.verticalCenter
								width: 32; height: 32
								icon: "plus"
								iconSize: 14
								onClicked: adding.open(line.modelData, plus)
								Tip { visible: parent.hovered; text: "Add to a playlist" }
							}
							Label {
								anchors.verticalCenter: parent.verticalCenter
								visible: line.kind === "track"
								width: 42
								horizontalAlignment: Text.AlignRight
								text: root.clock(line.modelData.length ?? 0)
								color: Theme.textDim
								font { pixelSize: 12; features: ({ "tnum": 1 }) }
							}
							Icon { visible: line.kind === "list"; anchors.verticalCenter: parent.verticalCenter; name: "right"; size: 14; color: Theme.textDim }
						}
					}
				}
			}
		}
	}

	// ---- Add a song to a playlist: yours, or a new one ----
	Rectangle {
		id: adding
		property var row: null
		visible: row !== null
		z: 20
		width: 280
		height: Math.min(addColumn.height + 16, root.height - 40)
		radius: 18
		color: Theme.deep
		border { width: 1; color: Qt.alpha(Theme.text, 0.1) }
		clip: true
		function open(r: var, at: Item): void {
			if (root.lists.length === 0) root.loadLists();
			row = r;
			const p = at.mapToItem(root, at.width, at.height);
			x = Math.max(0, Math.min(root.width - width, p.x - width));
			y = Math.min(p.y + 6, root.height - height - 10);
			addName.text = "";
		}
		Flickable {
			anchors { fill: parent; margins: 8 }
			contentHeight: addColumn.height
			boundsBehavior: Flickable.StopAtBounds
			Column {
				id: addColumn
				width: parent.width
				spacing: 2
				Label { x: 6; height: 26; verticalAlignment: Text.AlignVCenter; text: "Add “" + (adding.row?.title ?? "") + "” to"; color: Theme.textDim; width: parent.width - 12 }
				Field {
					id: addName
					width: parent.width
					height: 36
					hint: "A new playlist: its name"
					onAccepted: if (text.trim() !== "") { root.makeList(text.trim(), adding.row); adding.row = null; }
				}
				Repeater {
					model: root.lists.filter(l => l.owner === (root.me?.id ?? ""))
					Rectangle {
						required property var modelData
						width: addColumn.width
						height: 40
						radius: 10
						color: Qt.alpha(Theme.text, toArea.containsMouse ? 0.1 : 0)
						Label { x: 10; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 20; text: parent.modelData.title }
						MouseArea {
							id: toArea
							anchors.fill: parent
							hoverEnabled: true
							cursorShape: Qt.PointingHandCursor
							onClicked: { root.addTo(parent.modelData, adding.row); adding.row = null; }
						}
					}
				}
			}
		}
	}

	// ---- Flare can't play Spotify's protected music: how to get Widevine ----
	Card {
		id: drmNote
		visible: root.phase === "ready" && !root.siteOpen && root.drm === false
		anchors { left: parent.left; right: parent.right; bottom: bar.top; bottomMargin: 10 }
		height: Math.max(drmText.implicitHeight, 34) + 24
		Label {
			id: drmText
			anchors { left: parent.left; leftMargin: 16; right: restartFlare.left; rightMargin: 14; verticalCenter: parent.verticalCenter }
			wrapMode: Text.Wrap
			color: Theme.textDim
			text: "Spotify can't play in Flare yet: it needs Widevine, Google's player for protected music. "
				+ "In Firefox's settings, turn on “Play DRM-controlled content”, play a song on open.spotify.com there once, then restart Flare."
		}
		PillButton {
			id: restartFlare
			anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
			height: 34
			text: "Restart Flare"
			onClicked: FlareLink.restart()
			Tip { visible: restartFlare.hovered; text: "Flare closes and starts again; its tabs come back" }
		}
	}

	// ================================================================ what plays
	Card {
		id: bar
		visible: root.phase === "ready" && !root.siteOpen
		anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
		height: 84

		Cover { id: barCover; x: 14; anchors.verticalCenter: parent.verticalCenter; width: 56; height: 56; round: 12; url: root.song ? root.picture(root.song.album?.images) : "" }
		Column {
			anchors { left: barCover.right; leftMargin: 12; right: middle.left; rightMargin: 14; verticalCenter: parent.verticalCenter }
			Label { width: parent.width; text: root.song?.name ?? "Nothing playing"; font { pixelSize: 15; weight: Font.DemiBold } }
			Label { width: parent.width; text: root.song ? (root.song.artists ?? []).map(a => a.name).join(", ") : "Pick a song above"; color: Theme.textDim }
			Label {
				width: parent.width
				visible: root.elsewhere
				text: "On " + (root.player?.device?.name ?? "another device")
				color: Theme.slider
				font.pixelSize: 12
			}
		}

		Column {
			id: middle
			anchors.centerIn: parent
			width: Math.min(400, parent.width * 0.42)
			spacing: 2
			Row {
				anchors.horizontalCenter: parent.horizontalCenter
				spacing: 6
				RoundIcon { anchors.verticalCenter: parent.verticalCenter; width: 32; height: 32; icon: "shuffle"; iconSize: 14; usable: root.player !== null; lit: root.player?.shuffle_state ?? false; onClicked: root.setShuffle(!(root.player?.shuffle_state ?? false)) }
				RoundIcon { anchors.verticalCenter: parent.verticalCenter; width: 36; height: 36; icon: "prev"; iconSize: 15; usable: root.player !== null; onClicked: root.skip(false) }
				Rectangle {
					width: 60; height: 38; radius: 19
					color: Qt.lighter(Theme.slider, toggleArea.pressed ? 0.9 : toggleArea.containsMouse ? 1.12 : 1)
					Icon { anchors.centerIn: parent; name: root.player?.is_playing ? "pause" : "play"; size: 17; stroke: 2.4; color: Theme.ink; fill: root.player?.is_playing ? "transparent" : Theme.ink }
					MouseArea { id: toggleArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.toggle() }
				}
				RoundIcon { anchors.verticalCenter: parent.verticalCenter; width: 36; height: 36; icon: "next"; iconSize: 15; usable: root.player !== null; onClicked: root.skip(true) }
				RoundIcon {
					anchors.verticalCenter: parent.verticalCenter
					width: 32; height: 32
					icon: root.player?.repeat_state === "track" ? "repeatone" : "repeat"
					iconSize: 14
					usable: root.player !== null
					lit: (root.player?.repeat_state ?? "off") !== "off"
					onClicked: root.cycleRepeat()
				}
			}
			Item {
				width: parent.width
				height: 24
				Label { id: barAt; anchors.verticalCenter: parent.verticalCenter; width: 38; text: root.song ? root.clock(barWave.dragging ? barWave.preview * root.length : root.position) : "--:--"; color: Theme.textDim; font { pixelSize: 11; features: ({ "tnum": 1 }) } }
				Wave {
					id: barWave
					anchors { left: barAt.right; right: barTotal.left; leftMargin: 4; rightMargin: 6; verticalCenter: parent.verticalCenter }
					height: 24
					value: root.length > 0 ? Math.min(1, root.position / root.length) : 0
					moving: (root.player?.is_playing ?? false) && root.shown
					usable: root.length > 0
					onPicked: share => root.seek(share * root.length)
				}
				Label {
					id: barTotal
					anchors { right: parent.right; verticalCenter: parent.verticalCenter }
					width: 38
					horizontalAlignment: Text.AlignRight
					text: root.song ? root.clock(root.length) : "--:--"
					color: Theme.textDim
					font { pixelSize: 11; features: ({ "tnum": 1 }) }
				}
			}
		}

		LyricsToggle {
			anchors { right: volumeColumn.left; rightMargin: 14; verticalCenter: parent.verticalCenter }
			width: 32; height: 32
		}
		Column {
			id: volumeColumn
			anchors { right: parent.right; rightMargin: 18; verticalCenter: parent.verticalCenter }
			width: 150
			spacing: 6
			Item {
				width: parent.width
				height: 20
				Icon { id: speaker; anchors.verticalCenter: parent.verticalCenter; name: (root.player?.device?.volume_percent ?? 1) === 0 ? "mute" : "speaker"; size: 16 }
				LineSlider {
					anchors { left: speaker.right; leftMargin: 8; right: parent.right; verticalCenter: parent.verticalCenter }
					height: 6
					bar: true
					usable: root.player?.device !== undefined && root.player?.device !== null
					value: (root.player?.device?.volume_percent ?? 0) / 100
					onMoved: v => root.setVolume(v)
				}
			}
			PillButton {
				visible: root.elsewhere
				anchors.right: parent.right
				height: 28
				text: "Play here"
				onClicked: root.playHere()
			}
		}
	}

	// A short message: what happened, or what went wrong
	Rectangle {
		visible: root.note !== ""
		z: 25
		anchors { horizontalCenter: parent.horizontalCenter; bottom: bar.top; bottomMargin: 18 }
		width: noteText.implicitWidth + 32
		height: 36
		radius: 18
		color: Theme.deep
		border { width: 1; color: Qt.alpha(Theme.text, 0.12) }
		Label { id: noteText; anchors.centerIn: parent; text: root.note }
	}

	// A click elsewhere closes the lists that are open
	TapHandler {
		enabled: pick.open || adding.visible
		onTapped: point => {
			if (pick.open && !pick.holds(root, point.position.x, point.position.y)) pick.close();
			if (adding.visible) {
				const q = adding.mapFromItem(root, point.position.x, point.position.y);
				if (q.x < 0 || q.y < 0 || q.x > adding.width || q.y > adding.height) adding.row = null;
			}
		}
	}
}
