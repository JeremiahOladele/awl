import Quickshell
import QtQuick

// Hotspot: shares this computer's internet over Wi-Fi with phones and other computers.
SettingsPage {
	id: page
	property var got: null
	property string problem: ""
	property bool starting: false
	property string band: "bg"
	property bool edited: false // the name or password typed differs from what is saved

	function look(): void { info.go(["hotspot"], ""); }
	function start(): void {
		problem = "";
		starting = true;
		act.go(["hotspot-start", name.text.trim() || "awl", band], password.text);
	}
	// A password nobody has to think up, easy to read out: no 0/O or 1/l
	function invent(): string {
		const letters = "abcdefghijkmnpqrstuvwxyz23456789";
		let made = "";
		for (let i = 0; i < 10; i++) made += letters[Math.floor(Math.random() * letters.length)];
		return made;
	}
	SysCall {
		id: info
		onAnswered: m => {
			const first = page.got === null;
			page.got = m;
			if (first || !page.edited) {
				name.text = m.name || "awl hotspot";
				password.text = m.password || (name.text === "awl hotspot" && !m.made ? page.invent() : password.text);
				page.band = m.band || "bg";
				page.edited = !m.made;
			}
		}
	}
	SysCall {
		id: act
		onAnswered: m => {
			if (!m.ok) page.problem = m.error;
			else page.edited = false;
			page.starting = false;
			page.look();
		}
	}
	onShowingChanged: if (showing) look()
	Timer { interval: 4000; repeat: true; running: page.showing && !act.running; onTriggered: page.look() }

	SettingCard {
		title: "Hotspot"
		lit: page.flash === title
		about: !page.got ? "Looking…" : !page.got.device ? "This computer has no Wi-Fi card."
			: page.starting ? "Starting… You may be asked for permission."
			: page.got.on ? `On. Others can join "${page.got.name}".`
			: "Off"
		help: "Shares this computer's internet with your phone or other computers over Wi-Fi."
			+ (!page.got?.online ? " This computer isn't online right now, so there's nothing to share yet." : page.got.beside ? " Your Wi-Fi stays connected while it's on." : "")
		side: Toggle {
			visible: !!page.got?.device
			enabled: !act.running && (page.got?.on || password.text.length >= 8)
			on: (page.got?.on ?? false) || page.starting
			onToggled: wanted => {
				if (wanted) page.start();
				else { page.problem = ""; act.go(["hotspot-stop"], ""); }
			}
		}
		Column {
			width: parent.width
			spacing: 6
			Text {
				width: parent.width
				wrapMode: Text.Wrap
				visible: !!page.got?.device && text !== ""
				text: page.got?.online && !page.got?.beside ? "Wi-Fi disconnects while it's on." : ""
				color: Theme.warning
				font.pixelSize: 12
			}
			Text { visible: page.problem !== ""; width: parent.width; wrapMode: Text.Wrap; text: page.problem; color: Theme.warning; font.pixelSize: 12 }
		}
	}

	SettingCard {
		title: "Name and password"
		lit: page.flash === title
		help: "What others look for and type to join. " + (page.got?.on ? "Saving starts it again with these." : "Used when you turn it on.")
		Column {
			width: parent.width
			spacing: 10
			Flow { // side by side when there's room (Settings), one under the other in the side panel
				width: parent.width
				spacing: 10
				Field { id: name; width: Math.min(230, parent.width); hint: "Name"; onTextChanged: if (page.got) page.edited = true }
				Field { id: password; width: Math.min(230, parent.width); hidden: true; hint: "Password, 8 or more"; onTextChanged: if (page.got) page.edited = true }
			}
			Flow {
				width: parent.width
				spacing: 8
				visible: !(page.got?.beside && page.got?.online)
				Text { height: 34; verticalAlignment: Text.AlignVCenter; text: "Band"; color: Theme.textDim; font.pixelSize: 13; rightPadding: 6 }
				PillButton { height: 34; text: "2.4 GHz"; strong: page.band === "bg"; onClicked: { page.band = "bg"; page.edited = true; } }
				PillButton { height: 34; text: "5 GHz"; strong: page.band === "a"; onClicked: { page.band = "a"; page.edited = true; } }
				HelpDot { y: 7; text: "2.4 GHz reaches further and every device can use it. 5 GHz is faster but reaches less far." }
			}
			Text {
				visible: !!(page.got?.beside && page.got?.online)
				width: parent.width
				wrapMode: Text.Wrap
				text: "Band: same as your Wi-Fi"
				color: Theme.textDim
				font.pixelSize: 12
			}
			Text { visible: password.text.length > 0 && password.text.length < 8; text: "The password needs at least 8 characters."; color: Theme.warning; font.pixelSize: 12 }
			PillButton {
				text: page.got?.on ? "Save and restart it" : "Save"
				strong: true
				visible: page.edited && page.got?.made !== undefined && (page.got?.on ?? false)
				enabled: password.text.length >= 8 && !act.running
				onClicked: page.start()
			}
		}
	}

	SettingCard {
		title: "Connected devices"
		lit: page.flash === title
		visible: page.got?.on ?? false
		about: (page.got?.clients ?? []).length ? "" : "None yet."
		Column {
			width: parent.width
			Repeater {
				model: page.got?.clients ?? []
				Fact { required property var modelData; label: modelData.name || "Device"; value: modelData.ip }
			}
		}
	}
}
