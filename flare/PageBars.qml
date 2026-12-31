import QtQuick
import QtWebEngine
import Flare.Native

// What a page asks, drawn over it: saving a password after signing in, filling in a saved one, letting
// the site use the camera, microphone and so on; and find in page. Flare's window and each web app's
// (WebApp.qml) has one, for the page it shows (`view`, whose pendingSave, fillOffer, pendingPerm, found
// and pageZoom it reads).
Item {
	id: root
	property var view: null
	required property var browser      // Flare.qml: the saved logins, and filling them in
	property bool windowActive: true
	readonly property alias find: find
	readonly property alias saveBar: saveBar
	readonly property alias fillMenu: fillMenu
	signal openPasswords
	// a login field got or lost the focus (Flare.qml pwMessage)
	function fieldFocused(): void { hideOffer.stop(); }
	function fieldLeft(): void { hideOffer.restart(); }
	Timer { id: hideOffer; interval: 250; onTriggered: if (root.view && !fillMenu.hovered && root.windowActive) root.view.fillOffer = null }

	// after signing in: save the password?
	Rectangle {
		id: saveBar
		readonly property var p: root.view ? root.view.pendingSave : null
		visible: !!p
		anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 14 }
		width: Math.min(parent.width - 40, saveRow.width + 32)
		height: 52
		radius: 14
		color: Fl.panel
		border.width: 1
		border.color: Qt.rgba(1, 1, 1, 0.12)
		z: 5
		function done(how: string): void {
			const q = p;
			root.view.pendingSave = null;
			if (how === "save") root.browser.followInVault(q, root.view.picked ? root.view.picked.ref : "");
			if (how === "save") Native.saveLogin(q.host, q.user, q.pass, Fl.ask(ok => ok
				? root.browser.say("Password saved for " + q.host, "Passwords", () => root.openPasswords())
				: root.browser.say("Couldn't save: the keyring isn't answering", "", null)));
			if (how === "never") Fl.toggleIn("neverSave", q.host);
		}
		Row {
			id: saveRow
			anchors.centerIn: parent
			spacing: 10
			Ico { anchors.verticalCenter: parent.verticalCenter; d: Fl.icons.key; size: 18; color: Fl.accent }
			Text {
				anchors.verticalCenter: parent.verticalCenter
				text: saveBar.p ? (saveBar.p.update ? "Update the saved password for " : "Save the password for ") + "<b>" + (saveBar.p.user || "this login") + "</b> on " + saveBar.p.host + "?" : ""
				textFormat: Text.StyledText
				color: Fl.text
				font.pixelSize: 13
			}
			Pill { anchors.verticalCenter: parent.verticalCenter; text: "Never here"; visible: saveBar.p && !saveBar.p.update; onClicked: saveBar.done("never") }
			Pill { anchors.verticalCenter: parent.verticalCenter; text: "Not now"; onClicked: saveBar.done("no") }
			Pill { anchors.verticalCenter: parent.verticalCenter; text: saveBar.p && saveBar.p.update ? "Update" : "Save"; primary: true; onClicked: saveBar.done("save") }
		}
	}

	// a login field got focus: your saved logins for this site; or, where a new password is wanted, a
	// strong one to use
	Rectangle {
		id: fillMenu
		readonly property var o: root.view ? root.view.fillOffer : null
		readonly property real z0: root.view ? root.view.pageZoom : 1
		readonly property var list: o ? root.browser.loginsFor(o.host) : []
		property bool hovered: fillHover.hovered
		readonly property bool fresh: !!o && o.fresh
		visible: !!o && (fresh ? o.password !== "" : list.length > 0)
		x: o ? Math.max(4, Math.min(parent.width - width - 4, o.x * z0)) : 0
		y: o ? Math.min(parent.height - height - 4, (o.y + o.h) * z0 + 6) : 0
		width: fresh ? 320 : 280
		height: (fresh ? freshCol.height + 16 : fillCol.height) + 12
		radius: 12
		color: Fl.panel
		border.width: 1
		border.color: Qt.rgba(1, 1, 1, 0.12)
		z: 6
		HoverHandler { id: fillHover }
		Column {
			id: freshCol
			visible: fillMenu.fresh
			x: 14; y: 14
			width: parent.width - 28
			spacing: 10
			Row {
				spacing: 8
				Ico { anchors.verticalCenter: parent.verticalCenter; d: Fl.icons.key; size: 15; color: Fl.accent }
				Text { text: "Use a strong password"; color: Fl.text; font.pixelSize: 13; font.weight: Font.DemiBold }
			}
			Rectangle {
				width: parent.width; height: 36; radius: 9
				color: Fl.panel2
				border.width: 1
				border.color: Fl.line
				Text { anchors { left: parent.left; leftMargin: 12; right: another.left; verticalCenter: parent.verticalCenter } elide: Text.ElideRight; text: fillMenu.fresh ? fillMenu.o.password : ""; color: Fl.text; font.pixelSize: 14; font.family: "monospace" }
				Btn { id: another; anchors { right: parent.right; rightMargin: 3; verticalCenter: parent.verticalCenter } width: 30; height: 30; icon: "reload"; iconSize: 14; tint: Fl.muted; tip: "Another one"; onClicked: root.browser.suggest(root.view) }
			}
			FText { width: parent.width; kind: "small"; text: "No need to remember it: it's saved in your vault, and Flare fills it in next time." }
			Row {
				anchors.right: parent.right
				spacing: 8
				Pill { text: fillMenu.list.length ? "Saved logins" : "No thanks"; onClicked: root.view.fillOffer = fillMenu.list.length ? Object.assign({}, fillMenu.o, { fresh: false }) : null }
				Pill { text: "Use it"; primary: true; onClicked: root.browser.useNew(root.view) }
			}
		}
		Column {
			id: fillCol
			visible: !fillMenu.fresh
			x: 6; y: 6
			width: parent.width - 12
			Text { text: "Saved logins"; color: Fl.muted; font.pixelSize: 11; leftPadding: 8; topPadding: 2; bottomPadding: 4 }
			Repeater {
				model: fillMenu.list
				Rectangle {
					required property var modelData
					width: fillCol.width; height: 36; radius: 8
					color: pick.containsMouse ? Fl.raised : "transparent"
					Ico { x: 9; anchors.verticalCenter: parent.verticalCenter; d: Fl.icons.key; size: 15; color: Fl.accent }
					Text { x: 34; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 42; elide: Text.ElideRight; text: parent.modelData.user || "(no user name)"; color: Fl.text; font.pixelSize: 13 }
					MouseArea { id: pick; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.browser.fill(root.view, parent.modelData) }
				}
			}
			Rectangle { width: fillCol.width; height: 1; color: Fl.line }
			Rectangle {
				visible: !!fillMenu.o && fillMenu.o.pass
				width: fillCol.width; height: 32; radius: 8
				color: fresher.containsMouse ? Fl.raised : "transparent"
				Text { x: 10; anchors.verticalCenter: parent.verticalCenter; text: "Suggest a new password"; color: Fl.muted; font.pixelSize: 12 }
				MouseArea { id: fresher; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.browser.suggest(root.view) }
			}
			Rectangle {
				width: fillCol.width; height: 32; radius: 8
				color: manage.containsMouse ? Fl.raised : "transparent"
				Text { x: 10; anchors.verticalCenter: parent.verticalCenter; text: "Manage passwords"; color: Fl.muted; font.pixelSize: 12 }
				MouseArea { id: manage; anchors.fill: parent; hoverEnabled: true; onClicked: { root.view.fillOffer = null; root.openPasswords(); } }
			}
		}
	}

	// a site asks for the camera, microphone, location...
	Rectangle {
		id: ask
		readonly property var p: root.view ? root.view.pendingPerm : null
		visible: p !== null && p !== undefined
		anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 14 }
		width: Math.min(parent.width - 40, askRow.width + 32)
		height: 52
		radius: 14
		color: Fl.panel
		border.width: 1
		border.color: Qt.rgba(1, 1, 1, 0.12)
		function what(t: var): string {
			const P = WebEnginePermission.PermissionType;
			const names = {};
			try {
				names[P.MediaAudioCapture] = "use your microphone";
				names[P.MediaVideoCapture] = "use your camera";
				names[P.MediaAudioVideoCapture] = "use your camera and microphone";
				names[P.DesktopVideoCapture] = "see your screen";
				names[P.DesktopAudioVideoCapture] = "see and hear your screen";
				names[P.Geolocation] = "know your location";
				names[P.Notifications] = "show notifications";
				names[P.ClipboardReadWrite] = "read your clipboard";
				names[P.MouseLock] = "lock your mouse pointer";
				names[P.LocalFontsAccess] = "see your fonts";
			} catch (e) {}
			return names[t] || "use something on your computer";
		}
		function done(yes: bool): void { yes ? p.grant() : p.deny(); root.view.pendingPerm = null; }
		Row {
			id: askRow
			anchors.centerIn: parent
			spacing: 12
			Text {
				anchors.verticalCenter: parent.verticalCenter
				text: ask.p ? "<b>" + Fl.host(ask.p.origin.toString()) + "</b> wants to " + ask.what(ask.p.permissionType) : ""
				textFormat: Text.StyledText
				color: Fl.text
				font.pixelSize: 13
			}
			Pill { anchors.verticalCenter: parent.verticalCenter; text: "Block"; onClicked: ask.done(false) }
			Pill { anchors.verticalCenter: parent.verticalCenter; text: "Allow"; primary: true; onClicked: ask.done(true) }
		}
	}

	// find in page
	Rectangle {
		id: find
		visible: false
		anchors { right: parent.right; top: parent.top; margins: 12 }
		width: 320; height: 44; radius: 12
		color: Fl.panel
		border.width: 1
		border.color: Qt.rgba(1, 1, 1, 0.12)
		function openIt(): void { if (!root.view) return; visible = true; findIn.forceActiveFocus(); findIn.selectAll(); }
		function close(): void { if (!visible) return; visible = false; if (root.view) root.view.findText(""); }
		TextInput {
			id: findIn
			anchors { left: parent.left; leftMargin: 14; right: findTools.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
			color: Fl.text; font.pixelSize: 13; clip: true; selectByMouse: true
			onTextChanged: if (root.view) root.view.findText(text)
			Keys.onReturnPressed: e => root.view && root.view.findText(text, e.modifiers & Qt.ShiftModifier ? WebEngineView.FindBackward : 0)
			Keys.onEscapePressed: find.close()
			Text { visible: !findIn.text; text: "Find in page"; color: Fl.muted; font.pixelSize: 13 }
		}
		Row {
			id: findTools
			anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
			Text { anchors.verticalCenter: parent.verticalCenter; visible: findIn.text !== ""; text: root.view ? (root.view.found ? root.view.foundAt + "/" + root.view.found : "0") : ""; color: Fl.muted; font.pixelSize: 12; rightPadding: 4 }
			Btn { width: 30; height: 30; icon: "up"; iconSize: 14; onClicked: root.view.findText(findIn.text, WebEngineView.FindBackward) }
			Btn { width: 30; height: 30; icon: "down"; iconSize: 14; onClicked: root.view.findText(findIn.text) }
			Btn { width: 30; height: 30; icon: "close"; iconSize: 12; onClicked: find.close() }
		}
	}
}
