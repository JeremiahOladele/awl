import Quickshell
import QtQuick

// Something that sticks out of the border. Put one item inside; the glass grows to fit its
// implicitWidth/implicitHeight. Drag it off the border, drop it anywhere, or attach it to any edge.
Item {
	id: root

	// Unique per screen; used to remember the position.
	required property string name
	// Starting place: edges it is attached to ("top", "left", ... or a corner, "top left")
	// and its centre as a fraction of the screen.
	property string edges: "top"
	property real centerX: 0.5
	property real centerY: 0.5

	property real padding: Theme.padding
	default property alias content: holder.data
	readonly property alias hovered: hover.hovered
	readonly property bool attached: links.l || links.r || links.t || links.b
	property bool dragging: false

	// ---- used by Frame ----
	property string screenName: ""
	readonly property alias pressed: press.active
	readonly property Region region: Region { item: root.onScreen ? root : null }
	// In fullscreen a display leaves with the edge it is attached to; floating ones just hide.
	readonly property var shown: parent?.shown ?? ({ l: 1, t: 1, r: 1, b: 1 })
	readonly property real presence: attached ? Math.max(0, ...["l", "t", "r", "b"].filter(e => links[e]).map(e => shown[e]))
		: parent?.fullscreen ? 0 : 1
	readonly property bool onScreen: presence > 0
	readonly property point away: {
		const gone = 1 - presence;
		const dx = gone * (width + Theme.dock + 60), dy = gone * (height + Theme.border + 60);
		const main = ["l", "t", "r", "b"].filter(e => links[e]).sort((a, b) => shown[b] - shown[a])[0];
		return gone === 0 || !main ? Qt.point(0, 0)
			: main === "l" ? Qt.point(-dx, 0) : main === "r" ? Qt.point(dx, 0)
			: main === "t" ? Qt.point(0, -dy) : Qt.point(0, dy);
	}
	// Glass rectangle: the display itself, stretched past the screen edge where attached.
	readonly property rect glass: {
		const over = Theme.rounding;
		if (!onScreen) return Qt.rect(0, 0, 0, 0);
		const l = x - linkL * (x + over);
		const t = y - linkT * (y + over);
		const r = x + width + linkR * (areaW - x - width + over);
		const b = y + height + linkB * (areaH - y - height + over);
		return Qt.rect(l + away.x, t + away.y, r - l, b - t);
	}

	readonly property real areaW: parent?.width ?? 0
	readonly property real areaH: parent?.height ?? 0
	readonly property Item body: holder.children[0] ?? null
	readonly property real fitW: (body?.implicitWidth ?? 0) + padding * 2
	readonly property real fitH: (body?.implicitHeight ?? 0) + padding * 2

	property var links: ({ l: false, r: false, t: false, b: false })

	// Where it goes at full size, moved aside if an earlier display is already there.
	readonly property var slot: {
		const want = Qt.rect(restX(fitW), restY(fitH), fitW, fitH);
		const free = { rect: want, dx: 0, dy: 0 };
		if (dragging || !parent) return free;

		const taken = [];
		for (const other of parent.children) {
			if (other === root) break;
			if (other.slot && !other.dragging) taken.push(other.slot.rect);
		}
		const gap = Theme.spacing;
		const clear = r => taken.every(o => r.x >= o.x + o.width + gap || o.x >= r.x + r.width + gap
			|| r.y >= o.y + o.height + gap || o.y >= r.y + r.height + gap);
		if (clear(want)) return free;

		const alongX = links.t || links.b || !(links.l || links.r);
		const spots = [];
		for (const o of taken) {
			if (alongX) spots.push(Qt.rect(o.x - gap - fitW, want.y, fitW, fitH), Qt.rect(o.x + o.width + gap, want.y, fitW, fitH));
			else spots.push(Qt.rect(want.x, o.y - gap - fitH, fitW, fitH), Qt.rect(want.x, o.y + o.height + gap, fitW, fitH));
		}
		const away = r => Math.abs(r.x - want.x) + Math.abs(r.y - want.y);
		const fits = r => r.x >= inset.l && r.y >= inset.t
			&& r.x + r.width <= areaW - inset.r && r.y + r.height <= areaH - inset.b;
		const best = spots.filter(r => fits(r) && clear(r)).sort((a, b) => away(a) - away(b))[0];
		return best ? { rect: best, dx: best.x - want.x, dy: best.y - want.y } : free;
	}

	// Space windows leave for this display: { side, depth }, or null while it floats.
	// Uses the resting size, so growing on hover doesn't push windows around.
	property size restSize: Qt.size(0, 0)
	property var heldLinks: ({})
	readonly property var room: {
		const spots = [];
		if (slot.dy === 0 && heldLinks.t) spots.push({ side: "t", depth: inset.t + restSize.height });
		if (slot.dy === 0 && heldLinks.b) spots.push({ side: "b", depth: inset.b + restSize.height });
		if (slot.dx === 0 && heldLinks.l) spots.push({ side: "l", depth: inset.l + restSize.width });
		if (slot.dx === 0 && heldLinks.r) spots.push({ side: "r", depth: inset.r + restSize.width });
		// In a corner, only use the edge that costs windows the least.
		const cost = s => s.depth - Theme.sides[s.side];
		return spots.sort((a, b) => cost(a) - cost(b))[0] ?? null;
	}
	// Mid-drag, edges can be let go but not added; new ones count once dropped.
	onLinksChanged: heldLinks = !dragging ? links : {
		l: links.l && heldLinks.l, r: links.r && heldLinks.r,
		t: links.t && heldLinks.t, b: links.b && heldLinks.b
	}
	onFitWChanged: rest.restart()
	onFitHChanged: rest.restart()
	onHoveredChanged: rest.restart()
	Timer {
		id: rest
		interval: 50
		onTriggered: if (!root.hovered || root.restSize.width === 0) root.restSize = Qt.size(root.fitW, root.fitH)
	}

	function restX(w: real): real {
		if (links.l) return inset.l;
		if (links.r) return areaW - w - inset.r;
		return Math.max(inset.l, Math.min(areaW - w - inset.r, centerX * areaW - w / 2));
	}
	function restY(h: real): real {
		if (links.t) return inset.t;
		if (links.b) return areaH - h - inset.b;
		return Math.max(inset.t, Math.min(areaH - h - inset.b, centerY * areaH - h / 2));
	}

	// Edges connect when close and let go only when pulled well away.
	function updateLinks(): void {
		const near = (linked, distance) => distance < (linked ? Theme.detachAt : Theme.attachAt);
		const left = x - inset.l, right = areaW - x - width - inset.r;
		const top = y - inset.t, bottom = areaH - y - height - inset.b;
		links = {
			l: left <= right && near(links.l, left),
			r: right < left && near(links.r, right),
			t: top <= bottom && near(links.t, top),
			b: bottom < top && near(links.b, bottom)
		};
	}

	function release(): void {
		const fromX = x, fromY = y;
		centerX = (x + width / 2) / areaW;
		centerY = (y + height / 2) / areaH;
		dragging = false;
		heldLinks = links;
		// Start from where it was let go, then glide into place.
		glide.stop();
		offX = 0;
		offY = 0;
		offX = fromX - x;
		offY = fromY - y;
		glide.start();
		Layout.save(screenName, name, Object.assign({ x: centerX, y: centerY }, links));
	}

	readonly property var inset: Theme.insets
	property real dragX: 0
	property real dragY: 0
	property real offX: 0
	property real offY: 0
	property real slideX: slot.dx
	property real slideY: slot.dy
	property real linkL: links.l && slot.dx === 0 ? 1 : 0
	property real linkR: links.r && slot.dx === 0 ? 1 : 0
	property real linkT: links.t && slot.dy === 0 ? 1 : 0
	property real linkB: links.b && slot.dy === 0 ? 1 : 0

	visible: onScreen
	transform: Translate { x: root.away.x; y: root.away.y }
	width: fitW
	height: fitH
	x: dragging ? dragX : restX(width) + slideX + offX
	y: dragging ? dragY : restY(height) + slideY + offY

	component Flow: NumberAnimation { duration: Theme.ms(260); easing.type: Easing.OutCubic }
	component Bounce: NumberAnimation { duration: Theme.ms(420); easing.type: Easing.OutBack; easing.overshoot: 1.1 }

	Behavior on width { enabled: root.ready; Bounce {} }
	Behavior on height { enabled: root.ready; Bounce {} }
	Behavior on slideX { enabled: root.ready; Flow {} }
	Behavior on slideY { enabled: root.ready; Flow {} }
	Behavior on linkL { enabled: root.ready; Flow {} }
	Behavior on linkR { enabled: root.ready; Flow {} }
	Behavior on linkT { enabled: root.ready; Flow {} }
	Behavior on linkB { enabled: root.ready; Flow {} }

	ParallelAnimation {
		id: glide
		Bounce { target: root; property: "offX"; to: 0 }
		Bounce { target: root; property: "offY"; to: 0 }
	}

	// No animation while the shell is starting up.
	property bool ready: false
	Timer { running: true; interval: 300; onTriggered: root.ready = true }

	Component.onCompleted: {
		const saved = Layout.load(screenName, name);
		if (saved) {
			centerX = saved.x;
			centerY = saved.y;
			links = { l: saved.l, r: saved.r, t: saved.t, b: saved.b };
		} else {
			const on = edges.split(" ");
			links = { l: on.includes("left"), r: on.includes("right"), t: on.includes("top"), b: on.includes("bottom") };
		}
	}

	HoverHandler {
		id: hover
		cursorShape: root.dragging ? Qt.ClosedHandCursor : undefined
	}

	PointHandler {
		id: press
		acceptedButtons: Qt.LeftButton
	}

	DragHandler {
		id: drag
		target: null
		property point grab
		onActiveChanged: {
			if (active) {
				const p = centroid.scenePressPosition;
				grab = Qt.point(p.x - root.x, p.y - root.y);
				glide.stop();
				root.dragX = root.x;
				root.dragY = root.y;
				root.dragging = true;
			} else if (root.dragging) {
				root.release();
			}
		}
		onCentroidChanged: {
			if (!active || !root.dragging) return;
			const p = centroid.scenePosition;
			root.dragX = Math.max(root.inset.l, Math.min(root.areaW - root.width, p.x - grab.x));
			root.dragY = Math.max(0, Math.min(root.areaH - root.height, p.y - grab.y));
			root.updateLinks();
		}
	}

	// Clipped so content is revealed as the glass grows around it.
	Item {
		anchors.fill: parent
		clip: true
		Item {
			id: holder
			anchors.centerIn: parent
			width: root.body?.implicitWidth ?? 0
			height: root.body?.implicitHeight ?? 0
		}
	}
}
