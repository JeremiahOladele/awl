.pragma library
// The calculator's sums (Calc.qml): work(text, { ans, degrees }) → { value } or { error, open }, where
// open means it only isn't finished yet. What's typed is read here, never run as code.

const constants = { pi: Math.PI, "π": Math.PI, e: Math.E, tau: 2 * Math.PI, "τ": 2 * Math.PI, phi: (1 + Math.sqrt(5)) / 2 };
const near = v => Math.abs(v) < 1e-15 ? 0 : v;
const functions = {
	sqrt: v => Math.sqrt(v), "√": v => Math.sqrt(v), cbrt: v => Math.cbrt(v), "∛": v => Math.cbrt(v),
	ln: v => Math.log(v), exp: v => Math.exp(v), abs: v => Math.abs(v),
	round: (v, n) => { const k = Math.pow(10, n || 0); return Math.round(v * k) / k; },
	floor: v => Math.floor(v), ceil: v => Math.ceil(v),
	min: (...a) => Math.min(...a), max: (...a) => Math.max(...a), sum: (...a) => a.reduce((s, v) => s + v, 0),
	avg: (...a) => a.reduce((s, v) => s + v, 0) / a.length
};
const angles = { sin: Math.sin, cos: Math.cos, tan: Math.tan };
const arcs = { asin: Math.asin, acos: Math.acos, atan: Math.atan };
const several = ["min", "max", "sum", "avg", "round", "log"]; // a comma in their brackets parts numbers

const has = (o, k) => Object.prototype.hasOwnProperty.call(o, k); // not what every object has, like “constructor”

class Trouble extends Error { constructor(text, open) { super(text); this.open = !!open; } }

function tokens(text) {
	const out = [], depth = []; // the open brackets: true for a function's with several numbers
	let i = 0;
	while (i < text.length) {
		const rest = text.slice(i);
		let m;
		if ((m = rest.match(/^\s+/))) { i += m[0].length; continue; }
		const listed = depth.length > 0 && depth[depth.length - 1];
		// 1,234,567.8 is one number, and so is 3,5; between a function's brackets a comma parts them
		if (!listed && (m = rest.match(/^\d{1,3}(,\d{3})+(?![\d,])(\.\d+)?/))) { out.push({ n: Number(m[0].replace(/,/g, "")) }); i += m[0].length; continue; }
		if (!listed && (m = rest.match(/^\d+,\d+(?![\d,.])/))) { out.push({ n: Number(m[0].replace(",", ".")) }); i += m[0].length; continue; }
		if ((m = rest.match(/^(\d+\.?\d*|\.\d+)(e[+-]?\d+)?/i))) { out.push({ n: Number(m[0]) }); i += m[0].length; continue; }
		if ((m = rest.match(/^\*\*/))) { out.push({ op: "^" }); i += 2; continue; }
		if ((m = rest.match(/^[a-z]+/i))) {
			const w = m[0].toLowerCase();
			i += m[0].length;
			if (w === "x") out.push({ op: "*" });
			else if (w === "of") out.push({ op: "*" });
			else if (w === "mod") out.push({ op: "mod" });
			else if (w === "ans" || has(constants, w) || has(functions, w) || has(angles, w) || has(arcs, w) || w === "log") out.push({ name: w });
			else throw new Trouble(`“${m[0]}” isn't something I know`);
			continue;
		}
		const c = rest[0];
		i++;
		if (c === "(" || c === "[") {
			const before = out[out.length - 1];
			depth.push(!!before && several.includes(before.name));
			out.push({ op: "(" });
		} else if (c === ")" || c === "]") { depth.pop(); out.push({ op: ")" }); }
		else if (has(constants, c) || c === "√" || c === "∛") out.push({ name: c });
		else if ("×·∙".includes(c)) out.push({ op: "*" });
		else if ("÷:".includes(c)) out.push({ op: "/" });
		else if ("−–—".includes(c)) out.push({ op: "-" });
		else if (c === "²") out.push({ op: "²" });
		else if (c === "³") out.push({ op: "³" });
		else if ("+-*/^%!°,;".includes(c)) out.push({ op: c === ";" ? "," : c });
		else if (c === "=" && !text.slice(i).trim()) continue; // "2+2="
		else throw new Trouble(`“${c}” doesn't belong here`);
	}
	return out;
}

function work(text, how) {
	const degrees = how?.degrees ?? true, ans = how?.ans ?? 0;
	let t, at = 0;
	const peek = () => t[at] ?? {};
	const take = op => { if (peek().op !== op) return false; at++; return true; };
	const starts = x => x.n !== undefined || x.name !== undefined || x.op === "(";

	// every part gives { v, pct }: pct for a bare percentage, which + and − take of what is before it
	function sum() {
		let a = product();
		for (;;) {
			const op = peek().op;
			if (op !== "+" && op !== "-") return a;
			at++;
			const b = product(), d = b.pct ? a.v * b.v : b.v;
			a = { v: op === "+" ? a.v + d : a.v - d };
		}
	}
	function product() {
		let a = signed();
		for (;;) {
			const x = peek();
			if (x.op === "*") { at++; a = { v: a.v * signed().v }; }
			else if (x.op === "/") {
				at++;
				const b = signed().v;
				if (b === 0) throw new Trouble("Nothing can be divided by zero");
				a = { v: a.v / b };
			} else if (x.op === "mod") {
				at++;
				const b = signed().v;
				if (b === 0) throw new Trouble("Nothing can be divided by zero");
				a = { v: a.v - b * Math.floor(a.v / b) };
			} else if (x.name !== undefined || x.op === "(") a = { v: a.v * power().v }; // 2π, 3(4+1)
			else if (x.n !== undefined) throw new Trouble("Something is missing between two numbers");
			else return a;
		}
	}
	function signed() {
		if (take("-")) { const b = signed(); return { v: -b.v, pct: b.pct }; }
		if (take("+")) return signed();
		return power();
	}
	function power() {
		const a = ended();
		if (!take("^")) return a;
		const v = Math.pow(a.v, signed().v);
		if (isNaN(v)) throw new Trouble("That root isn't a real number");
		return { v: v };
	}
	function ended() {
		let a = one();
		for (;;) {
			const op = peek().op;
			if (op === "!") { at++; a = { v: factorial(a.v) }; }
			else if (op === "²") { at++; a = { v: a.v * a.v }; }
			else if (op === "³") { at++; a = { v: a.v * a.v * a.v }; }
			else if (op === "°") { at++; a = { v: degrees ? a.v : a.v * Math.PI / 180 }; }
			else if (op === "%") {
				at++;
				if (starts(peek()) && peek().name === undefined) { // 17 % 5: what is left over
					const b = ended().v;
					if (b === 0) throw new Trouble("Nothing can be divided by zero");
					a = { v: a.v - b * Math.floor(a.v / b) };
				} else a = { v: a.v / 100, pct: true };
			} else return a;
		}
	}
	function factorial(n) {
		if (n < 0 || n !== Math.floor(n)) throw new Trouble("Only whole numbers from 0 have a factorial");
		if (n > 170) throw new Trouble("Too big to work out");
		let r = 1;
		for (let i = 2; i <= n; i++) r *= i;
		return r;
	}
	function one() {
		const x = peek();
		if (x.op === undefined && x.n === undefined && x.name === undefined) throw new Trouble("Not finished yet", true);
		at++;
		if (x.n !== undefined) return { v: x.n };
		if (x.op === "(") {
			const a = sum();
			if (!take(")") && at < t.length) throw new Trouble("A bracket is missing");
			return a.pct ? a : { v: a.v };
		}
		if (x.name === undefined) throw new Trouble("Something is missing before “" + ({ "*": "×", "/": "÷", "-": "−" }[x.op] ?? x.op) + "”");
		if (x.name === "ans") return { v: ans };
		if (has(constants, x.name)) return { v: constants[x.name] };
		const args = [];
		if (take("(")) {
			do args.push(sum().v); while (take(","));
			if (!take(")") && at < t.length) throw new Trouble("A bracket is missing");
		} else args.push(peek().op === "-" ? signed().v : power().v); // √9, sin 30
		return { v: call(x.name, args) };
	}
	function call(name, args) {
		const v = args[0], turn = degrees ? Math.PI / 180 : 1;
		let r;
		if (has(angles, name)) {
			if (name === "tan" && Math.abs(Math.cos(v * turn)) < 1e-15) throw new Trouble("The tangent has no value there");
			r = near(angles[name](v * turn));
		} else if (has(arcs, name)) r = arcs[name](v) / turn;
		else if (name === "log") r = args.length > 1 ? Math.log(v) / Math.log(args[1]) : Math.log10(v);
		else r = functions[name](...args);
		if (isNaN(r)) throw new Trouble(name.includes("sqrt") || name === "√" ? "A negative number has no real root" : "That has no value there");
		return r;
	}

	try {
		t = tokens(String(text));
		if (!t.length) return { error: "", open: true };
		const a = sum();
		if (at < t.length) throw new Trouble(peek().op === ")" ? "One bracket too many" : "This doesn't fit together");
		if (!isFinite(a.v)) throw new Trouble("Too big to work out");
		return { value: a.v };
	} catch (e) {
		if (e instanceof Trouble) return { error: e.message, open: e.open };
		return { error: "This can't be worked out", open: false };
	}
}

// As a plain number, to copy or go on with: 12 digits, which hides that 0.1 + 0.2 is 0.30000000000000004
function plain(v) {
	if (Number.isInteger(v) && Math.abs(v) < 1e15) return String(v);
	return String(Number(v.toPrecision(12)));
}
// To read: 1,234,567.89, or 6.02×10²³
function pretty(v) {
	const text = plain(v).replace("-", "−");
	if (text.includes("e")) {
		const [m, p] = text.split("e");
		return m + "×10" + p.replace("+", "").replace(/./g, c => "⁰¹²³⁴⁵⁶⁷⁸⁹"["0123456789".indexOf(c)] ?? "⁻");
	}
	const [whole, part] = text.split(".");
	return whole.replace(/\B(?=(\d{3})+(?!\d))/g, ",") + (part ? "." + part : "");
}
// Does what is typed in the start menu look like a sum? "sure" (goes first), "maybe" (a date or a
// version could look so too: goes after what was found) or ""
function looksLikeSum(text) {
	const s = text.trim();
	if (!/\d|π|\b(pi|ans)\b/i.test(s) || !/[+\-−*/×÷^%!²³√∛°]|\d\s*x\s*\d|\b(sqrt|cbrt|sin|cos|tan|asin|acos|atan|ln|log|abs|exp|mod|of|min|max|avg|sum|round|floor|ceil)\b/i.test(s)) return "";
	if (/^\d+%$/.test(s)) return "";
	return /^\d+([-/.]\d+)+$/.test(s) && !/^\d+\/\d+$/.test(s) ? "maybe" : "sure";
}
