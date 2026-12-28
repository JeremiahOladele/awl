pragma Singleton
import Quickshell
import QtQuick

// Colors and wording Files Plus shares between its parts.
Singleton {
	readonly property color line: Qt.alpha(Theme.text, 0.08)
	readonly property color surface: Qt.alpha(Theme.text, 0.055)
	readonly property color raised: Qt.alpha(Theme.text, 0.09)
	readonly property color smart: "#d7b8f3"
	readonly property color bin: "#a8a4b6" // the recycle bin, and the grey of tags on files in it
	// The tags shown for a file: in the recycle bin, the bin's tag comes first and the rest turn grey
	function withBin(tags: var, binned: bool): var {
		if (!binned) return tags;
		return [{ id: -1, name: "Recycle bin", color: bin, bin: true }].concat(tags.map(t => Object.assign({}, t, { color: Qt.alpha(bin, 0.75), grey: true })));
	}
	readonly property var colors: ["#8ec5ff", "#b39ddb", "#ffd58a", "#f6a5c0", "#ffb38a", "#9fe0b8", "#ff8a9a", "#a7d8de", "#c5e1a5", "#d7b8f3"]
	readonly property var kinds: ({
		image: { color: "#8ec5ff", icon: "picture", name: "Picture" },
		code: { color: "#b39ddb", icon: "code", name: "Code" },
		document: { color: "#ffd58a", icon: "file", name: "Document" },
		audio: { color: "#f6a5c0", icon: "music", name: "Audio" },
		video: { color: "#ffb38a", icon: "video", name: "Video" },
		app: { color: "#9fe0b8", icon: "box", name: "App" },
		archive: { color: "#a7d8de", icon: "box", name: "Archive" },
		other: { color: "#b8b4c8", icon: "file", name: "File" }
	})
	function kind(k: string): var { return kinds[k] ?? kinds.other; }

	function size(bytes: real): string {
		if (bytes < 1024) return bytes + " B";
		const units = ["KB", "MB", "GB", "TB"];
		let v = bytes / 1024, i = 0;
		while (v >= 1024 && i < units.length - 1) { v /= 1024; i++; }
		return (v >= 100 ? Math.round(v) : v.toFixed(1).replace(/\.0$/, "")) + " " + units[i];
	}
	// "Today", "Yesterday", "Mon", "12 Dec", "Mar 2025"
	function when(seconds: real): string {
		if (!seconds) return "—";
		const d = new Date(seconds * 1000), now = new Date();
		const days = Math.floor((new Date(now.getFullYear(), now.getMonth(), now.getDate()) - new Date(d.getFullYear(), d.getMonth(), d.getDate())) / 86400000);
		if (days <= 0) return Qt.formatTime(d, "hh:mm");
		if (days === 1) return "Yesterday";
		if (days < 7) return Qt.formatDate(d, "ddd");
		if (d.getFullYear() === now.getFullYear()) return Qt.formatDate(d, "d MMM");
		return Qt.formatDate(d, "MMM yyyy");
	}
	function time(seconds: real): string {
		if (!isFinite(seconds) || seconds < 0) return "0:00";
		const s = Math.floor(seconds % 60), m = Math.floor(seconds / 60) % 60, h = Math.floor(seconds / 3600);
		return (h ? h + ":" + String(m).padStart(2, "0") : m) + ":" + String(s).padStart(2, "0");
	}
	function tilde(path: string): string {
		const home = Quickshell.env("HOME");
		return path.startsWith(home + "/") ? "~" + path.slice(home.length) : path;
	}
	// How the built-in viewer shows a file
	readonly property var texty: ["py", "pyw", "js", "mjs", "cjs", "jsx", "ts", "tsx", "c", "h", "cpp", "cc", "cxx", "hpp", "hh", "cs", "rs", "go", "java", "kt", "kts", "swift", "php", "rb", "lua", "sh", "bash", "zsh", "fish", "qml", "html", "htm", "css", "scss", "sass", "less", "json", "jsonc", "yaml", "yml", "toml", "ini", "conf", "sql", "txt", "log", "csv", "tsv", "xml", "svg", "tscn", "gd", "cfg", "desktop", "service"]
	function viewer(file: var): string {
		if (!file) return "none";
		if (file.view !== undefined) return file.view || "none"; // the engine looked: files.py view_of
		const e = file.ext;
		if (file.kind === "image" && e !== "svg" && !["heic", "heif", "raw", "cr2", "cr3", "nef", "arw", "dng", "orf", "rw2"].includes(e)) return "image";
		if (e === "svg") return "image";
		if (file.kind === "video") return "video";
		if (file.kind === "audio") return "audio";
		if (e === "pdf") return "pdf";
		if (e === "md" || e === "markdown") return "markdown";
		if (["docx", "odt", "xlsx", "ods", "pptx", "odp", "epub"].includes(e)) return "document";
		if (texty.includes(e) || (file.kind === "other" && file.size < 2000000)) return "text";
		return "none";
	}
}
