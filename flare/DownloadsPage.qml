import QtQuick
import QtQuick.Controls.Basic
import QtWebEngine
import Flare.Native

// Everything Flare has downloaded, newest first, grouped by day. Ones still coming in show their
// progress and can be paused or stopped; finished ones open, or show in Files Plus.
Rectangle {
	id: root
	property var live: ({})      // download id → its live request, while this Flare is running
	property int tick: 0          // goes up as downloads move along
	radius: 14
	color: Fl.panel2
	border.width: 1
	border.color: Fl.line

	readonly property string filesPlus: Fl.awlDir + "/scripts/files-plus"
	function show(dir: string): void {
		if (Native.exists(filesPlus)) Native.run([filesPlus, "open", dir]);
		else Native.run(["xdg-open", dir]);
	}
	function size(b: real): string {
		if (!(b > 0)) return "";
		if (b < 1024 * 1024) return Math.max(1, Math.round(b / 1024)) + " KB";
		if (b < 1024 * 1024 * 1024) return (b / 1048576).toFixed(b < 10485760 ? 1 : 0) + " MB";
		return (b / 1073741824).toFixed(1) + " GB";
	}
	function day(t: real): string {
		const d = new Date(t), now = new Date();
		const a = new Date(d.getFullYear(), d.getMonth(), d.getDate()), b = new Date(now.getFullYear(), now.getMonth(), now.getDate());
		const n = Math.round((b - a) / 86400000);
		return n === 0 ? "Today" : n === 1 ? "Yesterday" : d.toLocaleDateString(Qt.locale(), "d MMMM yyyy");
	}
	readonly property var rows: {
		Fl.rev; tick;
		const q = find.text.trim().toLowerCase();
		const list = Fl.st.downloads.filter(d => !q || d.name.toLowerCase().includes(q) || (d.url || "").toLowerCase().includes(q)).slice().sort((a, b) => b.time - a.time);
		const out = [];
		let last = "";
		for (const d of list) {
			const h = day(d.time);
			if (h !== last) { out.push({ head: h }); last = h; }
			out.push({ item: d });
		}
		return out;
	}

	Column {
		id: top
		anchors { left: parent.left; right: parent.right; top: parent.top; margins: 28; leftMargin: 32; rightMargin: 32 }
		spacing: 18
		Item {
			width: parent.width
			height: 38
			Text { anchors.verticalCenter: parent.verticalCenter; text: "Downloads"; color: Fl.text; font.pixelSize: 28; font.weight: Font.Bold }
			Row {
				anchors { right: parent.right; verticalCenter: parent.verticalCenter }
				spacing: 8
				Rectangle {
					width: 240; height: 36; radius: 10
					color: Fl.panel
					border.width: 1
					border.color: find.activeFocus ? Qt.alpha(Fl.accent, 0.6) : Fl.line
					Ico { x: 12; anchors.verticalCenter: parent.verticalCenter; d: Fl.icons.search; size: 14; color: Fl.muted }
					TextInput {
						id: find
						anchors { left: parent.left; leftMargin: 34; right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
						color: Fl.text; font.pixelSize: 13; clip: true; selectByMouse: true
						Text { visible: !find.text; text: "Search downloads"; color: Fl.muted; font.pixelSize: 13 }
					}
				}
				Pill { text: "Open folder"; onClicked: root.show(Fl.saveFolder()) }
				Pill { text: "Settings"; onClicked: Fl.openSettings() }
				Pill {
					text: "Clear list"
					visible: Fl.st.downloads.some(d => d.state !== "going")
					onClicked: { Fl.st.downloads = Fl.st.downloads.filter(d => d.state === "going"); Fl.changed(); }
				}
			}
		}
	}

	Text {
		visible: root.rows.length === 0
		anchors.centerIn: parent
		text: find.text ? "Nothing matches" : "Nothing downloaded yet"
		color: Fl.muted
		font.pixelSize: 14
	}

	ListView {
		anchors { left: parent.left; right: parent.right; top: top.bottom; bottom: parent.bottom; topMargin: 14; leftMargin: 32; rightMargin: 32; bottomMargin: 12 }
		clip: true
		spacing: 6
		model: root.rows
		ScrollBar.vertical: ScrollBar { width: 6 }
		delegate: Item {
			id: row
			required property var modelData
			readonly property var d: modelData.item || null
			readonly property var req: { root.tick; return d && d.state === "going" ? root.live[d.id] || null : null; }
			width: ListView.view.width
			height: d ? 66 : 34
			Text {
				visible: !row.d
				anchors.bottom: parent.bottom
				bottomPadding: 6
				text: row.modelData.head || ""
				color: Fl.muted
				font.pixelSize: 12
				font.weight: Font.DemiBold
				font.letterSpacing: 1
				font.capitalization: Font.AllUppercase
			}
			Rectangle {
				visible: row.d !== null
				anchors.fill: parent
				radius: 12
				color: rowHit.containsMouse ? "#211e2e" : Fl.panel
				MouseArea { id: rowHit; anchors.fill: parent; hoverEnabled: true; onDoubleClicked: if (row.d && row.d.state === "done") Native.run(["xdg-open", row.d.dir + "/" + row.d.name]) }
				Rectangle {
					id: kind
					x: 12
					anchors.verticalCenter: parent.verticalCenter
					width: 42; height: 42; radius: 10
					readonly property string ext: row.d ? (row.d.name.split(".").pop() || "").slice(0, 4).toUpperCase() : ""
					color: Fl.pastels[Math.abs(ext.charCodeAt(0) || 0) % Fl.pastels.length]
					Text { anchors.centerIn: parent; text: kind.ext; color: "#14121c"; font.pixelSize: 11; font.weight: Font.Bold }
				}
				Column {
					anchors { left: kind.right; leftMargin: 14; right: acts.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
					spacing: 5
					Text { width: parent.width; elide: Text.ElideMiddle; text: row.d ? row.d.name : ""; color: row.d && (row.d.state === "done" || row.d.state === "going") ? Fl.text : Fl.muted; font.pixelSize: 14; font.weight: Font.DemiBold }
					Text {
						width: parent.width
						elide: Text.ElideRight
						color: Fl.muted
						font.pixelSize: 12
						text: {
							if (!row.d) return "";
							const from = Fl.host(row.d.url);
							if (row.d.ask && !row.d.dest && row.d.state !== "cancelled" && row.d.state !== "failed") return "Waiting for where to save it" + (from ? " · " + from : "");
							if (row.d.ask && row.d.dest && row.req) return "Saving to " + row.d.dest.replace(Native.home, "~") + (from ? " · " + from : "");
							if (row.req) {
								const got = root.size(row.req.receivedBytes), all = root.size(row.req.totalBytes);
								return (row.req.isPaused ? "Paused at " : "") + got + (all ? " of " + all : "") + (from ? " · " + from : "");
							}
							const what = { done: root.size(row.d.size), cancelled: "Stopped", failed: "Failed", stopped: "Didn't finish" }[row.d.state] || "";
							return [what, from].filter(x => x).join(" · ");
						}
					}
					Rectangle {
						visible: row.req !== null
						width: parent.width; height: 4; radius: 2
						color: Fl.raised
						Rectangle { height: 4; radius: 2; color: Fl.accent; width: row.req && row.req.totalBytes > 0 ? parent.width * row.req.receivedBytes / row.req.totalBytes : 0 }
					}
				}
				Row {
					id: acts
					anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
					spacing: 4
					Pill { visible: row.req !== null; text: row.req && row.req.isPaused ? "Resume" : "Pause"; onClicked: row.req.isPaused ? row.req.resume() : row.req.pause() }
					Pill { visible: row.req !== null; text: "Stop"; onClicked: row.req.cancel() }
					Pill { visible: row.d && row.d.state === "done" && !row.d.ask; text: "Open"; onClicked: Native.run(["xdg-open", row.d.dir + "/" + row.d.name]) }
					Btn { visible: row.d && row.d.state === "done" && !row.d.ask; width: 32; height: 32; icon: "folder"; iconSize: 16; tint: Fl.muted; tip: "Show in Files Plus"; onClicked: root.show(row.d.dir) }
					Btn {
						visible: row.req === null
						width: 32; height: 32; icon: "close"; iconSize: 13; tint: Fl.muted; tip: "Remove from list (the file stays)"
						onClicked: { Fl.st.downloads = Fl.st.downloads.filter(x => x.id !== row.d.id); Fl.changed(); }
					}
				}
			}
		}
	}
}
