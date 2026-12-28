pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// The converter (start menu › Convert): three tabs.
//  Files: a file goes in and comes out as another type (scripts/convert.py does it), to copy or save.
//  Units: length, weight, volume, temperature, speed and more, worked out here.
//  Money: currencies, at rates fetched once a few hours by scripts/rates.py and kept for offline use.
// ConvertPanel.qml is what it looks like. Like the compressor, a file keeps converting with the menu closed.
Singleton {
	id: root
	readonly property string script: Quickshell.shellPath("scripts/convert.py")
	readonly property string home: Quickshell.env("HOME")
	readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || home + "/.local/state") + "/awl"
	readonly property string cacheDir: (Quickshell.env("XDG_CACHE_HOME") || home + "/.cache") + "/awl"

	property int tab: 0  // 0 files, 1 units, 2 money

	property string note: ""
	function say(text: string): void { note = text; quiet.restart(); }
	Timer { id: quiet; interval: 3500; onTriggered: root.note = "" }

	// ---------------------------------------------------------------- remembered between uses
	property var lastTarget: ({})  // per kind of file, the type it last became
	FileView {
		id: memory
		path: root.stateDir + "/convert.json"
		printErrors: false
		blockLoading: true
		onLoaded: {
			let m; try { m = JSON.parse(text()); } catch (e) { return; }
			root.tab = m.tab ?? 0;
			root.lastTarget = m.lastTarget ?? {};
			if (m.unitKind !== undefined && root.unitKinds[m.unitKind]) root.unitKind = m.unitKind;
			root.unitFrom = m.unitFrom ?? root.unitFrom;
			root.unitTo = m.unitTo ?? root.unitTo;
			root.unitAmount = m.unitAmount ?? root.unitAmount;
			root.money = m.money ?? root.money;
			root.moneyTo = m.moneyTo ?? root.moneyTo;
			root.moneyAmount = m.moneyAmount ?? root.moneyAmount;
		}
	}
	function remember(): void { saveLater.restart(); }
	Timer {
		id: saveLater
		interval: 800
		onTriggered: Quickshell.execDetached(["sh", "-c", 'mkdir -p "$(dirname "$1")" && printf "%s" "$2" > "$1"', "sh", memory.path,
			JSON.stringify({ tab: root.tab, lastTarget: root.lastTarget, unitKind: root.unitKind, unitFrom: root.unitFrom, unitTo: root.unitTo,
				unitAmount: root.unitAmount, money: root.money, moneyTo: root.moneyTo, moneyAmount: root.moneyAmount })])
	}
	onTabChanged: remember()

	// ---------------------------------------------------------------- numbers
	// What was typed, as a number: "1,250.5", "3/4" and "12*3+1" all work
	function read(text: string): real {
		const t = String(text).replace(/,/g, "").replace(/\s+/g, "").replace(/×/g, "*").replace(/÷/g, "/");
		if (t === "") return NaN;
		if (!/^[0-9.+\-*/()%e]+$/i.test(t)) return NaN;
		try { const v = Function('"use strict"; return (' + t + ')')(); return typeof v === "number" ? v : NaN; } catch (e) { return NaN; }
	}
	function group(digits: string): string { return digits.replace(/\B(?=(\d{3})+(?!\d))/g, ","); }
	// For showing: about eight significant digits, grouped in thousands
	function show(v: real, decimals: int): string {
		if (!isFinite(v)) return "—";
		const a = Math.abs(v);
		if (a !== 0 && (a >= 1e15 || a < 1e-7)) return v.toExponential(4).replace(/\.?0+e/, "e");
		let s;
		if (decimals >= 0) s = v.toFixed(a > 0 && a < Math.pow(10, -decimals) ? Math.min(8, decimals + 3) : decimals);
		else s = String(parseFloat(v.toPrecision(8)));
		if (s.includes("e")) return s;
		const neg = s.startsWith("-"), parts = s.replace("-", "").split(".");
		return (neg ? "-" : "") + group(parts[0]) + (parts[1] ? "." + parts[1] : "");
	}

	// ---------------------------------------------------------------- units
	// Each unit: a name, a short one, and how many of the kind's base unit one of it is
	// (or `to`/`from` the base for the ones that aren't plain multiples)
	readonly property var unitKinds: [
		{ name: "Length", icon: "slash", from: "km", to: "mi", units: [
			{ s: "mm", name: "Millimetres", f: 0.001 }, { s: "cm", name: "Centimetres", f: 0.01 }, { s: "m", name: "Metres", f: 1 },
			{ s: "km", name: "Kilometres", f: 1000 }, { s: "in", name: "Inches", f: 0.0254 }, { s: "ft", name: "Feet", f: 0.3048 },
			{ s: "yd", name: "Yards", f: 0.9144 }, { s: "mi", name: "Miles", f: 1609.344 }, { s: "nmi", name: "Nautical miles", f: 1852 },
			{ s: "µm", name: "Micrometres", f: 1e-6 }, { s: "ly", name: "Light years", f: 9.4607304725808e15 } ] },
		{ name: "Weight", icon: "box", from: "kg", to: "lb", units: [
			{ s: "mg", name: "Milligrams", f: 1e-6 }, { s: "g", name: "Grams", f: 0.001 }, { s: "kg", name: "Kilograms", f: 1 },
			{ s: "t", name: "Tonnes", f: 1000 }, { s: "oz", name: "Ounces", f: 0.028349523125 }, { s: "lb", name: "Pounds", f: 0.45359237 },
			{ s: "st", name: "Stone", f: 6.35029318 }, { s: "ton", name: "US tons", f: 907.18474 }, { s: "LT", name: "UK tons", f: 1016.0469088 },
			{ s: "ct", name: "Carats", f: 0.0002 } ] },
		{ name: "Volume", icon: "drop", from: "l", to: "gal", units: [
			{ s: "ml", name: "Millilitres", f: 0.001 }, { s: "l", name: "Litres", f: 1 }, { s: "m³", name: "Cubic metres", f: 1000 },
			{ s: "tsp", name: "Teaspoons (US)", f: 0.00492892159375 }, { s: "tbsp", name: "Tablespoons (US)", f: 0.01478676478125 },
			{ s: "fl oz", name: "Fluid ounces (US)", f: 0.0295735295625 }, { s: "cup", name: "Cups (US)", f: 0.2365882365 },
			{ s: "pt", name: "Pints (US)", f: 0.473176473 }, { s: "qt", name: "Quarts (US)", f: 0.946352946 },
			{ s: "gal", name: "Gallons (US)", f: 3.785411784 }, { s: "imp pt", name: "Pints (UK)", f: 0.56826125 },
			{ s: "imp gal", name: "Gallons (UK)", f: 4.54609 }, { s: "ft³", name: "Cubic feet", f: 28.316846592 },
			{ s: "in³", name: "Cubic inches", f: 0.016387064 } ] },
		{ name: "Temperature", icon: "temp", from: "°C", to: "°F", units: [
			{ s: "°C", name: "Celsius", to: v => v, back: v => v },
			{ s: "°F", name: "Fahrenheit", to: v => (v - 32) * 5 / 9, back: v => v * 9 / 5 + 32 },
			{ s: "K", name: "Kelvin", to: v => v - 273.15, back: v => v + 273.15 } ] },
		{ name: "Speed", icon: "gauge", from: "km/h", to: "mph", units: [
			{ s: "km/h", name: "Kilometres an hour", f: 1 / 3.6 }, { s: "mph", name: "Miles an hour", f: 0.44704 },
			{ s: "m/s", name: "Metres a second", f: 1 }, { s: "kn", name: "Knots", f: 1852 / 3600 },
			{ s: "ft/s", name: "Feet a second", f: 0.3048 }, { s: "Mach", name: "Mach (at 20 °C)", f: 343 } ] },
		{ name: "Area", icon: "grid", from: "m²", to: "ft²", units: [
			{ s: "mm²", name: "Square millimetres", f: 1e-6 }, { s: "cm²", name: "Square centimetres", f: 1e-4 },
			{ s: "m²", name: "Square metres", f: 1 }, { s: "ha", name: "Hectares", f: 1e4 }, { s: "km²", name: "Square kilometres", f: 1e6 },
			{ s: "in²", name: "Square inches", f: 0.00064516 }, { s: "ft²", name: "Square feet", f: 0.09290304 },
			{ s: "yd²", name: "Square yards", f: 0.83612736 }, { s: "ac", name: "Acres", f: 4046.8564224 },
			{ s: "mi²", name: "Square miles", f: 2589988.110336 } ] },
		{ name: "Time", icon: "history", from: "h", to: "min", units: [
			{ s: "ms", name: "Milliseconds", f: 0.001 }, { s: "s", name: "Seconds", f: 1 }, { s: "min", name: "Minutes", f: 60 },
			{ s: "h", name: "Hours", f: 3600 }, { s: "d", name: "Days", f: 86400 }, { s: "wk", name: "Weeks", f: 604800 },
			{ s: "mo", name: "Months (average)", f: 2629746 }, { s: "yr", name: "Years", f: 31556952 } ] },
		{ name: "Data", icon: "disk", from: "GB", to: "GiB", units: [
			{ s: "bit", name: "Bits", f: 0.125 }, { s: "B", name: "Bytes", f: 1 }, { s: "KB", name: "Kilobytes", f: 1e3 },
			{ s: "MB", name: "Megabytes", f: 1e6 }, { s: "GB", name: "Gigabytes", f: 1e9 }, { s: "TB", name: "Terabytes", f: 1e12 },
			{ s: "KiB", name: "Kibibytes", f: 1024 }, { s: "MiB", name: "Mebibytes", f: 1048576 },
			{ s: "GiB", name: "Gibibytes", f: 1073741824 }, { s: "TiB", name: "Tebibytes", f: 1099511627776 },
			{ s: "Mbit", name: "Megabits", f: 125000 }, { s: "Gbit", name: "Gigabits", f: 125000000 } ] },
		{ name: "Energy", icon: "bolt", from: "kcal", to: "kJ", units: [
			{ s: "J", name: "Joules", f: 1 }, { s: "kJ", name: "Kilojoules", f: 1000 }, { s: "cal", name: "Calories", f: 4.184 },
			{ s: "kcal", name: "Kilocalories", f: 4184 }, { s: "Wh", name: "Watt hours", f: 3600 }, { s: "kWh", name: "Kilowatt hours", f: 3.6e6 },
			{ s: "BTU", name: "British thermal units", f: 1055.05585262 }, { s: "eV", name: "Electronvolts", f: 1.602176634e-19 } ] },
		{ name: "Power", icon: "power", from: "kW", to: "hp", units: [
			{ s: "W", name: "Watts", f: 1 }, { s: "kW", name: "Kilowatts", f: 1000 }, { s: "MW", name: "Megawatts", f: 1e6 },
			{ s: "hp", name: "Horsepower", f: 745.69987158227 }, { s: "PS", name: "Metric horsepower", f: 735.49875 },
			{ s: "BTU/h", name: "BTU an hour", f: 0.29307107 } ] },
		{ name: "Pressure", icon: "down", from: "bar", to: "psi", units: [
			{ s: "Pa", name: "Pascals", f: 1 }, { s: "kPa", name: "Kilopascals", f: 1000 }, { s: "bar", name: "Bar", f: 1e5 },
			{ s: "atm", name: "Atmospheres", f: 101325 }, { s: "psi", name: "Pounds per square inch", f: 6894.757293168 },
			{ s: "mmHg", name: "Millimetres of mercury", f: 133.322387415 } ] },
		{ name: "Fuel", icon: "drop", from: "l/100km", to: "mpg", units: [
			{ s: "km/l", name: "Kilometres per litre", f: 1 },
			{ s: "l/100km", name: "Litres per 100 km", to: v => 100 / v, back: v => 100 / v },
			{ s: "mpg", name: "Miles per gallon (US)", f: 0.425143707 }, { s: "mpg UK", name: "Miles per gallon (UK)", f: 0.354006189 } ] }
	]
	property int unitKind: 0
	property string unitFrom: "km"
	property string unitTo: "mi"
	property string unitAmount: "1"
	readonly property var kind: unitKinds[unitKind]
	function unit(s: string): var { return kind.units.find(u => u.s === s) ?? kind.units[0]; }
	function pickKind(i: int): void {
		if (i === unitKind) return;
		unitKind = i;
		unitFrom = unitKinds[i].from;
		unitTo = unitKinds[i].to;
		remember();
	}
	function units(v: real, from: string, to: string): real {
		const a = unit(from), b = unit(to);
		const base = a.to ? a.to(v) : v * a.f;
		return b.back ? b.back(base) : base / b.f;
	}
	readonly property real unitValue: read(unitAmount)
	readonly property real unitResult: units(unitValue, unitFrom, unitTo)
	function swapUnits(): void {
		const f = unitFrom;
		if (isFinite(unitResult)) unitAmount = show(unitResult, -1).replace(/,/g, "");
		unitFrom = unitTo; unitTo = f;
		remember();
	}

	// ---------------------------------------------------------------- money
	readonly property var currencyNames: ({
		USD: "US dollar", EUR: "Euro", GBP: "British pound", JPY: "Japanese yen", CNY: "Chinese yuan", CAD: "Canadian dollar",
		AUD: "Australian dollar", CHF: "Swiss franc", INR: "Indian rupee", KRW: "South Korean won", MXN: "Mexican peso",
		BRL: "Brazilian real", RUB: "Russian ruble", TRY: "Turkish lira", ZAR: "South African rand", SEK: "Swedish krona",
		NOK: "Norwegian krone", DKK: "Danish krone", PLN: "Polish złoty", CZK: "Czech koruna", HUF: "Hungarian forint",
		RON: "Romanian leu", BGN: "Bulgarian lev", ISK: "Icelandic króna", UAH: "Ukrainian hryvnia", NZD: "New Zealand dollar",
		SGD: "Singapore dollar", HKD: "Hong Kong dollar", TWD: "New Taiwan dollar", THB: "Thai baht", MYR: "Malaysian ringgit",
		IDR: "Indonesian rupiah", PHP: "Philippine peso", VND: "Vietnamese đồng", PKR: "Pakistani rupee", BDT: "Bangladeshi taka",
		LKR: "Sri Lankan rupee", NPR: "Nepalese rupee", AED: "UAE dirham", SAR: "Saudi riyal", QAR: "Qatari riyal",
		KWD: "Kuwaiti dinar", BHD: "Bahraini dinar", OMR: "Omani rial", JOD: "Jordanian dinar", ILS: "Israeli shekel",
		EGP: "Egyptian pound", MAD: "Moroccan dirham", TND: "Tunisian dinar", DZD: "Algerian dinar", NGN: "Nigerian naira",
		GHS: "Ghanaian cedi", KES: "Kenyan shilling", UGX: "Ugandan shilling", TZS: "Tanzanian shilling", ETB: "Ethiopian birr",
		XOF: "West African CFA franc", XAF: "Central African CFA franc", ARS: "Argentine peso", CLP: "Chilean peso",
		COP: "Colombian peso", PEN: "Peruvian sol", UYU: "Uruguayan peso", BOB: "Bolivian boliviano", PYG: "Paraguayan guaraní",
		VES: "Venezuelan bolívar", CRC: "Costa Rican colón", DOP: "Dominican peso", GTQ: "Guatemalan quetzal", JMD: "Jamaican dollar",
		TTD: "Trinidad and Tobago dollar", KZT: "Kazakhstani tenge", UZS: "Uzbekistani som", GEL: "Georgian lari",
		AMD: "Armenian dram", AZN: "Azerbaijani manat", RSD: "Serbian dinar", MKD: "Macedonian denar", BAM: "Bosnian mark",
		ALL: "Albanian lek", MDL: "Moldovan leu", BYN: "Belarusian ruble", IQD: "Iraqi dinar", IRR: "Iranian rial",
		AFN: "Afghan afghani", MMK: "Myanmar kyat", KHR: "Cambodian riel", LAK: "Lao kip", MNT: "Mongolian tögrög",
		FJD: "Fijian dollar", XPF: "CFP franc", ZMW: "Zambian kwacha", MUR: "Mauritian rupee", MVR: "Maldivian rufiyaa",
		BWP: "Botswana pula", NAD: "Namibian dollar", MZN: "Mozambican metical", AOA: "Angolan kwanza", RWF: "Rwandan franc",
		XCD: "East Caribbean dollar", BSD: "Bahamian dollar", BBD: "Barbadian dollar", BZD: "Belize dollar", HNL: "Honduran lempira",
		NIO: "Nicaraguan córdoba", PAB: "Panamanian balboa", HTG: "Haitian gourde", CUP: "Cuban peso", LBP: "Lebanese pound",
		SYP: "Syrian pound", YER: "Yemeni rial", LYD: "Libyan dinar", SDG: "Sudanese pound", SOS: "Somali shilling",
		MWK: "Malawian kwacha", GMD: "Gambian dalasi", SLE: "Sierra Leonean leone", LRD: "Liberian dollar", CDF: "Congolese franc",
		MGA: "Malagasy ariary", SCR: "Seychellois rupee", BND: "Brunei dollar", MOP: "Macanese pataca", KGS: "Kyrgyzstani som",
		TJS: "Tajikistani somoni", TMT: "Turkmenistan manat", PGK: "Papua New Guinean kina", WST: "Samoan tālā", TOP: "Tongan paʻanga",
		ANG: "Netherlands Antillean guilder", AWG: "Aruban florin", KYD: "Cayman Islands dollar", BMD: "Bermudian dollar",
		GYD: "Guyanese dollar", SRD: "Surinamese dollar", ERN: "Eritrean nakfa", DJF: "Djiboutian franc", KMF: "Comorian franc",
		BIF: "Burundian franc", GNF: "Guinean franc", LSL: "Lesotho loti", SZL: "Swazi lilangeni", STN: "São Tomé dobra",
		CVE: "Cape Verdean escudo", MRU: "Mauritanian ouguiya", SSP: "South Sudanese pound", ZWL: "Zimbabwean dollar",
		BTN: "Bhutanese ngultrum", SBD: "Solomon Islands dollar", VUV: "Vanuatu vatu", FKP: "Falkland Islands pound",
		GIP: "Gibraltar pound", SHP: "Saint Helena pound", IMP: "Manx pound", JEP: "Jersey pound", GGP: "Guernsey pound",
		FOK: "Faroese króna", KID: "Kiribati dollar", TVD: "Tuvaluan dollar", HRK: "Croatian kuna", XDR: "IMF special drawing rights"
	})
	readonly property var popular: ["USD", "EUR", "GBP", "JPY", "CNY", "INR", "CAD", "AUD", "CHF", "MXN", "BRL", "KRW"]
	// The local currency first, from the system's language settings
	readonly property string localMoney: {
		const c = Qt.locale().currencySymbol(Locale.CurrencyIsoCode);
		return /^[A-Z]{3}$/.test(c) ? c : "USD";
	}
	property string money: localMoney
	property string moneyTo: localMoney === "EUR" ? "USD" : "EUR"
	property string moneyAmount: "100"
	property var rates: ({})
	property real ratesTime: 0      // when the service last set them (unix seconds)
	property real ratesFetched: 0   // when they were fetched
	property string ratesSource: ""
	property bool fetching: false
	property string ratesProblem: ""
	readonly property bool haveRates: Object.keys(rates).length > 0
	readonly property var currencies: Object.keys(rates).sort((a, b) => {
		const pa = popular.indexOf(a), pb = popular.indexOf(b);
		if (pa !== pb) return pa < 0 ? 1 : pb < 0 ? -1 : pa - pb;
		return a < b ? -1 : 1;
	})
	function currencyName(code: string): string { return currencyNames[code] ?? code; }
	function exchange(v: real, from: string, to: string): real {
		if (!rates[from] || !rates[to]) return NaN;
		return v / rates[from] * rates[to];
	}
	readonly property real moneyValue: read(moneyAmount)
	readonly property real moneyResult: exchange(moneyValue, money, moneyTo)
	function swapMoney(): void {
		const f = money;
		money = moneyTo; moneyTo = f;
		remember();
	}

	FileView {
		id: ratesFile
		path: root.cacheDir + "/rates.json"
		printErrors: false
		blockLoading: true
		watchChanges: true
		onFileChanged: reload()
		onLoaded: {
			let d; try { d = JSON.parse(text()); } catch (e) { return; }
			if (!d.rates) return;
			root.rates = d.rates;
			root.ratesTime = d.time ?? 0;
			root.ratesFetched = d.fetched ?? 0;
			root.ratesSource = d.source ?? "";
		}
	}
	// Fetched when the money tab is looked at and they are more than three hours old
	function freshen(force: bool): void {
		if (fetching) return;
		if (!force && haveRates && Date.now() / 1000 - ratesFetched < 3 * 3600) return;
		fetching = true;
		ratesProblem = "";
		fetcher.running = true;
	}
	Process {
		id: fetcher
		command: ["python3", Quickshell.shellPath("scripts/rates.py")]
		stdout: StdioCollector {
			onStreamFinished: {
				let m; try { m = JSON.parse(text); } catch (e) { m = { error: "The rates couldn't be fetched." }; }
				if (m.error) root.ratesProblem = m.error;
				ratesFile.reload();
			}
		}
		onExited: root.fetching = false
	}

	// ---------------------------------------------------------------- files
	property string path: ""
	property var info: null
	property string target: ""
	property bool working: false
	property real progress: 0
	property real startedAt: 0
	property var result: null      // { path, bytes, target }
	property string problem: ""
	readonly property string name: path.slice(path.lastIndexOf("/") + 1)
	readonly property var targetInfo: (info?.targets ?? []).find(t => t.key === target) ?? null

	function open(file: string): void {
		if (working || !file) return;
		path = file.replace(/^file:\/\//, "");
		info = null; result = null; problem = ""; target = "";
		tab = 0;
		prober.running = false;
		prober.running = true;
	}
	function clear(): void {
		if (working) return;
		path = ""; info = null; result = null; problem = ""; target = "";
	}
	function pick(key: string): void {
		if (working) return;
		target = key;
		result = null;
		problem = "";
	}
	Process {
		id: prober
		command: ["python3", root.script, "probe", root.path]
		stdout: StdioCollector {
			onStreamFinished: {
				let i; try { i = JSON.parse(text); } catch (e) { root.problem = "That couldn't be read."; return; }
				if (i.error && !i.targets?.length) { root.problem = i.error; root.info = i.kind ? i : null; return; }
				root.info = i;
				const keys = i.targets.map(t => t.key), last = root.lastTarget[i.kind];
				root.target = keys.includes(last) ? last : keys[0];
			}
		}
	}

	function convert(): void {
		if (!info || !target || working) return;
		const lt = Object.assign({}, lastTarget); lt[info.kind] = target; lastTarget = lt;
		remember();
		result = null; problem = ""; progress = 0; startedAt = Date.now();
		working = true;
		runner.command = ["python3", script, "run", path, target];
		runner.running = true;
	}
	function cancel(): void { runner.running = false; }
	Process {
		id: runner
		stdout: SplitParser {
			onRead: line => {
				let m; try { m = JSON.parse(line); } catch (e) { return; }
				if (m.progress !== undefined) root.progress = m.progress;
				else if (m.done) root.result = { path: m.done, bytes: m.bytes, target: root.target, extra: m.extra ?? [] };
				else if (m.error) root.problem = m.error;
			}
		}
		onExited: (code, status) => {
			root.working = false;
			if (!root.result && !root.problem && code !== 0) root.problem = "Stopped.";
			if (root.result && (Ui.menuPage !== "convert" || Ui.menuScreen === ""))
				Quickshell.execDetached(["notify-send", "-a", "Convert", "-i", "document-save-as", "Converted " + root.name,
					`It's now ${root.resultName} (${Format.size(root.result.bytes)}). Open Convert in the start menu to copy or save it.`]);
		}
	}
	property real now: Date.now()
	Timer { running: root.working; repeat: true; interval: 1000; onTriggered: root.now = Date.now() }
	readonly property string timeLeft: {
		if (!working || progress < 0.03) return "";
		const left = (now - startedAt) / progress * (1 - progress) / 1000;
		return left < 60 ? `about ${Math.max(1, Math.round(left))} s left` : `about ${Math.round(left / 60)} min left`;
	}

	readonly property string resultName: result ? result.path.slice(result.path.lastIndexOf("/") + 1) : ""
	readonly property var pictureTypes: ({ png: "image/png", jpg: "image/jpeg", webp: "image/webp", gif: "image/gif",
		avif: "image/avif", bmp: "image/bmp", tiff: "image/tiff", svg: "image/svg+xml" })
	function copy(): void {
		if (!result) return;
		const ext = result.path.slice(result.path.lastIndexOf(".") + 1), type = pictureTypes[ext];
		if (type) Quickshell.execDetached(["sh", "-c", 'wl-copy -t "$1" < "$2"', "sh", type, result.path]);
		else Quickshell.execDetached(["wl-copy", "-t", "text/uri-list", [result.path].concat(result.extra ?? []).map(p => "file://" + p.split("/").map(encodeURIComponent).join("/")).join("\n")]);
		say(type ? "Picture copied" : "Copied: paste it into a chat or a folder");
	}
	function copyText(text: string): void {
		Quickshell.execDetached(["wl-copy", "--", text]);
		say("Copied " + text);
	}

	// The file picker opens in the middle of the screen, under the converter: it steps away and comes back
	property string backTo: ""
	function stepAway(): void {
		if (Ui.menuScreen !== "" && Ui.menuPage === "convert") backTo = Ui.menuScreen;
		Ui.closeMenu();
	}
	function comeBack(): void {
		if (backTo !== "" && Ui.menuScreen === "") Ui.openMenu(backTo, "convert");
		backTo = "";
	}

	property string answerFile: ""
	function save(): void {
		if (!result) return;
		answerFile = (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/awl-convert-save-" + Date.now() + ".json";
		const req = { mode: "save", title: "Save the converted copy", app: "Convert", name: resultName,
			folder: path.replace(/\/[^/]*$/, "") || home, out: answerFile, filters: [], multiple: false };
		saver.environment = { AWL_PICK: JSON.stringify(req) };
		stepAway();
		saver.running = true;
	}
	Process {
		id: saver
		command: ["qs", "-p", Quickshell.shellPath("FilePicker.qml")]
		onExited: { answer.reload(); root.comeBack(); }
	}
	FileView {
		id: answer
		path: root.answerFile
		printErrors: false
		onLoaded: {
			let a; try { a = JSON.parse(text()); } catch (e) { return; }
			if (a.response !== 0 || !a.paths?.length) return;
			const dest = decodeURIComponent(a.paths[0].replace(/^file:\/\//, ""));
			Quickshell.execDetached(["cp", "-f", root.result.path, dest]);
			// a note's pictures and memos go beside it, in the folder its words point to
			const there = dest.slice(0, dest.lastIndexOf("/"));
			for (const extra of root.result.extra ?? []) Quickshell.execDetached(["cp", "-rf", extra, there + "/"]);
			root.say("Saved to " + dest.replace(root.home, "~") + ((root.result.extra ?? []).length ? ", with its pictures beside it" : ""));
		}
	}

	property string pickFile: ""
	function choose(): void {
		pickFile = (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/awl-convert-pick-" + Date.now() + ".json";
		const req = { mode: "open", title: "Pick a file to convert", app: "Convert", folder: home, out: pickFile, filters: [], multiple: false };
		picker.environment = { AWL_PICK: JSON.stringify(req) };
		stepAway();
		picker.running = true;
	}
	Process {
		id: picker
		command: ["qs", "-p", Quickshell.shellPath("FilePicker.qml")]
		onExited: { picked.reload(); root.comeBack(); }
	}
	FileView {
		id: picked
		path: root.pickFile
		printErrors: false
		onLoaded: {
			let a; try { a = JSON.parse(text()); } catch (e) { return; }
			if (a.response === 0 && a.paths?.length) root.open(decodeURIComponent(a.paths[0]));
		}
	}
}
