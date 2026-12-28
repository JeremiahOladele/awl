
// ---- awl: running it (awl's own code again) ----
// Quiet: a panel on the desktop doesn't beep (the sounds stay unloaded, so none play).
Runner.prototype.loadSounds = function () {};
// The QML Canvas already draws at the screen's own sharpness: the game's own doubling is left out.
Runner.updateCanvasScaling = function () { return false; };
// The page is taller than the game's strip: the ground runs along its bottom and the score sits at
// its top. Every frame clears all of it, not only the strip.
Runner.prototype.clearCanvas = function () {
	const q = page.ctx;
	q.save();
	q.setTransform(1, 0, 0, 1, 0, 0);
	q.clearRect(0, 0, page.width, page.height);
	q.restore();
};
const meterUpdate = DistanceMeter.prototype.update;
DistanceMeter.prototype.update = function () {
	const q = page.ctx;
	q.save();
	q.translate(0, page.scoreY - page.groundY);
	const r = meterUpdate.apply(this, arguments);
	q.restore();
	return r;
};

let runner = null;
function start(host) {
	page = host;
	base();
	new Runner(".interstitial-wrapper");
	runner = Runner.instance_;
	runner.initializeHighScore(host.bestSoFar);
}
// Where the game's own drawing starts: its strip, at the bottom of the page
function base() { page.ctx.setTransform(1, 0, 0, 1, 0, page.groundY); }
function phase() {
	if (!runner) return "idle";
	return runner.crashed ? "over" : runner.paused ? "paused" : runner.activated ? "running" : "idle";
}
function key(type, code) {
	if (runner) document.dispatchEvent(new KeyboardEvent(type, { keyCode: code }));
}
// A click: offsets as the score counts them, for clicking the best score (twice clears it)
function pointer(type, x, y) {
	if (runner) document.dispatchEvent({ type: type, button: 0, target: runner.canvas, offsetX: x, offsetY: y - page.scoreY, clientX: x, clientY: y, preventDefault() {} });
}
function pause() {
	if (runner && runner.activated && runner.playing && !runner.crashed) runner.stop();
}
function resume() {
	if (runner && runner.paused && !runner.crashed) {
		runner.tRex.reset();
		runner.play();
	}
}
// Draws it again as it is: after a resize or a new color. A run in progress draws its next frame anyway.
function redraw() {
	if (!runner) return;
	base();
	if (runner.playing && !runner.paused) return;
	runner.adjustDimensions();
	if (runner.crashed) runner.paused = false; // adjustDimensions stops what isn't running: a crash stays a crash
}
function resized() { if (runner) { base(); window.dispatchEvent({ type: "resize" }); } }
function darkChanged() { for (const fn of darkness.listeners) fn({ matches: darkness.matches }); }
function crashed() { return !!runner && runner.crashed; }
function introDone() { if (runner) runner.containerEl.dispatchEvent({ type: Runner.events.ANIM_END }); }
function isBox(el) { return !!runner && el === runner.containerEl; }
