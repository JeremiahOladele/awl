import Quickshell
import Quickshell.Io
import QtQuick

// Accounts: Microsoft, GitHub and Google (scripts/accounts.py, accounts-providers.json). You sign in to
// each once in Flare, then say here which account it is. After that, when an app asks you to sign in
// with one, awl asks you in its own card (AccountsAsk.qml) and your finger does the rest.
SettingsPage {
	id: page
	property var accounts: []
	property var providers: ({})
	property string adding: "" // the service being added
	property string problem: ""
	property string browser: ""

	onShowingChanged: if (showing) { list.running = true; browserCheck.running = true; }
	Process {
		id: list
		command: ["python3", Quickshell.shellPath("scripts/accounts.py"), "list"]
		stdout: StdioCollector {
			onStreamFinished: {
				try { const m = JSON.parse(text); page.accounts = m.accounts ?? []; page.providers = m.providers ?? {}; } catch (e) {}
			}
		}
	}
	Process {
		id: change
		stdout: StdioCollector {
			onStreamFinished: {
				let m = {};
				try { m = JSON.parse(text); } catch (e) {}
				page.problem = m.ok ? "" : (m.error ?? "That didn't work.");
				if (m.ok) { page.adding = ""; who.text = ""; }
				list.running = true;
				Quickshell.execDetached(["qs", "-c", "awl", "ipc", "call", "accounts", "refresh"]);
			}
		}
	}
	function run(args: var): void {
		if (change.running) return;
		change.command = ["python3", Quickshell.shellPath("scripts/accounts.py")].concat(args);
		change.running = true;
	}
	Process {
		id: browserCheck
		command: ["xdg-settings", "get", "default-web-browser"]
		stdout: StdioCollector { onStreamFinished: page.browser = text.trim() }
	}
	readonly property bool flareIsBrowser: browser === "awl-flare.desktop"
	readonly property var gmail: accounts.find(a => a.provider === "google") ?? null
	property string codesProblem: ""
	// The app password goes to accounts.py on its input, never on a command line
	Process {
		id: codesSet
		stdinEnabled: true
		property string secret: ""
		onStarted: { write(secret + "\n"); secret = ""; }
		stdout: StdioCollector {
			onStreamFinished: {
				let m = {};
				try { m = JSON.parse(text); } catch (e) {}
				page.codesProblem = m.ok ? "" : (m.error ?? "That didn't work.");
				if (m.ok) appPassword.text = "";
				list.running = true;
				Quickshell.execDetached(["qs", "-c", "awl", "ipc", "call", "accounts", "refresh"]);
			}
		}
	}
	function saveCodes(): void {
		if (codesSet.running || !gmail || !appPassword.text.trim()) return;
		codesProblem = "";
		codesSet.command = ["python3", Quickshell.shellPath("scripts/accounts.py"), "set-codes", gmail.id];
		codesSet.secret = appPassword.text.trim();
		codesSet.running = true;
	}
	function openInFlare(url: string): void { Quickshell.execDetached([Quickshell.shellPath("flare/flare"), url]); }
	readonly property var order: ["microsoft", "github", "google"]

	SettingCard {
		title: "Accounts"
		lit: page.flash === title
		about: page.accounts.length ? "When an app asks you to sign in with one of these, awl asks you first, and your finger does the rest."
			: "Sign in to Microsoft, GitHub or Google once, and apps that use them sign you in with your finger."
		help: "Flare keeps you signed in. When an app sends you to one of these to sign in, Flare holds the page and awl shows its own card, naming the app and the account. Your finger, or your password, lets the page carry on, already signed in. No password is kept by awl."
		Column {
			width: parent.width
			spacing: 8
			Repeater {
				model: page.accounts
				Rectangle {
					id: row
					required property var modelData
					readonly property var p: page.providers[modelData.provider] ?? {}
					width: parent.width
					height: 56
					radius: 14
					color: Qt.alpha(Theme.text, 0.045)
					Rectangle {
						id: mark
						x: 12; anchors.verticalCenter: parent.verticalCenter
						width: 34; height: 34; radius: 17
						color: Qt.alpha(row.p.color ?? Theme.text, 0.18)
						Text { anchors.centerIn: parent; text: row.p.letter ?? "?"; color: row.p.color ?? Theme.text; font { pixelSize: 15; weight: Font.Bold } }
					}
					Column {
						anchors { left: mark.right; leftMargin: 12; right: remove.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
						spacing: 2
						Text { width: parent.width; elide: Text.ElideRight; text: row.p.name ?? row.modelData.provider; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
						Text { width: parent.width; elide: Text.ElideRight; text: row.modelData.who; color: Theme.textDim; font.pixelSize: 11 }
					}
					Row {
						id: remove
						anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
						spacing: 6
						PillButton { height: 32; text: "Sign in again"; onClicked: page.openInFlare(row.p.start) }
						PillButton { height: 32; text: "Remove"; onClicked: page.run(["remove", row.modelData.id]) }
					}
				}
			}
			// Add one: sign in to it in Flare, then say which account it is
			Flow {
				width: parent.width
				spacing: 8
				visible: page.adding === ""
				Repeater {
					model: page.order.filter(k => page.providers[k] && !page.accounts.some(a => a.provider === k))
					PillButton {
						required property string modelData
						height: 36
						icon: "plus"
						text: "Add " + (page.providers[modelData]?.name ?? modelData)
						onClicked: { page.adding = modelData; page.problem = ""; }
					}
				}
			}
			Rectangle {
				visible: page.adding !== ""
				width: parent.width
				id: addBox
				height: addSteps.height + 28
				radius: 14
				color: Qt.alpha(Theme.text, 0.045)
				readonly property var p: page.providers[page.adding] ?? {}
				Column {
					id: addSteps
					x: 14; y: 14
					width: parent.width - 28
					spacing: 10
					Text {
						width: parent.width
						wrapMode: Text.Wrap
						text: "1. Sign in to " + (addBox.p.name ?? "") + " in Flare. Tick “Stay signed in” if it asks: that's what lets apps use it later."
						color: Theme.text
						font.pixelSize: 13
					}
					PillButton { height: 34; icon: "globe"; text: "Open " + (addBox.p.name ?? "") + " in Flare"; onClicked: page.openInFlare(addBox.p.start) }
					Text {
						width: parent.width
						wrapMode: Text.Wrap
						text: "2. Then say which account it is, so awl can name it when an app asks:"
						color: Theme.text
						font.pixelSize: 13
					}
					Row {
						spacing: 8
						Field { id: who; width: Math.min(280, addSteps.width - 200); hint: addBox.p.who ?? "Email or username"; onAccepted: page.run(["add", page.adding, text]) }
						PillButton { height: 40; strong: true; text: "Add"; enabled: who.text.trim() !== ""; onClicked: page.run(["add", page.adding, who.text]) }
						PillButton { height: 40; text: "Cancel"; onClicked: { page.adding = ""; who.text = ""; page.problem = ""; } }
					}
				}
			}
			Text {
				visible: page.problem !== ""
				width: parent.width
				wrapMode: Text.Wrap
				text: page.problem
				color: Theme.danger
				font.pixelSize: 12
			}
		}
	}

	SettingCard {
		title: "Sign-in codes from Gmail"
		lit: page.flash === title
		visible: page.gmail !== null
		about: page.gmail?.codes ? `When a service emails a sign-in code to ${page.gmail.who} during a sign-in you allowed, awl reads it and Flare fills it in.`
			: `Let awl read the sign-in codes services email to ${page.gmail?.who ?? "your Gmail"}, so you don't have to.`
		help: "Gmail is looked at only for two minutes after you allow a sign-in, only for mail the service sent after it started, and only mail Gmail itself checked really came from that service. Nothing is marked read, moved or deleted. The app password is kept in your keyring, not in a file, and you can take it back in your Google account at any time."
		side: PillButton {
			visible: page.gmail?.codes === true
			height: 34
			text: "Stop reading codes"
			onClicked: page.run(["stop-codes", page.gmail.id])
		}
		Column {
			width: parent.width
			spacing: 10
			visible: page.gmail !== null && !page.gmail.codes
			height: visible ? implicitHeight : 0 // the card's height counts hidden contents too
			Text {
				width: parent.width
				wrapMode: Text.Wrap
				text: "1. Make an app password for awl in your Google account. Google only offers it with 2-Step Verification on."
				color: Theme.text
				font.pixelSize: 13
			}
			PillButton { height: 34; icon: "key"; text: "Open App passwords in Flare"; onClicked: page.openInFlare("https://myaccount.google.com/apppasswords") }
			Text {
				width: parent.width
				wrapMode: Text.Wrap
				text: "2. Paste the 16 letters Google shows here. awl checks them with Gmail before keeping them."
				color: Theme.text
				font.pixelSize: 13
			}
			Row {
				spacing: 8
				Field { id: appPassword; width: Math.min(280, parent.parent.width - 120); hidden: true; hint: "App password"; onAccepted: page.saveCodes() }
				PillButton { height: 40; strong: true; text: codesSet.running ? "Checking…" : "Save"; enabled: appPassword.text.trim() !== "" && !codesSet.running; onClicked: page.saveCodes() }
			}
			Text {
				visible: page.codesProblem !== ""
				width: parent.width
				wrapMode: Text.Wrap
				text: page.codesProblem
				color: Theme.danger
				font.pixelSize: 12
			}
		}
	}

	SettingCard {
		title: "Flare as your browser"
		lit: page.flash === title
		about: page.flareIsBrowser ? "Yes: apps that sign you in open Flare, so awl can ask you with your finger."
			: "Apps open your default browser to sign you in. Only when that's Flare can awl ask you with your finger."
		visible: page.browser !== ""
		side: PillButton {
			visible: !page.flareIsBrowser
			height: 34
			text: "Make Flare my browser"
			onClicked: {
				Quickshell.execDetached(["xdg-settings", "set", "default-web-browser", "awl-flare.desktop"]);
				recheck.restart();
			}
			Timer { id: recheck; interval: 800; onTriggered: browserCheck.running = true }
		}
	}

	SettingCard {
		title: "How it stays safe"
		lit: page.flash === title
		about: "The card that asks is drawn by awl itself, over everything, so no app can show a fake one. It names the app and the page it really goes to. Nothing happens without your finger or your password, and if you don't answer within a minute and a half it's a no."
	}
}
