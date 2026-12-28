// ---- awl: a stand-in for the web page the game expects (awl's own code, not Chromium's) ----
// The game below is Chromium's, unchanged but for one thing: Qt's JavaScript doesn't know class
// fields, so the few it has are set in their constructors (tools/dino.py does that). It was
// written for Chromium's offline error page: it looks up
// that page's elements, draws on an HTML canvas and listens to the document's keys. Here there is no
// page, so these few objects play its part, and `page` (the DinoRunner item, set by start()) does
// the real work: its QML Canvas, its size, its keys.
var page = null;

// Timers, run by DinoRunner every few frames (QML has no setInterval)
const timers = [];
let lastTimer = 0;
function setInterval(fn, ms) {
	const wait = Math.max(10, ms || 0);
	timers.push({ id: ++lastTimer, fn: fn, wait: wait, due: Date.now() + wait, again: true });
	return lastTimer;
}
function setTimeout(fn, ms) {
	const id = setInterval(fn, ms);
	timers[timers.length - 1].again = false;
	return id;
}
function clearInterval(id) {
	const i = timers.findIndex(t => t.id === id);
	if (i >= 0) timers.splice(i, 1);
}
const clearTimeout = clearInterval;
function runTimers() {
	const now = Date.now();
	for (const t of timers.slice()) {
		if (now < t.due) continue;
		if (t.again) t.due = now + t.wait;
		else clearInterval(t.id);
		t.fn();
	}
}
function requestAnimationFrame(fn) { return page ? page.frame(fn) : 0; }
function cancelAnimationFrame(id) { if (page && id) page.unframe(id); }
const performance = { now() { return Date.now(); } };
function atob() { return ""; }

// Elements: they only need to hold what is set on them, and pass events on
class ClassList {
	constructor() { this.names = {}; }
	add(...names) { for (const n of names) this.names[n] = true; }
	remove(...names) { for (const n of names) delete this.names[n]; }
	contains(n) { return !!this.names[n]; }
	toggle(n, force) {
		const on = force === undefined ? !this.names[n] : !!force;
		if (on) this.names[n] = true;
		else delete this.names[n];
		return on;
	}
}
// A style tells the page when the game widens its box (its opening) or sets its width
class Style {
	constructor(el) { this.el = el; this.w = ""; this.anim = ""; }
	get width() { return this.w; }
	set width(v) { this.w = v; if (page) page.styled(this.el); }
	get webkitAnimation() { return this.anim; }
	set webkitAnimation(v) { this.anim = v; if (page) page.styled(this.el); }
}
const events = {
	addEventListener(type, fn) { (this.handlers[type] = this.handlers[type] || []).push(fn); },
	removeEventListener(type, fn) {
		const list = this.handlers[type] || [];
		const i = list.indexOf(fn);
		if (i >= 0) list.splice(i, 1);
	},
	dispatchEvent(e) {
		for (const fn of (this.handlers[e.type] || []).slice()) {
			if (typeof fn === "function") fn.call(this, e);
			else fn.handleEvent(e);
		}
		return true;
	}
};
class El {
	constructor(tag) {
		this.tagName = String(tag || "div").toUpperCase();
		this.handlers = {};
		this.attributes = {};
		this.children = [];
		this.parentNode = null;
		this.textContent = "";
		this.className = "";
		this.dir = "";
		this.checked = false;
		this.style = new Style(this);
		this.classList = new ClassList();
	}
	setAttribute(k, v) { this.attributes[k] = String(v); if (k === "checked") this.checked = true; }
	getAttribute(k) { return k in this.attributes ? this.attributes[k] : null; }
	removeAttribute(k) { delete this.attributes[k]; }
	appendChild(child) { this.children.push(child); child.parentNode = this; return child; }
	insertBefore(child) { return this.appendChild(child); }
	removeChild(child) { this.children = this.children.filter(c => c !== child); return child; }
	querySelector() { return null; }
	querySelectorAll() { return []; }
	get offsetWidth() { return page ? page.width : 600; }
	get offsetHeight() { return page ? page.height : 150; }
	getBoundingClientRect() { return { x: 0, y: 0, top: 0, left: 0, width: this.offsetWidth, height: this.offsetHeight, right: this.offsetWidth, bottom: this.offsetHeight }; }
	focus() {}
	blur() {}
}
Object.assign(El.prototype, events);

// The sprite sheet: the recolored picture the page holds (page.sheet). The game is told the screen is
// sharp (devicePixelRatio 2), so it uses its big sheet and finds its sprites there itself.
const sheet = { sheet: true, complete: true, src: "", addEventListener() {} };

// What the game draws with, passed on to the QML Canvas's own
class Ctx {
	constructor() { this.box = null; }
	get q() { return page.ctx; }
	get fillStyle() { return this.q.fillStyle; }
	set fillStyle(v) { this.q.fillStyle = v; }
	get globalAlpha() { return this.q.globalAlpha; }
	set globalAlpha(v) { this.q.globalAlpha = v; }
	get webkitBackingStorePixelRatio() { return 1; }
	save() { this.q.save(); }
	restore() { this.q.restore(); }
	scale(x, y) { this.q.scale(x, y); }
	translate(x, y) { this.q.translate(x, y); }
	clearRect(x, y, w, h) { this.q.clearRect(x, y, w, h); }
	// The game paints a box in the page's own color to hide something (the best score, blinking):
	// on glass that is clearing it
	rect(x, y, w, h) { this.box = [x, y, w, h]; }
	fill() { if (this.box) this.q.clearRect(this.box[0], this.box[1], this.box[2], this.box[3]); this.box = null; }
	drawImage(img, sx, sy, sw, sh, dx, dy, dw, dh) {
		if (!img || !img.sheet || !page.sheet || !(sw > 0 && sh > 0 && dw > 0 && dh > 0)) return;
		this.q.drawImage(page.sheet, sx, sy, sw, sh, dx, dy, dw, dh);
	}
}
class CanvasEl extends El {
	constructor() { super("canvas"); this.width = 300; this.height = 150; this.ctx = new Ctx(); }
	getContext() { return this.ctx; }
}

const documentElement = new El("html");
const outer = new El("div"); // the box the game goes in: as wide as the page
const document = Object.assign({
	handlers: {},
	documentElement: documentElement,
	firstElementChild: documentElement,
	body: new El("body"),
	title: "",
	hidden: false,
	webkitHidden: false,
	visibilityState: "visible",
	styleSheets: [{ insertRule() {} }],
	createElement(tag) { return tag === "canvas" ? new CanvasEl() : new El(tag); },
	getElementById(id) {
		if (id.indexOf("offline-resources-") === 0) return sheet;
		if (id === "offline-resources") return new El("div");
		return null;
	},
	querySelector(selector) { return selector === ".interstitial-wrapper" ? outer : new El("div"); },
	querySelectorAll() { return []; }
}, events);
const darkness = {
	listeners: [],
	get matches() { return page ? page.dark : true; },
	addListener(fn) { this.listeners.push(fn); },
	addEventListener(type, fn) { this.listeners.push(fn); }
};
const window = Object.assign({
	handlers: {},
	navigator: { userAgent: "awl", getGamepads() { return []; } },
	devicePixelRatio: 2,
	innerWidth: 600,
	innerHeight: 150,
	// The page's link to the browser: here it keeps the best score
	errorPageController: {
		trackEasterEgg() {},
		updateEasterEggHighScore(score) { if (page) page.best(score); },
		resetEasterEggHighScore() { if (page) page.best(0); }
	},
	// The one question asked: is it dark? Dark glass is: the game shows its night sky
	matchMedia() { return darkness; },
	getComputedStyle() { return { paddingLeft: "0px", paddingRight: "0px" }; }
}, events);
const navigator = window.navigator;
const errorPageController = window.errorPageController;
const loadTimeData = { valueExists() { return false; }, getValue() { return null; }, getString() { return ""; } };
class AudioContext { constructor() { this.currentTime = 0; this.state = "running"; } resume() {} }
class KeyboardEvent {
	constructor(type, init) { this.type = type; this.target = document.body; Object.assign(this, init || {}); }
	preventDefault() {}
}
// ---- Chromium's code follows ----
