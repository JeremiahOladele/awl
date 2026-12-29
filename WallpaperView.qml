import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Effects
import QtQuick.Shapes

// The desktop background. The next wallpaper shows through a shape that grows out of the middle
// of the screen until it covers it: a triangle, square, pentagon or hexagon with rounded corners,
// at a random turn, or a circle. Or it fades in, or just appears (Settings.wallSwap, wallSwapTime,
// wallSpin). The small picture shows right away and the full one takes over once it has loaded.
Item {
	id: root
	property string screenName
	property bool paused: false // videos rest while nothing of them is visible
	// An app's window lies over all of the screen without being full screen, which Wallpaper Engine
	// doesn't notice (it pauses itself for full screen ones): after a while its scene is stopped
	property bool hidden: false
	property bool longHidden: false
	onHiddenChanged: if (hidden) unseen.restart(); else { unseen.stop(); longHidden = false; }
	Timer { id: unseen; interval: 8000; onTriggered: root.longHidden = root.hidden }
	readonly property bool resting: still || Mode.wallpaperOff || longHidden // no scene plays: its saved picture shows
	readonly property bool still: !Settings.wallMoving // moving ones held still (Task Manager's report, Config › Motion)
	property int pixels: 1920   // width to load pictures at
	property bool loud: true    // plays the wallpaper's sound; one screen is enough
	readonly property var wanted: {
		const now = Wallpapers.current;
		return now?.film ? Object.assign({}, now, { kind: "video", path: now.film }) : now;
	}
	onWantedChanged: follow()
	Component.onCompleted: follow()

	property Item front: one
	// A scene with no saved frame yet has only a small square preview. Rather than show that, the
	// old wallpaper stays until Wallpaper Engine covers it (or can't).
	function waits(w: var): bool { return Engine.available && !resting && Wallpapers.scene(w) && !w.picture && Engine.trouble !== w.path; }
	readonly property bool waiting: waits(wanted)
	onWaitingChanged: follow()
	function follow(): void {
		if (fade.running) return; // looks again when it is done
		if (front.item?.id === wanted?.id) {
			front.item = wanted;
			return;
		}
		if (waits(wanted) && front.item) return;
		const back = front === one ? two : one;
		back.z = 1;
		front.z = 0;
		back.opacity = 0;
		back.item = wanted;
		if (back.ready || !wanted) start(back);
	}
	function start(back: Item): void {
		if (fade.running && fade.slot === back) return; // already on its way in
		// already showing. (A reveal with no length, like the first wallpaper's, ends inside the call
		// that starts it, and follow() could then ask again for the slot it had just made the front.)
		if (back === root.front) return;
		// the very first wallpaper just appears
		const first = !root.front.item;
		const way = Settings.wallSwap;
		sides = way === "circle" ? 48 : 3 + Math.floor(Math.random() * 4);
		turn = Math.random() * 360;
		fades = way === "fade";
		spins = Settings.wallSpin && way !== "circle";
		fade.slot = back;
		back.opacity = 1;
		root.growing = back;
		fade.from = 0;
		fade.duration = first || way === "instant" ? 0 : Math.max(0.05, Settings.wallSwapTime) * 1000;
		fade.restart();
	}
	// ---- The growing shape ----
	property int sides: 4
	property real turn: 0
	property bool fades: false // this one fades in instead
	property bool spins: true  // the shape turns as it grows
	property real grow: 0 // 0 = a point in the middle, 1 = past the corners of the screen
	property Item growing: null // the slot being revealed, drawn through the shape while it grows
	NumberAnimation {
		id: fade
		property Item slot // the one coming in
		target: root
		property: "grow"
		to: 1
		easing.type: Easing.InOutQuad
		onFinished: {
			const old = root.front;
			root.front = slot;
			root.growing = null;
			root.grow = 0;
			if (old !== slot) { // never empty the one just shown
				old.opacity = 0;
				old.item = null;
			}
			root.follow();
		}
	}
	// The shape, in a picture of its own that the new wallpaper is cut out by
	Item {
		id: mask
		anchors.fill: parent
		visible: false
		layer.enabled: root.growing !== null && !root.fades
		readonly property real radius: 100 // the shape's corners from its middle, before growing
		readonly property real round: 34   // how round the corners are (a thick stroke with round joins)
		// big enough that even its flat sides are past the corners of the screen
		readonly property real reach: Math.hypot(width, height) / 2 / (radius * Math.cos(Math.PI / root.sides) + round / 2) * 1.04
		Shape {
			id: outline
			anchors.fill: parent
			preferredRendererType: Shape.CurveRenderer
			// its size, drawn straight at that size each frame (scaling a small one up lags behind)
			readonly property real size: mask.reach * root.grow
			ShapePath {
				fillColor: "white"
				strokeColor: "white"
				strokeWidth: mask.round * outline.size
				joinStyle: ShapePath.RoundJoin
				capStyle: ShapePath.RoundCap
				PathPolyline {
					path: {
						const points = [], r = mask.radius * outline.size, turn = (root.turn + (root.spins ? 40 * root.grow : 0)) * Math.PI / 180;
						for (let i = 0; i <= root.sides; i++) { // round caps round the corner it starts from
							const a = turn - Math.PI / 2 + i * 2 * Math.PI / root.sides;
							points.push(Qt.point(mask.width / 2 + r * Math.cos(a), mask.height / 2 + r * Math.sin(a)));
						}
						return points;
					}
				}
			}
		}
	}

	component Picture: Image {
		anchors.fill: parent
		fillMode: Image.PreserveAspectCrop
		asynchronous: true
		cache: true // a picture loaded ahead (below) is found again here, already decoded
	}
	// The full-size picture of a wallpaper: the image itself, the frame Wallpaper Engine saved, or a still
	function fullSource(w: var): string {
		return !w ? "" : w.kind === "image" ? "file://" + w.path
			: Wallpapers.scene(w) && w.picture ? "file://" + w.picture
			: w.still ? "file://" + w.still : "";
	}
	// While the picker is open: every wallpaper's pictures, loaded and held, so switching is instant
	Repeater {
		model: Wallpapers.preloading ? Wallpapers.list : []
		Item {
			required property var modelData
			visible: false
			Picture { source: parent.modelData.thumb ? "file://" + parent.modelData.thumb : "" }
			Picture { source: root.fullSource(parent.modelData); sourceSize: Qt.size(root.pixels, 0) }
		}
	}
	component Slot: Item {
		id: slot
		property var item: null
		readonly property bool ready: item !== null && (quick.status === Image.Ready || full.status === Image.Ready || item.missing === true)
		onReadyChanged: if (ready && root.front !== slot && !fade.running) root.start(slot)
		anchors.fill: parent
		opacity: 0
		// while it is coming in, only what is inside the growing shape shows
		layer.enabled: root.growing === slot
		layer.effect: MultiEffect {
			maskEnabled: !root.fades
			opacity: root.fades ? root.grow : 1
			maskSource: mask
			maskThresholdMin: 0.5
			maskSpreadAtMin: 0.15
		}

		// Scenes: the frame Wallpaper Engine saved, which is exactly what it draws. Without one only a
		// small square preview is known, shown blurred so it doesn't look broken.
		readonly property bool preview: Wallpapers.scene(item) && !item?.picture
		Picture { id: quick; visible: !slot.preview; source: slot.item?.thumb ? "file://" + slot.item.thumb : "" }
		Picture {
			id: full
			visible: !slot.preview
			source: root.fullSource(slot.item)
			sourceSize: Qt.size(root.pixels, 0)
		}
		MultiEffect {
			anchors.fill: parent
			visible: slot.preview
			source: full
			blurEnabled: true
			blur: 1
			blurMax: 64
			autoPaddingEnabled: false
		}
		Loader {
			anchors.fill: parent
			active: slot.item?.kind === "animated"
			sourceComponent: AnimatedImage {
				source: "file://" + slot.item.path
				fillMode: Image.PreserveAspectCrop
				paused: root.paused || root.still
			}
		}
		Loader {
			id: film
			readonly property string path: slot.item?.kind === "video" ? slot.item.path : ""
			anchors.fill: parent
			// Its own file, so that awl still starts where Qt's video player is not installed
			onPathChanged: path ? setSource("VideoWallpaper.qml", { path: path, paused: Qt.binding(() => root.paused || root.still),
				volume: Qt.binding(() => root.front === slot && root.loud ? Settings.sound : 0) }) : source = ""
		}
	}
	Slot { id: one; opacity: 1 }
	Slot { id: two }

	// Animated scenes and web pages from Wallpaper Engine are drawn by a separate program, when it
	// is installed. It draws its own background, so ours steps aside once that is up. Until then, or
	// if it cannot show this one, there is the still picture.
	readonly property string scene: Engine.available && !resting && Wallpapers.scene(wanted) ? wanted.path : ""
	// It also saves a picture of the frame picked for behind the glass (Wallpapers.pickFrame),
	// counted from when it starts, so picking another one starts it again.
	readonly property int frame: scene ? Wallpapers.frameOf(wanted) : 0
	readonly property string shot: scene ? Wallpapers.shot(wanted, frame) : ""
	property bool up: false
	readonly property bool covered: scene !== "" && up
	onSceneChanged: restart()
	onFrameChanged: if (Wallpapers.scene(wanted) && wanted.picture !== Wallpapers.shot(wanted, frame)) restart() // shot may not have caught up yet
	// The old one is told to stop, and the new one starts once it has: two would fight over the screen.
	property bool stopping: false
	function restart(): void {
		up = false;
		if (engine.running && !stopping) {
			stopping = true;
			engine.signal(15);
			force.restart();
		}
		swap.restart(); // not for every one that scrolls past
	}
	Timer { id: force; interval: 3000; onTriggered: if (root.stopping && engine.running) engine.signal(9) }
	Timer {
		id: swap
		interval: 350
		// not while the new one grows in: starting Wallpaper Engine is heavy, and would stutter it
		onTriggered: fade.running ? restart() : root.launch()
	}
	function launch(): void {
		if (!scene || engine.running) return; // when it has stopped, see onExited
		const shoot = root.wanted.picture !== root.shot;
		// Its loudness is turned up or down from outside, like any app's (see Engine.qml).
		// On the background layer, like ours (it would otherwise cover the desktop lyrics)
		engine.command = ["linux-wallpaperengine", "--fps", "30", "--scaling", "fill"]
			.concat(Engine.layers ? ["--layer", "background"] : [])
			.concat(root.loud ? ["--volume", "100"] : ["--silent"])
			.concat(Engine.pauseInFront ? ["--fullscreen-pause-only-active"] : [])
			.concat(Engine.keepSound && root.loud ? ["--noautomute"] : [])
			.concat(["--screen-root", root.screenName, "--bg", root.scene])
			.concat(shoot ? ["--screenshot", root.shot, "--screenshot-delay", String(Math.max(1, root.frame))] : []);
		shooting.target = shoot ? [root.wanted.id, root.shot] : null;
		shooting.tries = 0;
		if (shoot) {
			gone.command = ["rm", "-f", root.shot]; // a picture of an earlier start must not count
			gone.running = true;
		}
		engine.running = true;
		warmUp.restart();
	}
	Process { id: gone }
	// Waits for the saved frame to appear, then uses it.
	Timer {
		id: shooting
		property var target: null
		property int tries
		interval: 500
		repeat: true
		running: target !== null && engine.running
		onTriggered: {
			if (++tries > 80) return target = null;
			look.command = ["test", "-s", target[1]];
			look.running = true;
		}
	}
	Process {
		id: look
		onExited: code => {
			if (code !== 0 || !shooting.target) return;
			// A moment more, in case it is still being written
			const [id, path] = shooting.target;
			shooting.target = null;
			settle.target = [id, path];
			settle.restart();
		}
	}
	Timer {
		id: settle
		property var target: null
		interval: 400
		onTriggered: {
			const [id, path] = target;
			Wallpapers.update(id, { picture: path });
			// Only the newest saved frame of each scene is kept
			tidy.command = ["find", Wallpapers.cache, "-maxdepth", "1", "-name", path.split("/").pop().replace(/-shot-\d+\.png$/, "-shot-*.png"), "!", "-path", path, "-delete"];
			tidy.running = true;
		}
	}
	Process { id: tidy }
	Timer { id: warmUp; interval: 2500; onTriggered: root.up = engine.running }
	Process {
		id: engine
		onStarted: Engine.trouble = ""
		onExited: {
			root.up = false;
			if (root.stopping) {
				root.stopping = false;
				if (!swap.running) root.launch();
			} else if (root.scene && !swap.running) Engine.trouble = root.scene;
		}
	}
	Component.onDestruction: if (engine.running) engine.signal(15)
}
