import Quickshell
import Quickshell.Hyprland
import Quickshell.Services.Mpris
import Quickshell.Services.Notifications
import QtQuick
import QtQuick.Effects

// The island: a drop of glass on the screen in use, for what is playing and for notifications.
// It hangs off a border (the top one, in the middle, unless moved) or floats free, over every app.
//
// It comes as a dot that grows a little, then a bigger circle round it, which then stretches into a
// pill; only then do the picture and buttons show.
//
// Playing: the track's picture, then back, play/pause and forward. Hovering the picture puts the
// track's name in place of the buttons. A click on the picture goes to the app it plays in; a
// triple click hides the island for that track (another track, or the same one started over,
// brings it back). Paused, it goes after five seconds (or once the pointer leaves it), and comes back
// when it plays again. While the app it plays in is in front, it stays away:
// that app has its own controls.
//
// Lex (Voice.qml) comes before both: while it listens and thinks, and for a few seconds after, the
// island shows its drop of water, what it heard and what it did. A click hides it (and stops Lex).
//
// A notification takes its place for a moment: the app's icon and name. Hovered, it grows (away from
// its border) to show the notification, and stays while the cursor is on it; a click opens the side
// panel's Notifications, × dismisses it. Which ones come in gaming mode is picked in Config › Gaming (Notifs).
//
// Dragged, it moves: near a border it holds on to it, elsewhere it floats, either way snapping to a
// grid (shown while dragging). Hold Ctrl while dragging to place it freely. Its size, speed, turn,
// place and what it shows are in Config › Island (Settings.island*).
Item {
	id: root
	anchors.fill: parent // laid out over the whole screen; only the pill itself takes the cursor
	required property string screenName
	property var shown: ({ l: 1, t: 1, r: 1, b: 1 }) // how far each border is out
	property bool fullscreen: false                   // a full screen app is in front
	property var blockers: []                         // shapes of what is open: it keeps out of their way
	signal opened                                     // a notification was clicked

	// ================================================================ What it shows
	readonly property bool here: (Hyprland.focusedMonitor?.name ?? screenName) === screenName
	// not while Clipper records with notifications kept out (they wait in the side panel)
	readonly property var realNote: Settings.islandNotes && Notifs.latest && !Ui.sideScreen && !(Clipper.capturing && ClipSettings.get("hideNotes")) ? Notifs.latest : null
	readonly property var player: Settings.islandMedia ? Media.shown : null
	// The app it plays in is in front: that has its own controls
	readonly property bool inFront: player !== null && Media.playsIn(player, Hyprland.activeToplevel)
	readonly property bool mediaHere: player !== null && !inFront && !Mode.musicOff
	// A sample, while its looks are being changed in Config
	property bool demoOn: false
	readonly property var demoNote: ({ demo: true, appName: "Island", summary: "This is the island",
		body: "What's playing and notifications show here. Drag it to move it; hold Ctrl while dragging to place it freely." })
	readonly property var shownNote: realNote ?? (demoOn ? demoNote : null)
	// Lex: listening, thinking, or just done (a few seconds, to read what it did)
	readonly property bool lexBusy: Voice.state !== "idle"
	property bool lexLingering: false
	readonly property bool lexOn: lexBusy || lexLingering
	Connections {
		target: Voice
		function onSaid() { root.lexLingering = true; lexLinger.restart(); }
	}
	Timer { id: lexLinger; interval: 4500; onTriggered: over.hovered ? restart() : root.lexLingering = false }
	// What it shows: "lex", "note", "media" or "" (nothing: it goes away). Being dragged, it keeps what it has.
	readonly property string mode: dragging ? showing
		: !here ? "" : lexOn ? "lex" : blocked ? "" : realNote ? "note" : mediaHere ? "media" : demoOn ? "note" : ""
	// Music stays out for as long as it plays: over a full screen app, and in gaming mode, that's on a plain
	// backing, or the blur behind its glass would keep the graphics chip working all that time (Frame.qml)
	// A notification in gaming mode is on one too: a game is moving behind it.
	readonly property bool solid: showing === "media" && (fullscreen || Mode.blurOff) || showing === "note" && Mode.blurOff
	// Still drawn while it folds away
	property string showing: ""
	property var lastNote: null
	property var lastPlayer: null
	onShownNoteChanged: if (shownNote) lastNote = shownNote
	onPlayerChanged: if (player) lastPlayer = player

	function demo(): void { demoOn = true; demoEnd.restart(); }
	Timer { id: demoEnd; interval: 4500; onTriggered: over.hovered ? restart() : root.demoOn = false }
	Connections {
		target: Ui
		function onIslandDemo() { root.demo(); }
	}
	// Its looks changed (in Config): show it, and a new speed from the start
	readonly property string looks: [Settings.islandSize, Settings.islandSpeed, Settings.islandTurn].join()
	property string looksWere: ""
	onLooksChanged: {
		if (looksWere !== "" && looksWere !== looks) {
			if (looksWere.split(",")[1] !== looks.split(",")[1] && phase !== 0) replay();
			demo();
		}
		looksWere = looks;
	}

	// ================================================================ Shape
	readonly property real tall: 40 // folded, before its size
	readonly property bool noteOpen: showing === "note" && over.hovered
	// The track's name shows while the picture is pointed at, and stays while the pointer is anywhere
	// on the island: widening moves the picture out from under it, which would otherwise hide the
	// name, shrink the island, put the picture back under the pointer, and round again.
	property bool titleHeld: false
	readonly property bool titled: showing === "media" && (artHover.hovered || titleHeld)
	Connections {
		target: artHover
		function onHoveredChanged() { if (artHover.hovered) { root.titleHeld = true; titleLetGo.stop(); } }
	}
	// let go once the pointer has been off the island for a moment (not on a flicker while it resizes)
	Timer { id: titleLetGo; interval: 350; onTriggered: root.titleHeld = false }
	onShowingChanged: titleHeld = false
	readonly property real wantW: showing === "lex"
		? Math.max(200, Math.min(420, Math.ceil(Math.max(lexLine1.implicitWidth, lexLine2.visible ? lexLine2.implicitWidth : 0)) + 64))
		: showing === "note"
		? (noteOpen ? 380 : Math.max(150, Math.min(300, 44 + appName.implicitWidth + 18)))
		: titled ? Math.max(170, Math.min(340, 45 + Math.max(trackName.implicitWidth, trackBy.implicitWidth) + 16)) : 170
	readonly property real wantH: noteOpen ? tall + words.height + 16 : tall

	// Its own speed, on top of awl's
	function ms(duration: real): int { return Theme.ms(duration) / Math.max(0.1, Settings.islandSpeed); }

	property int phase: 0      // 0 away, 1 coming, 2 out, 3 going
	property real w: 0         // size along and across, before turning and scaling
	property real h: 0
	property real dot: 0       // the dot it starts from
	property real fill: 0      // how much of what's inside shows
	onWantWChanged: if (phase === 2) fit.restart()
	onWantHChanged: if (phase === 2) fit.restart()
	onModeChanged: settle()
	Component.onCompleted: { looksWere = looks; settle(); }
	function settle(): void {
		if (mode !== "") {
			showing = mode;
			if (mode === "note") lastNote = shownNote; else if (mode === "media") lastPlayer = player;
			if (phase === 0) { phase = 1; coming.restart(); }
			else if (phase === 3) { going.stop(); phase = 2; fit.restart(); fillIn.restart(); }
		} else if (phase === 1 || phase === 2) {
			coming.stop();
			fit.stop();
			fillIn.stop();
			phase = 3;
			going.restart();
		}
	}
	// From nothing again (its speed changed)
	function replay(): void {
		coming.stop(); fit.stop(); fillIn.stop(); going.stop();
		w = 0; h = 0; dot = 0; fill = 0; phase = 0;
		settle();
	}
	SequentialAnimation {
		id: coming
		ScriptAction { script: { root.w = 0; root.h = 0; root.dot = 0; root.fill = 0; } }
		// a dot
		ParallelAnimation {
			NumberAnimation { target: root; property: "w"; to: 16; duration: root.ms(170); easing.type: Easing.OutCubic }
			NumberAnimation { target: root; property: "h"; to: 16; duration: root.ms(170); easing.type: Easing.OutCubic }
			NumberAnimation { target: root; property: "dot"; to: 6; duration: root.ms(170); easing.type: Easing.OutCubic }
		}
		// that grows a little
		NumberAnimation { target: root; property: "dot"; to: 9; duration: root.ms(150); easing.type: Easing.OutBack }
		// a bigger circle round it
		ParallelAnimation {
			NumberAnimation { target: root; property: "w"; to: root.tall; duration: root.ms(240); easing { type: Easing.OutBack; overshoot: 1.8 } }
			NumberAnimation { target: root; property: "h"; to: root.tall; duration: root.ms(240); easing { type: Easing.OutBack; overshoot: 1.8 } }
		}
		PauseAnimation { duration: root.ms(70) }
		// which stretches into the pill
		ParallelAnimation {
			NumberAnimation { target: root; property: "w"; to: root.wantW; duration: root.ms(320); easing.type: Easing.OutCubic }
			NumberAnimation { target: root; property: "dot"; to: 0; duration: root.ms(200); easing.type: Easing.InCubic }
		}
		ScriptAction { script: { root.phase = 2; fit.restart(); } }
		NumberAnimation { target: root; property: "fill"; to: 1; duration: root.ms(180) }
	}
	ParallelAnimation {
		id: fit
		NumberAnimation { target: root; property: "w"; to: root.wantW; duration: root.ms(300); easing.type: Easing.OutCubic }
		NumberAnimation { target: root; property: "h"; to: root.wantH; duration: root.ms(300); easing.type: Easing.OutCubic }
	}
	NumberAnimation { id: fillIn; target: root; property: "fill"; to: 1; duration: root.ms(150) }
	SequentialAnimation {
		id: going
		NumberAnimation { target: root; property: "fill"; to: 0; duration: root.ms(110) }
		ParallelAnimation {
			NumberAnimation { target: root; property: "w"; to: root.tall; duration: root.ms(220); easing.type: Easing.InOutCubic }
			NumberAnimation { target: root; property: "h"; to: root.tall; duration: root.ms(220); easing.type: Easing.InOutCubic }
		}
		ParallelAnimation {
			NumberAnimation { target: root; property: "w"; to: 0; duration: root.ms(200); easing.type: Easing.InCubic }
			NumberAnimation { target: root; property: "h"; to: 0; duration: root.ms(200); easing.type: Easing.InCubic }
		}
		ScriptAction { script: { root.phase = 0; root.showing = ""; } }
	}

	// ================================================================ Where it is
	// On a border ("t", "b", "l", "r") at a share of its length, or free (edge "") with its middle at
	// a share of the screen across (x) and down (y)
	readonly property var saved: ({ edge: Settings.islandEdge, at: Settings.islandAt, x: Settings.islandX, y: Settings.islandY })
	property var livePlace: null // where the drag puts it
	readonly property var place: dragging && livePlace ? livePlace : saved
	// Turned: along its border, or as set; 90 is a quarter turn right
	function turnAt(p: var): int {
		return Settings.islandTurn === "auto" ? ({ t: 0, b: 0, l: 270, r: 90 })[p.edge] ?? 0 : Number(Settings.islandTurn) || 0;
	}
	readonly property int turn: turnAt(place)
	readonly property bool sideways: turn === 90 || turn === 270
	readonly property real s: Math.max(0.3, Settings.islandSize)
	readonly property real thick: tall * s // across, folded
	readonly property real gap: 5          // from its border

	function off(edge: string): real { return Theme.sides[edge] * (shown[edge] ?? 1) + gap; }
	// From where to where its middle can go along a border
	function span(edge: string): var {
		return edge === "t" || edge === "b" ? [Theme.sides.l + 10, width - Theme.sides.r - 10] : [Theme.sides.t + 10, height - Theme.sides.b - 10];
	}
	// Its rect on the screen at that place and size
	function rectFor(p: var, pw: real, ph: real, turned: bool): rect {
		if (p.edge) {
			const [a, b] = span(p.edge);
			const across = p.edge === "t" || p.edge === "b";
			const half = (across ? pw : ph) / 2;
			const c = Math.max(a + half, Math.min(b - half, a + p.at * (b - a)));
			switch (p.edge) {
			case "t": return Qt.rect(c - pw / 2, off("t"), pw, ph);
			case "b": return Qt.rect(c - pw / 2, height - off("b") - ph, pw, ph);
			case "l": return Qt.rect(off("l"), c - ph / 2, pw, ph);
			default: return Qt.rect(width - off("r") - pw, c - ph / 2, pw, ph);
			}
		}
		// Free: folded, its middle is there; it grows toward the middle of the screen
		const cx = p.x * width, cy = p.y * height, t = thick / 2;
		let x = cx - pw / 2, y = cy - ph / 2;
		if (!turned) y = p.y < 0.5 ? cy - t : cy + t - ph;
		else x = p.x < 0.5 ? cx - t : cx + t - pw;
		return Qt.rect(Math.max(0, Math.min(width - pw, x)), Math.max(0, Math.min(height - ph, y)), pw, ph);
	}
	readonly property rect box: rectFor(place, (sideways ? h : w) * s, (sideways ? w : h) * s, sideways)
	// Where it is, folded, for keeping out of the way of what opens there
	readonly property rect spot: {
		const turned = [90, 270].includes(turnAt(saved));
		return rectFor(saved, (turned ? tall : 190) * s, (turned ? 190 : tall) * s, turned);
	}
	function overlaps(a: var, b: var): bool {
		return a.x < b.x + b.width && b.x < a.x + a.width && a.y < b.y + b.height && b.y < a.y + a.height;
	}
	readonly property bool blocked: blockers.some(b => b && b.width > 0 && b.height > 0 && overlaps(b, spot))

	// Which way it grows: away from its border, or (free) toward the middle. Its notification grows
	// "down"; turned so that down points back at the border, its head row goes to the far end.
	readonly property var away: {
		switch (place.edge) {
		case "t": return [0, 1];
		case "b": return [0, -1];
		case "l": return [1, 0];
		case "r": return [-1, 0];
		}
		return sideways ? [place.x < 0.5 ? 1 : -1, 0] : [0, place.y < 0.5 ? 1 : -1];
	}
	readonly property var down: ({ 0: [0, 1], 90: [-1, 0], 270: [1, 0] })[turn] ?? [0, 1]
	readonly property bool flip: down[0] * away[0] + down[1] * away[1] < 0

	readonly property var glass: phase === 0 || w <= 0 ? Qt.rect(0, 0, 0, 0)
		: ({ x: pill.x, y: pill.y, width: pill.width, height: pill.height, round: thick / 2 })
	readonly property Region region: Region { item: root.phase > 0 ? pill : null }

	// ---- Moving it ----
	property bool dragging: false
	property bool free: false // Ctrl held: no grid
	// Pressed: the frame takes the whole screen's pointer until it is let go. (Hyprland lets go of a
	// press the moment the cursor leaves the shapes that take it, so a drag starting near the
	// island's rim would end before it began.)
	readonly property bool held: dragging || pressing.active
	// Ctrl comes from hyprland.lua (Ui.ctrl): the frame doesn't have the keyboard while it's dragged.
	Connections {
		target: Ui
		function onCtrlChanged() { if (root.dragging) root.follow(); }
	}
	function follow(): void {
		const at = root.mapFromItem(null, drag.centroid.scenePosition.x, drag.centroid.scenePosition.y);
		free = Ui.ctrl || (drag.centroid.modifiers & Qt.ControlModifier) !== 0;
		livePlace = placeFor(at.x - drag.hold.x, at.y - drag.hold.y, free);
	}
	// The place for its middle at (cx, cy): this near a border it holds on to it
	function placeFor(cx: real, cy: real, free: bool): var {
		const S = Theme.sides;
		const reach = thick / 2 + (free ? 16 : 70);
		const d = { t: cy - S.t, b: height - S.b - cy, l: cx - S.l, r: width - S.r - cx };
		const edge = ["t", "b", "l", "r"].filter(e => d[e] < reach).sort((a, b) => d[a] - d[b])[0] ?? "";
		const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));
		if (edge) {
			const [a, b] = span(edge);
			const along = ((edge === "t" || edge === "b" ? cx : cy) - a) / (b - a);
			return { edge: edge, at: free ? clamp(along, 0, 1) : clamp(Math.round(along * 12) / 12, 1 / 12, 11 / 12), x: saved.x, y: saved.y };
		}
		const fx = cx / width, fy = cy / height;
		return { edge: "", at: saved.at, x: free ? clamp(fx, 0.02, 0.98) : clamp(Math.round(fx * 12) / 12, 1 / 12, 11 / 12),
			y: free ? clamp(fy, 0.03, 0.97) : clamp(Math.round(fy * 8) / 8, 1 / 8, 7 / 8) };
	}
	function drop(): void {
		const p = livePlace;
		if (p) {
			Settings.set("islandEdge", p.edge);
			if (p.edge) Settings.set("islandAt", p.at);
			else { Settings.set("islandX", p.x); Settings.set("islandY", p.y); }
		}
		dragging = false;
		free = false;
		livePlace = null;
	}

	// While dragging: where it can snap to (held Ctrl: none)
	Item {
		anchors.fill: parent
		opacity: root.dragging && !root.free ? 1 : 0
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(150) } }
		Repeater { // free spots, away from the borders
			model: 11 * 7
			Rectangle {
				required property int index
				readonly property real cx: (index % 11 + 1) / 12 * root.width
				readonly property real cy: (Math.floor(index / 11) + 1) / 8 * root.height
				readonly property real reach: root.thick / 2 + 70
				visible: cx - Theme.sides.l > reach && root.width - Theme.sides.r - cx > reach
					&& cy - Theme.sides.t > reach && root.height - Theme.sides.b - cy > reach
				x: cx - 2.5; y: cy - 2.5
				width: 5; height: 5; radius: 2.5
				color: Theme.text
				opacity: 0.35
			}
		}
		Repeater { // spots along the borders
			model: 4 * 11
			Rectangle {
				required property int index
				readonly property string edge: ["t", "b", "l", "r"][Math.floor(index / 11)]
				readonly property real at: (index % 11 + 1) / 12
				readonly property var range: root.span(edge)
				readonly property real along: range[0] + at * (range[1] - range[0])
				readonly property real depth: Theme.sides[edge] * (root.shown[edge] ?? 1) + root.gap + root.thick / 2
				readonly property bool across: edge === "t" || edge === "b"
				x: (across ? along : edge === "l" ? depth : root.width - depth) - width / 2
				y: (across ? (edge === "t" ? depth : root.height - depth) : along) - height / 2
				width: across ? 10 : 4
				height: across ? 4 : 10
				radius: 2
				color: Theme.text
				opacity: 0.5
			}
		}
	}

	// ================================================================ The pill
	Item {
		id: pill
		x: root.box.x
		y: root.box.y
		width: root.box.width
		height: root.box.height
		// snapping from spot to spot glides; held Ctrl, it follows the cursor exactly
		Behavior on x { enabled: root.dragging && !root.free; NumberAnimation { duration: Theme.ms(140); easing.type: Easing.OutCubic } }
		Behavior on y { enabled: root.dragging && !root.free; NumberAnimation { duration: Theme.ms(140); easing.type: Easing.OutCubic } }
		visible: root.phase > 0
		clip: true

		Rectangle {
			anchors.fill: parent
			radius: Math.min(root.thick / 2, parent.width / 2, parent.height / 2)
			color: Qt.alpha(Theme.deep, 0.8)
			visible: root.solid
		}
		// Clear glass, with a faint card inside once it has opened up, like the side panel
		Rectangle {
			anchors { fill: parent; margins: 4 * root.s }
			radius: Math.max(0, Math.min(root.thick / 2, parent.width / 2, parent.height / 2) - 4 * root.s)
			color: Theme.card
			border { width: 1; color: Theme.cardEdge }
			opacity: root.fill
			visible: opacity > 0
		}
		Rectangle { // the dot it starts from
			anchors.centerIn: parent
			width: root.dot * root.s
			height: width
			radius: width / 2
			visible: root.dot > 0
			color: Theme.text
			opacity: 0.9
		}

		HoverHandler {
			id: over
			onHoveredChanged: {
				if (root.showing === "note") hovered ? Notifs.keep() : Notifs.letGo();
				Media.held = hovered && root.showing === "media" ? root.lastPlayer?.dbusName ?? "" : "";
				if (hovered) titleLetGo.stop(); else if (root.titleHeld) titleLetGo.restart();
			}
		}
		PointHandler { id: pressing; target: null }
		DragHandler {
			id: drag
			target: null
			enabled: root.phase === 2
			cursorShape: Qt.ClosedHandCursor
			property point hold: Qt.point(0, 0) // where on it the drag took hold, from its middle
			onActiveChanged: {
				if (active) {
					const at = root.mapFromItem(null, centroid.scenePressPosition.x, centroid.scenePressPosition.y);
					hold = Qt.point(at.x - (pill.x + pill.width / 2), at.y - (pill.y + pill.height / 2));
					root.follow();
					root.dragging = true;
				} else root.drop();
			}
			onCentroidChanged: if (active) root.follow()
		}

		// What's inside, laid out level and unscaled, then turned and scaled to fit
		Item {
			id: body
			anchors.centerIn: parent
			width: root.w
			height: root.h
			rotation: root.turn
			scale: root.s

			// ======================================================== Lex
			Item {
				id: lex
				y: root.flip ? body.height - height : 0
				width: root.wantW
				height: root.tall
				opacity: root.fill * look
				visible: opacity > 0
				property real look: root.showing === "lex" ? 1 : 0
				Behavior on look { NumberAnimation { duration: root.ms(160) } }

				TapHandler {
					enabled: root.showing === "lex"
					onTapped: { root.lexLingering = false; if (root.lexBusy) Voice.cancel(); }
				}
				// a drop of coloured water: rippling with your voice while listening, drawn in and
				// turning while thinking (shaders/lexblob.frag)
				Item {
					id: lexMark
					x: 4
					anchors.verticalCenter: parent.verticalCenter
					width: 32; height: 32
					ShaderEffect {
						id: blob
						anchors.centerIn: parent
						width: 58; height: 58
						visible: opacity > 0
						opacity: root.lexBusy ? 1 : 0
						scale: root.lexBusy ? 1 : 0.4
						Behavior on opacity { NumberAnimation { duration: Theme.ms(220) } }
						Behavior on scale { NumberAnimation { duration: Theme.ms(320); easing.type: Easing.OutBack } }
						property real time: lexPhase.t
						property real level: lexPhase.lv
						property real think: lexPhase.th
						fragmentShader: Qt.resolvedUrl("shaders/lexblob.frag.qsb")
					}
					Icon {
						anchors.centerIn: parent
						visible: !root.lexBusy && blob.opacity < 0.5
						name: Voice.understood ? "mic" : "close"
						size: 16
						color: Voice.understood ? Theme.slider : Theme.textDim
					}
					// time, and your voice's loudness and thinking, eased so the drop moves smoothly
					FrameAnimation {
						id: lexPhase
						property real t: 0
						property real lv: 0
						property real th: 0
						running: root.showing === "lex" && (root.lexBusy || blob.opacity > 0)
						onTriggered: {
							const dt = Math.min(frameTime, 0.05);
							t += dt;
							const want = Voice.state === "listening" ? Math.min(1, Math.sqrt(Voice.level) * 1.25) : 0;
							lv += (want - lv) * Math.min(1, dt * (want > lv ? 14 : 5)); // quick to rise, slower to fall
							th += ((Voice.state === "thinking" ? 1 : 0) - th) * Math.min(1, dt * 4);
						}
					}
				}
				Column {
					anchors { left: lexMark.right; leftMargin: 10; right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
					spacing: 0
					Text {
						id: lexLine1
						width: parent.width
						text: Voice.state === "listening" ? (Voice.heard || "Listening…")
							: Voice.state === "thinking" ? "…"
							: Voice.reply || Voice.heard || ""
						color: Theme.text
						font { pixelSize: 13; weight: Font.DemiBold }
						elide: Text.ElideRight
						textFormat: Text.PlainText
					}
					Text {
						id: lexLine2
						width: parent.width
						visible: text !== ""
						text: Voice.state === "idle" && Voice.reply && Voice.heard ? "“" + Voice.heard.trim() + "”" : ""
						color: Theme.textDim
						font.pixelSize: 11
						elide: Text.ElideRight
						textFormat: Text.PlainText
					}
				}
			}

			// ======================================================== Playing
			Item {
				id: media
				y: root.flip ? body.height - height : 0
				width: root.wantW
				height: root.tall
				opacity: root.fill * look
				visible: opacity > 0
				property real look: root.showing === "media" ? 1 : 0
				Behavior on look { NumberAnimation { duration: root.ms(160) } }
				readonly property var p: root.lastPlayer

				// The picture: a click goes to the app, a triple click hides it for this track
				Item {
					id: art
					x: 5; y: 5
					width: 30; height: 30
					Rectangle { anchors.fill: parent; radius: 9; color: Qt.alpha(Theme.text, 0.1) }
					Icon { visible: pic.status !== Image.Ready; anchors.centerIn: parent; name: "music"; size: 16 }
					Image {
						id: pic
						anchors.fill: parent
						visible: false
						source: media.p?.trackArtUrl ?? ""
						sourceSize: Qt.size(96, 96)
						fillMode: Image.PreserveAspectCrop
						asynchronous: true
					}
					Rectangle { id: picMask; anchors.fill: parent; radius: 9; visible: false; layer.enabled: true }
					MultiEffect {
						anchors.fill: parent
						visible: pic.status === Image.Ready
						source: pic
						maskEnabled: true
						maskSource: picMask
					}
					HoverHandler { id: artHover; cursorShape: Qt.PointingHandCursor }
					TapHandler {
						id: taps
						property int count: 0
						onTapped: {
							count = tapCount;
							if (tapCount >= 3) { soon.stop(); Media.hide(media.p); }
							else soon.restart();
						}
					}
					Timer {
						id: soon
						interval: Qt.styleHints.mouseDoubleClickInterval + 60
						onTriggered: if (taps.count === 1) Media.raise(media.p)
					}
				}

				// Back, play/pause, forward
				Row {
					anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
					spacing: 2
					opacity: root.titled ? 0 : 1
					visible: opacity > 0
					Behavior on opacity { NumberAnimation { duration: root.ms(140) } }
					Round { icon: "prev"; enabled: media.p?.canGoPrevious ?? false; onClicked: media.p.previous() }
					Round { icon: media.p?.isPlaying ? "pause" : "play"; iconSize: 16; enabled: media.p?.canTogglePlaying ?? false; onClicked: media.p.togglePlaying() }
					Round { icon: "next"; enabled: media.p?.canGoNext ?? false; onClicked: media.p.next() }
				}

				// The track's name, in their place while the picture is hovered
				Column {
					x: 45
					anchors.verticalCenter: parent.verticalCenter
					width: parent.width - 45 - 14
					opacity: root.titled ? 1 : 0
					visible: opacity > 0
					Behavior on opacity { NumberAnimation { duration: root.ms(140) } }
					Text {
						id: trackName
						width: parent.width
						elide: Text.ElideRight
						text: media.p?.trackTitle || media.p?.identity || "Playing"
						color: Theme.text
						font { pixelSize: 12; weight: Font.DemiBold }
					}
					Text {
						id: trackBy
						width: parent.width
						visible: text !== ""
						elide: Text.ElideRight
						text: media.p?.trackArtist ?? ""
						color: Theme.textDim
						font.pixelSize: 11
					}
				}
			}

			// ======================================================== A notification
			Item {
				id: notice
				y: root.flip ? body.height - height : 0
				width: root.wantW
				height: root.wantH
				opacity: root.fill * look
				visible: opacity > 0
				property real look: root.showing === "note" ? 1 : 0
				Behavior on look { NumberAnimation { duration: root.ms(160) } }
				readonly property var n: root.lastNote
				readonly property bool sample: n?.demo === true
				readonly property real head: root.flip ? height - root.tall : 0 // the icon and name's row

				HoverHandler { cursorShape: Qt.PointingHandCursor; enabled: !notice.sample }
				TapHandler {
					enabled: root.showing === "note"
					onTapped: {
						if (closeNote.hovered) return; // that was ×
						if (notice.sample) return root.demoOn = false;
						root.opened();
						Notifs.latest = null;
					}
				}
				Rectangle {
					id: appIcon
					x: 6; y: notice.head + 6
					width: 28; height: 28; radius: 9
					color: Qt.alpha(Theme.text, 0.08)
					border { width: notice.n?.urgency === NotificationUrgency.Critical ? 1.5 : 0; color: Theme.warning }
					Image {
						id: appImg
						anchors { fill: parent; margins: 4 }
						source: notice.n && !notice.sample ? Notifs.iconOf(notice.n) : ""
						sourceSize: Qt.size(48, 48)
						fillMode: Image.PreserveAspectFit
						visible: status === Image.Ready
					}
					Icon { visible: appImg.status !== Image.Ready; anchors.centerIn: parent; name: notice.sample ? "spark" : "bell"; size: 15 }
				}
				Text {
					id: appName
					x: 44
					width: Math.min(implicitWidth, parent.width - 44 - (root.noteOpen ? 76 : 16))
					anchors.verticalCenter: appIcon.verticalCenter
					elide: Text.ElideRight
					text: notice.n ? notice.n.appName || notice.n.desktopEntry || "Notification" : ""
					color: Theme.text
					font { pixelSize: 13; weight: Font.DemiBold }
				}
				Text {
					anchors { right: closeNote.left; rightMargin: 6; verticalCenter: appIcon.verticalCenter }
					visible: root.noteOpen && !notice.sample
					text: notice.n && !notice.sample ? Notifs.when(notice.n) : ""
					color: Theme.textDim
					font.pixelSize: 11
				}
				Round {
					id: closeNote
					anchors { right: parent.right; rightMargin: 6; verticalCenter: appIcon.verticalCenter }
					visible: root.noteOpen
					width: 26; height: 26
					icon: "close"
					iconSize: 12
					onClicked: notice.sample ? root.demoOn = false : Notifs.dismiss(notice.n)
				}
				Column {
					id: words
					x: 16
					y: root.flip ? 8 : root.tall + 2
					width: 380 - 32
					spacing: 3
					opacity: root.noteOpen ? 1 : 0
					Behavior on opacity { NumberAnimation { duration: root.ms(160) } }
					Text {
						width: parent.width
						wrapMode: Text.Wrap
						maximumLineCount: 2
						elide: Text.ElideRight
						text: notice.n?.summary ?? ""
						color: Theme.text
						font { pixelSize: 14; weight: Font.DemiBold }
					}
					Text {
						width: parent.width
						visible: text !== ""
						wrapMode: Text.Wrap
						maximumLineCount: 4
						elide: Text.ElideRight
						textFormat: Text.StyledText
						text: notice.n?.body ?? ""
						color: Theme.textDim
						font.pixelSize: 12
					}
				}
			}
		}
	}

	// A round button with an icon. Pointer handlers, not a MouseArea, so a drag that starts on it
	// still moves the island.
	component Round: Rectangle {
		id: round
		property string icon
		property real iconSize: 15
		readonly property bool hovered: roundHover.hovered
		readonly property color tint: Theme.text
		signal clicked
		width: 30; height: 30; radius: 15
		opacity: enabled ? 1 : 0.35
		color: Qt.alpha(Theme.text, roundTap.pressed ? 0.22 : roundHover.hovered ? 0.14 : 0)
		Behavior on color { ColorAnimation { duration: Theme.ms(100) } }
		Icon { anchors.centerIn: parent; name: round.icon; size: round.iconSize; fill: ["play", "prev", "next"].includes(round.icon) ? round.tint : "transparent"; color: round.tint }
		HoverHandler { id: roundHover; cursorShape: Qt.PointingHandCursor }
		TapHandler { id: roundTap; onTapped: round.clicked() }
	}
}
