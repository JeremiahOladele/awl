import QtQuick
import QtQuick.Controls.Basic
import Flare.Native

// Saved logins, by site. Passwords live in the system keyring; this page only fetches one when you
// show or copy it. Add one by hand with "Add", or let Flare offer to save it when you sign in.
Rectangle {
	id: root
	property var logins: []
	signal changed
	radius: 14
	color: Fl.panel2
	border.width: 1
	border.color: Fl.line

	component Field: Rectangle {
		property alias input: inp
		property string hint
		property bool secret: false
		signal done
		height: 38; radius: 9
		color: Fl.panel2
		border.width: 1
		border.color: inp.activeFocus ? Qt.alpha(Fl.accent, 0.6) : Fl.line
		TextInput {
			id: inp
			anchors { fill: parent; leftMargin: 12; rightMargin: 12 }
			verticalAlignment: TextInput.AlignVCenter
			echoMode: parent.secret ? TextInput.Password : TextInput.Normal
			color: Fl.text; font.pixelSize: 13; clip: true; selectByMouse: true
			onAccepted: parent.done()
			Text { visible: !inp.text; anchors.verticalCenter: parent.verticalCenter; text: parent.parent.hint; color: Fl.muted; font.pixelSize: 13 }
		}
	}

	property var shown: ({})   // "host user" → the password, while it's shown
	property bool adding: false

	readonly property var rows: {
		const q = find.text.trim().toLowerCase();
		return logins.filter(l => !q || l.host.toLowerCase().includes(q) || l.user.toLowerCase().includes(q))
			.slice().sort((a, b) => a.host.localeCompare(b.host) || a.user.localeCompare(b.user));
	}
	function key(l: var): string { return l.host + " " + l.user; }
	function reveal(l: var): void {
		const s = Object.assign({}, shown);
		if (s[key(l)] !== undefined) { delete s[key(l)]; shown = s; return; }
		Native.password(l.host, l.user, Fl.ask((ok, pw) => {
			if (!ok) return;
			const t = Object.assign({}, root.shown); t[key(l)] = pw; root.shown = t;
		}));
	}

	Column {
		id: top
		anchors { left: parent.left; right: parent.right; top: parent.top; margins: 28; leftMargin: 32; rightMargin: 32 }
		spacing: 16
		Item {
			width: parent.width
			height: 38
			Text { anchors.verticalCenter: parent.verticalCenter; text: "Passwords"; color: Fl.text; font.pixelSize: 28; font.weight: Font.Bold }
			Row {
				anchors { right: parent.right; verticalCenter: parent.verticalCenter }
				spacing: 8
				Rectangle {
					width: Math.max(120, Math.min(240, root.width - 64 - 180 - 90)); height: 36; radius: 10
					color: Fl.panel
					border.width: 1
					border.color: find.activeFocus ? Qt.alpha(Fl.accent, 0.6) : Fl.line
					Ico { x: 12; anchors.verticalCenter: parent.verticalCenter; d: Fl.icons.search; size: 14; color: Fl.muted }
					TextInput {
						id: find
						anchors { left: parent.left; leftMargin: 34; right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
						color: Fl.text; font.pixelSize: 13; clip: true; selectByMouse: true
						Text { visible: !find.text; text: "Search sites and names"; color: Fl.muted; font.pixelSize: 13 }
					}
				}
				Pill { text: "Add"; primary: true; onClicked: { root.adding = true; site.forceActiveFocus(); } }
			}
		}
		// the keyring isn't there
		Rectangle {
			visible: Native.keyringError !== ""
			width: parent.width
			height: kerr.height + 24
			radius: 12
			color: Qt.alpha("#ff8a3d", 0.12)
			border.width: 1
			border.color: Qt.alpha("#ff8a3d", 0.4)
			Text {
				id: kerr
				x: 14; y: 12
				width: parent.width - 28
				wrapMode: Text.WordWrap
				color: Fl.text
				font.pixelSize: 13
				text: "The keyring isn't answering, so passwords can't be saved or shown right now. (" + Native.keyringError + ")"
			}
		}
		// add one by hand
		Rectangle {
			visible: root.adding
			width: parent.width
			height: 64
			radius: 12
			color: Fl.panel
			Row {
				anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 13 }
				spacing: 8
				Field { id: site; width: (parent.width - 190) * 0.36; hint: "Site, e.g. github.com" }
				Field { id: user; width: (parent.width - 190) * 0.32; hint: "User name or email" }
				Field { id: pass; width: (parent.width - 190) * 0.32; hint: "Password"; secret: true; onDone: save.clicked() }
				Pill { text: "Cancel"; onClicked: root.adding = false }
				Pill {
					id: save
					text: "Save"
					primary: true
					onClicked: {
						const h = Fl.host(Fl.toUrl(site.input.text.trim())) || site.input.text.trim();
						if (!h || !pass.input.text) return;
						Native.saveLogin(h, user.input.text.trim(), pass.input.text, Fl.ask(ok => {
							if (!ok) return;
							site.input.text = ""; user.input.text = ""; pass.input.text = "";
							root.adding = false;
						}));
					}
				}
			}
		}
	}

	Column {
		visible: root.rows.length === 0
		anchors.centerIn: parent
		spacing: 8
		Ico { anchors.horizontalCenter: parent.horizontalCenter; d: Fl.icons.key; size: 34; color: Fl.dim }
		Text { anchors.horizontalCenter: parent.horizontalCenter; text: find.text ? "Nothing matches" : "No saved passwords yet"; color: Fl.muted; font.pixelSize: 14 }
		Text { anchors.horizontalCenter: parent.horizontalCenter; visible: !find.text; text: "Sign in on a site and Flare offers to save it."; color: Fl.dim; font.pixelSize: 12 }
	}

	ListView {
		id: list
		anchors { left: parent.left; right: parent.right; top: top.bottom; bottom: never.top; topMargin: 14; leftMargin: 32; rightMargin: 32; bottomMargin: 10 }
		clip: true
		spacing: 6
		model: root.rows
		ScrollBar.vertical: ScrollBar { width: 6 }
		delegate: Rectangle {
			id: row
			required property var modelData
			readonly property var pw: root.shown[root.key(modelData)]
			width: ListView.view.width
			height: 58
			radius: 12
			color: rowHit.containsMouse ? "#211e2e" : Fl.panel
			MouseArea { id: rowHit; anchors.fill: parent; hoverEnabled: true }
			Rectangle {
				id: tile
				x: 12
				anchors.verticalCenter: parent.verticalCenter
				width: 36; height: 36; radius: 9
				color: Fl.text
				Image { id: fi; anchors.centerIn: parent; width: 20; height: 20; source: { const t = Fl.st.top[row.modelData.host.replace(/^www\./, "")]; return t && t.icon ? t.icon : ""; } sourceSize: Qt.size(40, 40); visible: status === Image.Ready }
				Text { visible: fi.status !== Image.Ready; anchors.centerIn: parent; text: row.modelData.host.replace(/^www\./, "").charAt(0).toUpperCase(); color: "#14121c"; font.pixelSize: 15; font.weight: Font.Bold }
			}
			Column {
				anchors { left: tile.right; leftMargin: 14; verticalCenter: parent.verticalCenter }
				width: parent.width * 0.34
				spacing: 3
				Text { width: parent.width; elide: Text.ElideRight; text: row.modelData.host.replace(/^www\./, ""); color: Fl.text; font.pixelSize: 14; font.weight: Font.DemiBold }
				Text { width: parent.width; elide: Text.ElideRight; text: row.modelData.user || "(no user name)"; color: Fl.muted; font.pixelSize: 12 }
			}
			Text {
				anchors { left: parent.left; leftMargin: parent.width * 0.34 + 80; right: acts.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
				elide: Text.ElideRight
				text: row.pw !== undefined ? row.pw : "••••••••••"
				color: row.pw !== undefined ? Fl.text : Fl.muted
				font.pixelSize: 14
				font.family: row.pw !== undefined ? "monospace" : ""
			}
			Row {
				id: acts
				anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
				spacing: 2
				Btn { width: 32; height: 32; icon: "eye"; iconSize: 16; tint: row.pw !== undefined ? Fl.accent : Fl.muted; tip: row.pw !== undefined ? "Hide" : "Show"; onClicked: root.reveal(row.modelData) }
				Btn { width: 32; height: 32; icon: "copy"; iconSize: 15; tint: Fl.muted; tip: "Copy password"; onClicked: Native.password(row.modelData.host, row.modelData.user, Fl.ask((ok, pw) => { if (ok) { Native.copy(pw); copied.restart(); } })) }
				Btn { width: 32; height: 32; icon: "open"; iconSize: 15; tint: Fl.muted; tip: "Open the site"; onClicked: Fl.newTab("https://" + row.modelData.host + "/", "web", "") }
				Btn {
					width: 32; height: 32; icon: "trash"; iconSize: 15; tint: Fl.muted; tip: "Delete"
					onClicked: Native.removeLogin(row.modelData.host, row.modelData.user)
				}
			}
		}
	}
	// a copied password is wiped from the clipboard after a while
	Timer { id: copied; interval: 45000; onTriggered: Native.copy("") }

	// sites where Flare doesn't offer to save
	Flow {
		id: never
		readonly property var sites: Fl.s("neverSave")
		visible: sites.length > 0
		anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 32; bottomMargin: 20 }
		height: visible ? implicitHeight : 0
		spacing: 6
		Text { text: "Never offered on:"; color: Fl.muted; font.pixelSize: 12; height: 28; verticalAlignment: Text.AlignVCenter; rightPadding: 4 }
		Repeater {
			model: never.sites
			Rectangle {
				required property string modelData
				width: nt.width + 34; height: 28; radius: 14
				color: Fl.panel
				border.width: 1
				border.color: Fl.line
				Text { id: nt; x: 12; anchors.verticalCenter: parent.verticalCenter; text: parent.modelData; color: Fl.text; font.pixelSize: 12 }
				Ico { anchors { right: parent.right; rightMargin: 9; verticalCenter: parent.verticalCenter } d: Fl.icons.close; size: 11; color: Fl.muted }
				MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Fl.toggleIn("neverSave", parent.modelData) }
			}
		}
	}
}
