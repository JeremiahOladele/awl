pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import QtQuick

// Accounts (scripts/accounts.py): Microsoft, GitHub and Google, signed in to once in Flare. When an
// app sends Flare to one of their sign-in pages, Flare holds the page and asks here (`qs -c awl ipc
// call accounts ask REQ URL`); this works out for itself which account and app it is (it doesn't take
// Flare's word for it), and AccountsAsk.qml asks you, with your finger or your password. The answer
// goes back as a file Flare looks for: $XDG_RUNTIME_DIR/awl-accounts/REQ, "yes" or "no".
Singleton {
	id: root
	property var accounts: []
	property var providers: ({})
	// What's waiting for your answer, the first one shown: { req, provider, name, who, host, kind, app, url, letter, color }
	property var asks: []
	readonly property var current: asks.length ? asks[0] : null
	readonly property string answers: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/awl-accounts"

	function refresh(): void { lister.running = true; }
	Process {
		id: lister
		command: ["python3", Quickshell.shellPath("scripts/accounts.py"), "list"]
		stdout: StdioCollector {
			onStreamFinished: {
				try {
					const m = JSON.parse(text);
					root.accounts = m.accounts ?? [];
					root.providers = m.providers ?? {};
				} catch (e) {}
			}
		}
	}
	Component.onCompleted: refresh()

	// The app that asked: the window you were in before Flare came up
	function askingApp(): string {
		const wins = Hyprland.toplevels.values.map(t => t.lastIpcObject).filter(o => o && o["class"] && !/^(awl-flare|flare|awl-web-.*)$/.test(o["class"]));
		wins.sort((a, b) => (a.focusHistoryID ?? 99) - (b.focusHistoryID ?? 99));
		const cls = wins[0]?.["class"] ?? "";
		return cls ? (Apps.find(cls)?.name ?? Apps.nameOf(cls)) : "An app";
	}

	function ask(req: string, url: string): void {
		if (!/^[a-z0-9]{8,64}$/.test(req) || asks.some(a => a.req === req)) return;
		Hyprland.refreshToplevels(); // the app is worked out once this has caught up, when the match comes back
		const p = matcher.createObject(root, { req: req, url: url });
		p.running = true;
	}
	Component {
		id: matcher
		Process {
			id: proc
			required property string req
			required property string url
			command: ["python3", Quickshell.shellPath("scripts/accounts.py"), "match", url]
			stdout: StdioCollector {
				onStreamFinished: {
					let m = {};
					try { m = JSON.parse(text); } catch (e) {}
					if (!m.provider) root.reply(proc.req, "none"); // not a sign-in for an account here: Flare just opens it
					else {
						const p = root.providers[m.provider] ?? {};
						root.asks = root.asks.concat([Object.assign(m, { req: proc.req, url: proc.url, app: root.askingApp(), at: Date.now(), letter: p.letter ?? "?", color: p.color ?? "#999999" })]);
					}
					proc.destroy();
				}
			}
		}
	}
	function answer(req: string, yes: bool): void {
		const a = asks.find(a => a.req === req);
		if (!a) return;
		asks = asks.filter(a => a.req !== req);
		reply(req, yes ? "yes" : "no");
		// Allowed: if the service emails a code for this sign-in, Gmail is looked at for it (two minutes
		// at most, only mail from the service, sent after you were asked) and Flare fills it in
		if (yes && accounts.some(x => x.provider === "google" && x.codes) && providers[a.provider]?.codeFrom)
			waiter.createObject(root, { req: req, provider: a.provider, since: a.at / 1000 }).running = true;
	}
	Component {
		id: waiter
		Process {
			id: wait
			required property string req
			required property string provider
			required property real since
			command: ["python3", Quickshell.shellPath("scripts/accounts.py"), "wait-code", provider, String(Math.floor(since))]
			stdout: StdioCollector {
				onStreamFinished: {
					let m = {};
					try { m = JSON.parse(text); } catch (e) {}
					if (/^\d{4,8}$/.test(m.code ?? "") && /^[a-z]+$/.test(wait.provider))
						Quickshell.execDetached(["sh", "-c", 'printf %s "$2" > "$1/$3.code.new" && mv "$1/$3.code.new" "$1/$3.code"', "sh", root.answers,
							JSON.stringify({ code: m.code, provider: wait.provider }), wait.req]);
					wait.destroy();
				}
			}
		}
	}
	function reply(req: string, word: string): void {
		Quickshell.execDetached(["sh", "-c", 'mkdir -p -m 700 "$1" && find "$1" -type f -mmin +10 -delete; printf %s "$2" > "$1/$3.new" && mv "$1/$3.new" "$1/$3"', "sh", answers, word, req]);
	}
	// Not answered in a minute and a half: it's a no (the app can ask again)
	Timer {
		interval: 5000
		repeat: true
		running: root.asks.length > 0
		onTriggered: { for (const a of root.asks.slice()) if (Date.now() - a.at > 90000) root.answer(a.req, false); }
	}
}
