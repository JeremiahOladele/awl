pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Mail (the top-right panel's second tab): the Gmail inbox, through scripts/mail.py and the app password
// Settings › Accounts keeps for sign-in codes. Looked at only while the tab is shown. A mail opened is
// marked read; with Settings.mailTidy, read sign-in codes and security alerts go to Gmail's bin 5
// minutes later (`tidy`, run after each look and every minute while one is waiting).
Singleton {
	id: root
	property string account: ""
	property int unread: 0
	property var mails: []
	property var open: null        // the mail being read: { uid, from, address, to, subject, time, text, link }
	property string error: ""
	property bool setup: false     // no Gmail with an app password yet
	property bool loading: lister.running
	property bool reading: reader.running
	property real checked: 0       // when the list was last fetched (ms)

	function refresh(): void { if (!lister.running) lister.running = true; }
	// fetched again when looked at, if it's over a minute old
	function look(): void { if (Date.now() - checked > 60000) refresh(); }
	function read(uid: string): void {
		open = { uid: uid, loading: true };
		// read now: the dot goes at once
		const i = mails.findIndex(m => m.uid === uid);
		if (i >= 0 && mails[i].unread) {
			const list = mails.slice();
			list[i] = Object.assign({}, list[i], { unread: false });
			mails = list;
			unread = Math.max(0, unread - 1);
		}
		reader.command = ["python3", Quickshell.shellPath("scripts/mail.py"), "read", uid];
		reader.running = true;
	}
	function close(): void { open = null; }

	function when(t: int): string {
		if (!t) return "";
		const d = new Date(t * 1000), now = new Date();
		if (d.toDateString() === now.toDateString()) return Qt.formatTime(d, "hh:mm");
		const y = new Date(now); y.setDate(now.getDate() - 1);
		if (d.toDateString() === y.toDateString()) return "Yesterday";
		if (now - d < 6 * 86400000) return Qt.formatDate(d, "ddd");
		return Qt.formatDate(d, d.getFullYear() === now.getFullYear() ? "d MMM" : "d MMM yyyy");
	}

	// ---- throwaway mails to the bin
	property var waiting: []     // [{ uid, binAt }]: read throwaway mails, and when they go
	property string binned: ""   // what just went, said for a moment
	readonly property var tidyWhat: [Settings.mailTidy ? "codes" : "", Settings.mailBinPromotions ? "promotions" : "", Settings.mailBinSocial ? "social" : ""].filter(w => w)
	property bool tidyAgain: false  // asked while one runs: once more after it
	// the command set as it starts: one changed while a run is going isn't picked up by the next
	function tidy(): void {
		if (!tidyWhat.length) return;
		if (tidier.running) { tidyAgain = true; return; }
		tidier.command = ["python3", Quickshell.shellPath("scripts/mail.py"), "tidy"].concat(tidyWhat);
		tidier.running = true;
	}
	onTidyWhatChanged: if (account !== "") tidy()
	Timer { interval: 60000; repeat: true; running: Settings.mailTidy && root.waiting.length > 0; onTriggered: root.tidy() }
	Timer { id: quiet; interval: 6000; onTriggered: root.binned = "" }
	Process {
		id: tidier
		onExited: if (root.tidyAgain) { root.tidyAgain = false; Qt.callLater(root.tidy); }
		stdout: StdioCollector {
			onStreamFinished: {
				let r;
				try { r = JSON.parse(text); } catch (e) { return; }
				if (r.error) return;
				root.waiting = r.waiting ?? [];
				const gone = r.binned ?? [];
				if (gone.length) {
					root.unread = Math.max(0, root.unread - root.mails.filter(m => m.unread && gone.some(g => g.uid === m.uid)).length);
					root.mails = root.mails.filter(m => !gone.some(g => g.uid === m.uid));
					const why = { read: "read code and alert", promotions: "Promotions", social: "Social" };
					const kinds = [...new Set(gone.map(g => g.why))];
					root.binned = gone.length === 1 ? "“" + gone[0].subject + "” went to Gmail's bin"
						: gone.length + " " + (kinds.length === 1 ? why[kinds[0]] + " mails" : "mails") + " went to Gmail's bin";
					quiet.restart();
				}
				const later = {};
				for (const w of root.waiting) later[w.uid] = w.binAt;
				root.mails = root.mails.map(m => later[m.uid] && m.binAt !== later[m.uid] ? Object.assign({}, m, { binAt: later[m.uid] }) : m);
			}
		}
	}

	Process {
		id: lister
		command: ["python3", Quickshell.shellPath("scripts/mail.py"), "list", "30"]
		stdout: StdioCollector {
			onStreamFinished: {
				let r;
				try { r = JSON.parse(text); } catch (e) { root.error = "Mail didn't answer properly."; return; }
				root.checked = Date.now();
				root.setup = r.setup === true;
				root.error = r.error ?? "";
				if (r.mails) { root.mails = r.mails; root.account = r.account; root.unread = r.unread; root.tidy(); }
				else if (root.setup) { root.mails = []; root.account = ""; root.unread = 0; }
			}
		}
	}
	Process {
		id: reader
		stdout: StdioCollector {
			onStreamFinished: {
				let r;
				try { r = JSON.parse(text); } catch (e) { r = { error: "Mail didn't answer properly." }; }
				if (root.open && r.uid !== undefined && r.uid !== root.open.uid) return; // another was picked meanwhile
				root.open = r.error ? { uid: root.open?.uid ?? "", error: r.error } : r;
				if (r.binAt) {
					root.mails = root.mails.map(m => m.uid === r.uid ? Object.assign({}, m, { binAt: r.binAt }) : m);
					if (!root.waiting.some(w => w.uid === r.uid)) root.waiting = root.waiting.concat([{ uid: r.uid, binAt: r.binAt }]);
				}
			}
		}
	}
}
