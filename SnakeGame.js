// The rules of Snake (Snake.qml), apart from how it looks. A game is
// { cols, rows, body, way, turns, last, food, eaten, state }: `body` runs from the head to the tail,
// `way` is where it's heading, `turns` the ones still to come, `last` the spot the tail just left,
// and `state` is "running", "over" or "won".
.pragma library

const ways = { up: [0, -1], down: [0, 1], left: [-1, 0], right: [1, 0] };

// random: gives 0 to 1, as Math.random
function create(cols, rows, random) {
	const x = Math.floor(cols / 2) - 2, y = Math.floor(rows / 2);
	const game = { cols, rows, random: random ?? Math.random, body: [[x, y], [x - 1, y], [x - 2, y]], way: "right", turns: [], last: [x - 2, y], food: null, eaten: 0, state: "running" };
	feed(game);
	return game;
}

function same(a, b) { return a[0] === b[0] && a[1] === b[1]; }

// The next bite, on any free spot
function feed(game) {
	const taken = {};
	for (const [x, y] of game.body) taken[y * game.cols + x] = true;
	const free = [];
	for (let i = 0; i < game.cols * game.rows; i++) if (!taken[i]) free.push(i);
	const at = free.length ? free[Math.min(free.length - 1, Math.floor(game.random() * free.length))] : -1;
	game.food = at < 0 ? null : [at % game.cols, Math.floor(at / game.cols)];
}

// Asks for a turn. Up to three wait their turn, one a step, so quick corners aren't lost. Straight
// back, or the way it's heading already, isn't a turn.
function turn(game, way) {
	const from = ways[game.turns.length ? game.turns[game.turns.length - 1] : game.way], to = ways[way];
	if (!to || game.state !== "running" || game.turns.length >= 3 || from[0] === to[0] || from[1] === to[1]) return false;
	game.turns.push(way);
	return true;
}

// One step on. Says what came of it: "moved", "ate", "over" or "won"
function step(game) {
	if (game.state !== "running") return game.state;
	if (game.turns.length) game.way = game.turns.shift();
	const [dx, dy] = ways[game.way], head = [game.body[0][0] + dx, game.body[0][1] + dy];
	const eats = game.food !== null && same(head, game.food);
	// the tail moves on as the head comes in, unless it's growing
	const inTheWay = eats ? game.body : game.body.slice(0, -1);
	if (head[0] < 0 || head[1] < 0 || head[0] >= game.cols || head[1] >= game.rows || inTheWay.some(b => same(b, head))) return game.state = "over";
	game.last = game.body[game.body.length - 1];
	game.body = [head].concat(inTheWay);
	if (!eats) return "moved";
	game.eaten++;
	feed(game);
	if (game.food === null) return game.state = "won";
	return "ate";
}

// Seconds a step takes: quicker with every bite, up to twice as quick
function pace(game) { return Math.max(0.075, 0.15 - game.eaten * 0.002); }

// The middle of the snake as a line, `t` of the way (0 to 1) into its last step, in cells: only its
// ends and corners
function line(game, t) {
	const b = game.body, mix = (p, q) => [p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t];
	const all = [mix(b[1], b[0])].concat(b.slice(1), [mix(game.last, b[b.length - 1])]), out = [];
	for (const p of all) {
		const n = out.length;
		if (n && Math.abs(out[n - 1][0] - p[0]) + Math.abs(out[n - 1][1] - p[1]) < 0.001) continue;
		// on in the same line: longer, not another corner
		if (n > 1 && (out[n - 2][0] === out[n - 1][0] && out[n - 1][0] === p[0] || out[n - 2][1] === out[n - 1][1] && out[n - 1][1] === p[1])) out[n - 1] = p;
		else out.push(p);
	}
	return out;
}
