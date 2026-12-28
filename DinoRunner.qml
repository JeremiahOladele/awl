import QtQuick
import "DinoGame.js" as Dino

// Chromium's dino game, on the panel's glass in awl's colors. DinoGame.js is Chromium's own game
// (from its offline page, under its BSD license: dino/LICENSE), run by a small stand-in for that
// page; tools/dino.py makes it. The ground runs along the bottom and the score sits at the top
// right. Space or Up jumps (a click too), Down ducks, P pauses, Escape leaves. A run pauses while
// it is put away.
Item {
	id: root
	property bool active: false // on screen, with the keys: it may run
	signal leave
	property string phase: "idle" // idle, running, paused or over

	// ---- For the game (DinoGame.js reads these) ----
	readonly property real groundY: height - 150 // its 150-tall strip, at the bottom
	readonly property real scoreY: 6
	readonly property real bestSoFar: Settings.dinoBest
	readonly property bool dark: String(Theme.text) !== "#15131f" // on dark glass: its night sky, moon and stars
	onDarkChanged: if (started) Dino.darkChanged()
	property var ctx: null
	readonly property string sheet: Qt.resolvedUrl("dino/ink-" + (String(Theme.text) === "#15131f" ? "15131f" : "f4f2fa") + ".png")
	function frame(fn: var): int {
		return canvas.requestAnimationFrame(t => { fn(t); root.phase = Dino.phase(); });
	}
	function unframe(id: int): void { canvas.cancelRequestAnimationFrame(id); }
	function best(score: real): void { Settings.set("dinoBest", score); }
	// The game widens its box from the dino to the whole width as a run first starts
	property bool opened: false
	property real reveal: 44
	function styled(el: var): void {
		if (!Dino.isBox(el)) return;
		if (el.style.webkitAnimation) intro.restart();
		else if (el.style.width) opened = true;
	}
	NumberAnimation {
		id: intro
		target: root
		property: "reveal"
		from: 44
		to: root.width
		duration: 400
		easing.type: Easing.OutCubic
		onFinished: Dino.introDone()
	}

	property bool started: false
	function boot(): void {
		if (!canvas.available || !canvas.isImageLoaded(sheet) || width < 120 || height < 170) return;
		if (!started) {
			ctx = canvas.getContext("2d");
			Dino.start(root);
			started = true;
		} else Dino.redraw();
		phase = Dino.phase();
		canvas.requestPaint();
	}
	onSheetChanged: canvas.loadImage(sheet)
	onWidthChanged: resized()
	onHeightChanged: resized()
	function resized(): void {
		if (!started) { boot(); return; }
		Dino.resized();
		canvas.requestPaint();
	}
	// Its timers (only its resizing uses them)
	Timer { interval: 50; repeat: true; running: root.started && root.visible; onTriggered: Dino.runTimers() }

	onActiveChanged: {
		if (active) root.forceActiveFocus();
		else if (started) {
			Dino.pause();
			phase = Dino.phase();
		}
	}

	Item {
		width: root.opened ? root.width : root.reveal
		height: root.height
		clip: true
		Canvas {
			id: canvas
			width: root.width
			height: root.height
			onAvailableChanged: root.boot()
			onImageLoaded: root.boot()
			Component.onCompleted: loadImage(root.sheet)
		}
	}

	Column {
		anchors { centerIn: parent; verticalCenterOffset: -40 }
		spacing: 6
		opacity: root.phase !== "running" ? 1 : 0
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(200) } }
		Text {
			anchors.horizontalCenter: parent.horizontalCenter
			visible: root.phase !== "over" // the game writes that itself
			text: root.phase === "paused" ? "PAUSED" : "PLAY DINO RUNNER"
			color: Theme.slider
			font { pixelSize: 17; weight: Font.Bold; letterSpacing: 1.5 }
		}
		Text {
			anchors.horizontalCenter: parent.horizontalCenter
			text: root.phase === "paused" ? "Press Space to keep going"
				: root.phase === "over" ? "Press Space or click to run again" : "Press Space to start, Down to duck"
			color: Theme.textDim
			font.pixelSize: 13
		}
	}

	// ---- Keys and clicks, passed on as the browser would ----
	function code(k: int): int {
		return k === Qt.Key_Space ? 32 : k === Qt.Key_Up || k === Qt.Key_W ? 38 : k === Qt.Key_Down || k === Qt.Key_S ? 40
			: k === Qt.Key_Return || k === Qt.Key_Enter ? 13 : 0;
	}
	Keys.onPressed: e => {
		if (e.key === Qt.Key_Escape) root.leave();
		else if (e.key === Qt.Key_P && !e.isAutoRepeat) root.phase === "paused" ? Dino.resume() : Dino.pause();
		else if (code(e.key)) Dino.key("keydown", code(e.key));
		else return;
		e.accepted = true;
		phase = Dino.phase();
		canvas.requestPaint();
	}
	Keys.onReleased: e => {
		if (!code(e.key) || e.isAutoRepeat) return;
		Dino.key("keyup", code(e.key));
		e.accepted = true;
		phase = Dino.phase();
		canvas.requestPaint();
	}
	MouseArea {
		anchors.fill: parent
		cursorShape: Qt.PointingHandCursor
		onPressed: {
			root.forceActiveFocus();
			if (!Dino.crashed()) Dino.key("keydown", 32);
		}
		onReleased: mouse => {
			if (Dino.crashed()) Dino.pointer("pointerup", mouse.x, mouse.y);
			else Dino.key("keyup", 32);
			root.phase = Dino.phase();
			canvas.requestPaint();
		}
	}
}
