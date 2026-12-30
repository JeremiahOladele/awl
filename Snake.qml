import QtQuick
import QtQuick.Shapes
import "SnakeGame.js" as Rules

// Snake, on the panel's glass: eat, grow, and don't run into the edge or yourself. It gets quicker
// with every bite. The arrows or W A S D steer (or click to the side you want to turn to), Space
// starts and starts over, P or Space pauses, Escape leaves. A run pauses while it is put away.
// SnakeGame.js holds the rules.
Item {
	id: root
	property bool active: false // on screen, with the keys: it may run
	signal leave
	property string phase: "idle" // idle, running, paused, over or won
	property bool record: false // this run beat the best

	property var game: null
	property int eaten: 0
	property var food: null
	property var line: [] // the snake's middle, in cells (Rules.line)
	property real since: 0 // seconds into this step
	property real ended: 0 // when the last run ended, so keys still being hit don't start the next one

	// ---- The board: as many cells as fit, kept as they are while a run is on ----
	readonly property int cols: game?.cols ?? 1
	readonly property int rows: game?.rows ?? 1
	readonly property real cell: Math.max(1, Math.floor(Math.min(width / cols, (height - 48) / rows)))
	onWidthChanged: fit()
	onHeightChanged: fit()
	Component.onCompleted: fit()
	function fit(): void { if (phase === "idle") lay(); }
	function lay(): void {
		if (width < 120 || height < 200) return;
		const size = Math.max(20, Math.round(width / 17));
		game = Rules.create(Math.max(8, Math.floor(width / size)), Math.max(8, Math.min(26, Math.floor((height - 48) / size))), null);
		since = 0;
		show();
	}
	function show(): void {
		eaten = game.eaten;
		food = game.food;
		draw();
	}
	function draw(): void { line = Rules.line(game, phase === "over" ? 1 : Math.min(1, since / Rules.pace(game))); }

	// ---- Playing ----
	function start(): void {
		phase = "idle";
		record = false;
		lay();
		if (game) phase = "running";
	}
	function pause(): void { if (phase === "running") phase = "paused"; }
	function steer(way: string): void {
		if (phase === "idle") start();
		else if (phase === "paused") phase = "running";
		if (phase === "running") Rules.turn(game, way);
	}
	function go(): void { // Space, or a click with nothing to steer
		if (phase === "running") pause();
		else if (phase === "paused") phase = "running";
		else if (phase === "idle" || Date.now() - ended > 450) start();
	}
	// A click on the board: to that side of the head, seen from the way it's heading (after the turns to come)
	function aim(p: point): void {
		if (phase !== "running") { go(); return; }
		const head = line[0], heading = game.turns[game.turns.length - 1] ?? game.way;
		if (heading === "left" || heading === "right") steer(p.y < (head[1] + 0.5) * cell ? "up" : "down");
		else steer(p.x < (head[0] + 0.5) * cell ? "left" : "right");
	}
	function move(dt: real): void {
		since += dt;
		while (phase === "running" && since >= Rules.pace(game)) {
			since -= Rules.pace(game);
			const came = Rules.step(game);
			if (came === "ate" || came === "won") {
				gulp.restart();
				if (game.eaten > Settings.snakeBest) {
					record = true;
					Settings.set("snakeBest", game.eaten);
				}
			}
			if (came === "over" || came === "won") {
				phase = came;
				ended = Date.now();
			}
			show();
		}
		draw();
	}
	FrameAnimation {
		running: root.active && root.phase === "running"
		onTriggered: root.move(Math.min(0.1, frameTime))
	}
	onActiveChanged: {
		if (active) root.forceActiveFocus();
		else pause();
	}

	// ---- How it looks ----
	readonly property color skin: phase === "over" ? Theme.textDim : Theme.light ? "#23804b" : Theme.good
	Text {
		anchors { right: parent.right; rightMargin: 4; top: parent.top; topMargin: 7 }
		text: (Settings.snakeBest > 0 ? "Best " + Settings.snakeBest + "   " : "") + "Score " + root.eaten
		color: Theme.text
		font { pixelSize: 15; weight: Font.Bold; family: "monospace" }
	}
	Rectangle {
		id: board
		width: root.cols * root.cell
		height: root.rows * root.cell
		anchors.horizontalCenter: parent.horizontalCenter
		y: 44
		radius: 14
		color: Qt.alpha(Theme.light ? "white" : "black", 0.3)

		// every other cell a little lighter, to judge distances by
		Canvas {
			anchors.fill: parent
			readonly property color shade: Qt.alpha(Theme.text, 0.035)
			onShadeChanged: requestPaint()
			onPaint: {
				const ctx = getContext("2d"), s = root.cell;
				ctx.clearRect(0, 0, width, height);
				ctx.fillStyle = shade;
				for (let y = 0; y < root.rows; y++) for (let x = y % 2; x < root.cols; x += 2) {
					if ((x === 0 || x === root.cols - 1) && (y === 0 || y === root.rows - 1)) continue; // the round corners
					ctx.fillRect(x * s, y * s, s, s);
				}
			}
		}
		Rectangle { anchors.fill: parent; radius: parent.radius; color: "transparent"; border { width: 1; color: Theme.cardEdge } }

		// the apple
		Item {
			id: apple
			visible: root.food !== null
			width: root.cell; height: root.cell
			x: (root.food?.[0] ?? 0) * root.cell
			y: (root.food?.[1] ?? 0) * root.cell
			NumberAnimation on scale { id: gulp; from: 0.2; to: 1; duration: 260; easing.type: Easing.OutBack; running: false }
			Rectangle {
				anchors { centerIn: parent; verticalCenterOffset: root.cell * 0.05 }
				width: root.cell * 0.68; height: width; radius: width / 2
				color: Theme.light ? "#d8364d" : Theme.danger
				Rectangle { x: parent.width * 0.2; y: parent.height * 0.18; width: parent.width * 0.24; height: width; radius: width / 2; color: Qt.alpha("white", 0.55) }
			}
			Rectangle {
				x: root.cell * 0.5; y: root.cell * 0.04
				width: root.cell * 0.28; height: root.cell * 0.15; radius: height / 2
				rotation: -28
				color: Theme.light ? "#23804b" : Theme.good
			}
		}

		Shape {
			anchors.fill: parent
			preferredRendererType: Shape.CurveRenderer
			ShapePath {
				fillColor: "transparent"
				strokeColor: root.skin
				strokeWidth: root.cell * 0.72
				joinStyle: ShapePath.RoundJoin
				capStyle: ShapePath.RoundCap
				PathPolyline { path: root.line.map(p => Qt.point((p[0] + 0.5) * root.cell, (p[1] + 0.5) * root.cell)) }
			}
		}
		// its eyes
		Item {
			visible: root.line.length > 0
			width: root.cell; height: root.cell
			x: (root.line[0]?.[0] ?? 0) * root.cell
			y: (root.line[0]?.[1] ?? 0) * root.cell
			// where the head is pointing: from the line itself
			rotation: {
				const a = root.line[0], b = root.line[1];
				return a && b ? Math.atan2(a[1] - b[1], a[0] - b[0]) * 180 / Math.PI : 0;
			}
			Repeater {
				model: [0.33, 0.67]
				Rectangle {
					required property real modelData
					x: root.cell * 0.6 - width / 2; y: root.cell * modelData - height / 2
					width: root.cell * 0.2; height: width; radius: width / 2
					color: Theme.light ? "white" : Theme.ink
				}
			}
		}

		// ---- Before, between and after runs ----
		Rectangle {
			anchors { centerIn: parent; verticalCenterOffset: -board.height * 0.2 } // clear of a new snake
			width: words.width + 44; height: words.height + 32
			radius: 18
			color: Theme.light ? Qt.alpha("white", 0.82) : Qt.alpha("#101013", 0.78)
			opacity: root.phase !== "running" ? 1 : 0
			visible: opacity > 0
			Behavior on opacity { NumberAnimation { duration: Theme.ms(180) } }
			Column {
				id: words
				anchors.centerIn: parent
				spacing: 6
				// what it says stays as it fades out
				property string said: "idle"
				readonly property string now: root.phase
				onNowChanged: if (now !== "running") said = now
				Text {
					anchors.horizontalCenter: parent.horizontalCenter
					text: ({ idle: "PLAY SNAKE", paused: "PAUSED", over: "GAME OVER", won: "YOU FILLED IT ALL!" })[words.said] ?? ""
					color: Theme.text
					font { pixelSize: 17; weight: Font.Bold; letterSpacing: 1.5 }
				}
				Text {
					visible: words.said === "over" || words.said === "won"
					anchors.horizontalCenter: parent.horizontalCenter
					text: (root.eaten === 1 ? "1 apple" : root.eaten + " apples") + (root.record ? ", your best yet!" : "")
					color: Theme.text
					font.pixelSize: 14
				}
				Text {
					anchors.horizontalCenter: parent.horizontalCenter
					horizontalAlignment: Text.AlignHCenter
					text: words.said === "paused" ? "Press Space to keep going" : words.said === "idle" ? "Press Space to start\nArrow keys or W A S D to steer" : "Press Space or click to play again"
					color: Theme.textDim
					font.pixelSize: 13
				}
			}
		}
	}

	// ---- Keys and clicks ----
	Keys.onPressed: e => {
		const way = ({ [Qt.Key_Up]: "up", [Qt.Key_W]: "up", [Qt.Key_Down]: "down", [Qt.Key_S]: "down",
			[Qt.Key_Left]: "left", [Qt.Key_A]: "left", [Qt.Key_Right]: "right", [Qt.Key_D]: "right" })[e.key];
		if (e.key === Qt.Key_Escape) root.leave();
		else if (way) { if (!e.isAutoRepeat) root.steer(way); }
		else if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) { if (!e.isAutoRepeat) root.go(); }
		else if (e.key === Qt.Key_P) { if (!e.isAutoRepeat && (root.phase === "running" || root.phase === "paused")) root.go(); }
		else return;
		e.accepted = true;
	}
	MouseArea {
		anchors.fill: parent
		cursorShape: Qt.PointingHandCursor
		onPressed: e => {
			root.forceActiveFocus();
			root.aim(mapToItem(board, e.x, e.y));
		}
	}
}
