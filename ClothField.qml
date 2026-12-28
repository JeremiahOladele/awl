import QtQuick

// A mesh of dots over the whole area, like a sheet of cloth held at its edges, under water: press
// anywhere and drag, and the nearest dot follows the cursor a little behind, pulling the ones around
// it with weight; let go and it drifts slowly back. At rest it hovers, rocked by a slow current.
// Moving the cursor over it pushes the dots gently aside. Used behind the side panel's "All up to
// date!" (PanelPlay.qml).
//
// All of it is drawn and moved on the GPU (shaders/cloth.vert, cloth.frag): the mesh has a vertex
// per dot, and the vertex shader moves each one from a few numbers set here: where the held dot sits,
// how far it is pulled, the cursor and the time. Here only the pull itself moves, as one weight on a
// spring in water. While nothing is touched it redraws about 30 times a second, for the current; not
// at all while hidden.
Item {
	id: root
	property bool active: true // on screen: it may move
	property real gap: 22 // between dots
	property color ink: Theme.text
	property color hot: Theme.slider // stretched dots lean toward this

	// ---- the feel of the water ----
	readonly property real drag: 0.88 // how much speed is kept each frame
	readonly property real home: 0.012 // how hard the pull drifts back once let go
	readonly property real follow: 0.12 // how fast a held dot catches up with the cursor
	readonly property real sway: 1.8 // how far the current rocks the dots
	readonly property real reach: 5 // how far a held dot can go, in dots: then it stops, however far the cursor goes

	readonly property int across: Math.max(1, Math.floor(width / gap)) // spaces between dots
	readonly property int down: Math.max(1, Math.floor(height / gap))

	property bool holding: false
	property vector2d grabAt: Qt.vector2d(-10000, -10000) // the held dot's own place, in the mesh, px
	property vector2d pull: Qt.vector2d(0, 0) // how far it is from there
	property vector2d speed: Qt.vector2d(0, 0)
	property vector2d cursor: Qt.vector2d(-10000, -10000)
	property real hover: 0
	property real time: 0

	// the pull, as a weight on a spring in water
	function step(dt: real): void {
		time += dt;
		if (holding) {
			let want = Qt.vector2d(Math.max(0, Math.min(width, cursor.x)) - field.x - grabAt.x,
				Math.max(0, Math.min(height, cursor.y)) - field.y - grabAt.y);
			// no further than `reach`, and less near the held edges, so it never pulls into a long line
			const edge = Math.min(grabAt.x - gap, (across + 1) * gap - grabAt.x, grabAt.y - gap, (down + 1) * gap - grabAt.y);
			const most = Math.min(gap * reach, gap + Math.max(0, edge) * 1.2);
			const far = Math.hypot(want.x, want.y);
			if (far > most) want = Qt.vector2d(want.x * most / far, want.y * most / far);
			const next = Qt.vector2d(pull.x + (want.x - pull.x) * follow, pull.y + (want.y - pull.y) * follow);
			speed = Qt.vector2d(next.x - pull.x, next.y - pull.y);
			pull = next;
		} else if (Math.abs(pull.x) + Math.abs(pull.y) + Math.abs(speed.x) + Math.abs(speed.y) > 0.02) {
			speed = Qt.vector2d(speed.x * drag - pull.x * home, speed.y * drag - pull.y * home);
			pull = Qt.vector2d(pull.x + speed.x, pull.y + speed.y);
		} else if (pull.x !== 0 || pull.y !== 0) {
			pull = Qt.vector2d(0, 0);
			speed = Qt.vector2d(0, 0);
		}
		const goal = mouse.containsMouse && !holding ? 1 : 0;
		if (hover !== goal) hover = Math.abs(goal - hover) < 0.02 ? goal : hover + (goal - hover) * 0.1;
	}
	// moving: every frame; still: the current alone, about 30 a second
	readonly property bool busy: holding || hover > 0 || mouse.containsMouse || pull.x !== 0 || pull.y !== 0
	FrameAnimation {
		running: root.active && root.visible && root.busy
		onTriggered: root.step(Math.min(0.05, frameTime))
	}
	Timer {
		interval: 33
		repeat: true
		running: root.active && root.visible && !root.busy
		onTriggered: root.step(0.033)
	}

	ShaderEffect {
		id: field
		// one space more than the dots on every side, so the edge dots are drawn whole
		width: (root.across + 2) * root.gap
		height: (root.down + 2) * root.gap
		x: (root.width - width) / 2
		y: (root.height - height) / 2
		mesh: GridMesh { resolution: Qt.size(root.across + 2, root.down + 2) }
		vertexShader: Qt.resolvedUrl("shaders/cloth.vert.qsb")
		fragmentShader: Qt.resolvedUrl("shaders/cloth.frag.qsb")
		blending: true
		property vector2d grid: Qt.vector2d(root.across, root.down)
		property vector2d grab: root.grabAt
		property vector2d pull: root.pull
		property vector2d cursor: Qt.vector2d(root.cursor.x - x, root.cursor.y - y)
		property real hover: root.hover
		property real time: root.time
		property real gap: root.gap
		property real sway: root.sway
		property color ink: root.ink
		property color hot: root.hot
	}

	MouseArea {
		id: mouse
		anchors.fill: parent
		hoverEnabled: true
		cursorShape: root.holding ? Qt.ClosedHandCursor : Qt.OpenHandCursor
		onPositionChanged: e => root.cursor = Qt.vector2d(e.x, e.y)
		onExited: root.cursor = Qt.vector2d(-10000, -10000)
		onPressed: e => {
			root.cursor = Qt.vector2d(e.x, e.y);
			// the nearest dot inside the edge
			const cx = Math.max(1, Math.min(root.across - 1, Math.round((e.x - field.x) / root.gap - 1)));
			const cy = Math.max(1, Math.min(root.down - 1, Math.round((e.y - field.y) / root.gap - 1)));
			root.pull = Qt.vector2d(0, 0);
			root.speed = Qt.vector2d(0, 0);
			root.grabAt = Qt.vector2d((cx + 1) * root.gap, (cy + 1) * root.gap);
			root.holding = true;
		}
		onReleased: root.holding = false
		onCanceled: root.holding = false
	}
}
