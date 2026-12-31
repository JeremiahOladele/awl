import QtQuick
import QtQuick.Window
import QtWebEngine
import Flare.Native

// A site installed as an app (Flare.qml openApp): its page in a window of its own, with a slim title
// row and no tabs or address bar. Links that leave the app's part of the site open in Flare; the page
// itself may still go elsewhere (to sign in, say), and then the row says where you are.
Window {
	id: root
	required property var app      // { id, name, url, scope, icon }
	required property string key   // tells this window's page from the others (MediaWatch.qml)
	required property var profile
	required property var browser  // Flare.qml
	readonly property alias view: v
	property bool full: false
	readonly property string here: v.url.toString()
	readonly property bool away: /^https?:/.test(here) && !here.startsWith(app.scope)
	width: 1180
	height: 800
	minimumWidth: 320
	minimumHeight: 260
	transientParent: null // an app, not a dialog of Flare's window
	visible: false        // Native.showAs, with the app's own id
	color: Fl.bg
	title: v.title || app.name
	onClosing: close => { close.accepted = false; root.visible = false; root.browser.appClosed(root); }

	Component.onCompleted: Native.watchSight(root)
	Connections {
		target: Native
		function onReappeared(window) { if (window === root) root.browser.redraw(v); }
	}
	function say(text: string, button: string, does: var): void { toast.say(text, button, does); }
	function comeForward(): void { raise(); requestActivate(); browser.bringForward(app.id); }
	function maximize(): void { browser.onWindow(app.id, "awl_maximize(window.address)"); }
	function toggleFull(): void { visibility = visibility === Window.FullScreen ? Window.Windowed : Window.FullScreen; }
	function inFlare(url: string): void { browser.showBrowser(); browser.open(url); }
	function zoomPage(d: real): void { v.pageZoom = Math.round(Math.max(0.3, Math.min(3, d ? v.pageZoom + d : 1)) * 10) / 10; say("Page " + Math.round(v.pageZoom * 100) + "%", "", null); }

	Shortcut { sequences: ["Ctrl+R", "F5"]; onActivated: v.reload() }
	Shortcut { sequences: ["Ctrl+Shift+R", "Shift+F5"]; onActivated: v.reloadAndBypassCache() }
	Shortcut { sequence: "Alt+Left"; onActivated: v.goBack() }
	Shortcut { sequence: "Alt+Right"; onActivated: v.goForward() }
	Shortcut { sequence: "Ctrl+F"; onActivated: bars.find.openIt() }
	Shortcut { sequence: "Ctrl+W"; onActivated: root.close() }
	Shortcut { sequence: "F11"; onActivated: root.toggleFull() }
	Shortcut { sequences: ["Ctrl+=", "Ctrl++"]; onActivated: root.zoomPage(0.1) }
	Shortcut { sequence: "Ctrl+-"; onActivated: root.zoomPage(-0.1) }
	Shortcut { sequence: "Ctrl+0"; onActivated: root.zoomPage(0) }
	Shortcut {
		sequence: "Esc"
		onActivated: {
			if (menu.open) menu.open = false;
			else if (bars.find.visible) bars.find.close();
			else if (root.full) v.triggerWebAction(WebEngineView.ExitFullScreen);
			else if (v.loading) v.stop();
		}
	}

	// drawn at Flare's own size (Ctrl+plus there)
	Item {
		id: ui
		width: root.width / root.browser.k
		height: root.height / root.browser.k
		scale: root.browser.k
		transformOrigin: Item.TopLeft

		Item {
			id: bar
			visible: !root.full
			width: parent.width
			height: 40
			MouseArea {
				anchors.fill: parent
				property point start
				onPressed: m => start = Qt.point(m.x, m.y)
				onPositionChanged: m => { if (pressed && Math.abs(m.x - start.x) + Math.abs(m.y - start.y) > 6) root.startSystemMove(); }
				onDoubleClicked: root.maximize()
			}
			Row {
				id: nav
				x: 8
				anchors.verticalCenter: parent.verticalCenter
				spacing: 2
				Btn { height: 30; icon: "back"; tip: "Back (Alt+←)"; tint: v.canGoBack ? Fl.text : Fl.dim; onClicked: v.goBack() }
				Btn { height: 30; icon: v.loading ? "stop" : "reload"; iconSize: 15; tip: v.loading ? "Stop" : "Reload (Ctrl+R)"; tint: Fl.muted; onClicked: v.loading ? v.stop() : v.reload() }
			}
			Row {
				id: name
				anchors.verticalCenter: parent.verticalCenter
				readonly property real from: nav.x + nav.width + 10
				readonly property real room: tools.x - 10 - from
				x: Math.max(from, Math.min((parent.width - width) / 2, tools.x - 10 - width)) // in the middle, if there's room
				spacing: 8
				Image { anchors.verticalCenter: parent.verticalCenter; width: 18; height: 18; source: root.app.icon; sourceSize: Qt.size(48, 48) }
				Text {
					visible: name.room > 60
					anchors.verticalCenter: parent.verticalCenter
					width: Math.min(implicitWidth, Math.max(0, name.room - 26 - (elsewhere.visible ? elsewhere.width + 8 : 0)))
					elide: Text.ElideRight
					text: root.app.name
					color: Fl.soft
					font.pixelSize: 13
					font.weight: Font.DemiBold
				}
				// not in the app any more: where you are
				Rectangle {
					id: elsewhere
					visible: root.away
					anchors.verticalCenter: parent.verticalCenter
					width: Math.min(230, place.implicitWidth + 32); height: 24; radius: 8
					color: Fl.raised
					Ico { x: 7; anchors.verticalCenter: parent.verticalCenter; d: root.here.startsWith("https:") ? Fl.icons.lock : Fl.wsIcons.globe; size: 12; color: Fl.muted }
					Text { id: place; x: 24; width: parent.width - 32; anchors.verticalCenter: parent.verticalCenter; elide: Text.ElideLeft; text: Fl.rawHost(root.here); color: Fl.text; font.pixelSize: 12 }
				}
			}
			Row {
				id: tools
				anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
				spacing: 2
				Btn { width: 36; height: 30; icon: "dots"; iconSize: 16; tint: Fl.muted; tip: "More"; onClicked: { menu.sure = false; menu.open = !menu.open; } }
				Btn { width: 40; height: 30; icon: "minimize"; iconSize: 15; tint: Fl.muted; tip: "Minimize"; onClicked: root.browser.sendAway(root.app.id) }
				Btn { width: 40; height: 30; icon: "expand"; iconSize: 14; tint: Fl.muted; tip: "Cover the screen, or back · hold for split screen"; holdable: true; onClicked: root.maximize(); onHeld: root.browser.splitPick() }
				Btn { width: 40; height: 30; icon: "close"; iconSize: 14; tint: hovered ? "white" : Fl.muted; color: hovered ? "#e5484d" : "transparent"; tip: "Close"; onClicked: root.close() }
			}
			Rectangle {
				anchors { left: parent.left; bottom: parent.bottom }
				height: 2
				width: parent.width * v.loadProgress / 100
				visible: v.loading
				color: Fl.accent
			}
		}
		Item {
			id: area
			anchors { left: parent.left; right: parent.right; bottom: parent.bottom; top: root.full ? parent.top : bar.bottom }
			clip: true
			WebEngineView {
				id: v
				focus: true // the keys go to the page from the start
				property string tabId: "" // none of Flare's tabs
				readonly property var bars: root.pageBars
				property var pendingPerm: null
				property int found: 0
				property int foundAt: 0
				property var pendingSave: null
				property var fillOffer: null
				property var picked: null
				property real pageZoom: 1
				// drawn at full size inside the scaled window, so pages stay sharp at any size
				width: parent.width * root.browser.k
				height: parent.height * root.browser.k
				scale: 1 / root.browser.k
				transformOrigin: Item.TopLeft
				zoomFactor: root.browser.k * pageZoom
				profile: root.profile
				settings.forceDarkMode: Fl.darkFor(v.url.toString())
				settings.fullScreenSupportEnabled: true
				settings.playbackRequiresUserGesture: false
				settings.screenCaptureEnabled: true
				onLoadingChanged: r => { if (r.status === WebEngineView.LoadStartedStatus) Native.resetBlocked(Fl.rawHost(r.url.toString())); }
				// a small window (signing in) stays with the app, and so does another page of the app;
				// anything else is a link out of it
				onNewWindowRequested: req => {
					if (req.destination === WebEngineNewWindowRequest.InNewDialog) root.browser.popup(req, root, root.app.id);
					else if (req.requestedUrl.toString().startsWith(root.app.scope)) root.browser.openApp(root.app.id, req);
					else { root.browser.newWindow(req, null); root.browser.showBrowser(); }
				}
				onWindowCloseRequested: root.close()
				onFullScreenRequested: req => {
					req.accept();
					root.full = req.toggleOn;
					root.visibility = req.toggleOn ? Window.FullScreen : Window.Windowed;
				}
				onPermissionRequested: p => { if (!root.browser.sharing(p)) v.pendingPerm = p; }
				onDesktopMediaRequested: r => root.browser.shareScreen(r)
				onFindTextFinished: r => { found = r.numberOfMatches; foundAt = r.activeMatch; }
				onJavaScriptConsoleMessage: (level, message) => root.browser.pageMessage(v, message)
				onRenderProcessTerminated: (status, code) => {
					if (status !== WebEngineView.NormalTerminationStatus) root.say("This page stopped working", "Reload", () => v.reload());
				}
			}
			MouseArea { // a click on the page closes what's open over it, then goes on to the page
				anchors.fill: parent
				acceptedButtons: Qt.AllButtons
				onPressed: m => { v.fillOffer = null; m.accepted = false; }
			}
			PageBars {
				id: bars
				anchors.fill: parent
				browser: root.browser
				view: v
				windowActive: root.active
				onOpenPasswords: { root.browser.showBrowser(); Fl.openPage("passwords"); }
			}
		}
		Toast { id: toast; anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 22 } }
		Pop {
			id: menu
			property bool sure: false // asked to remove it
			boxWidth: 260
			box.x: width - box.width - 10
			box.y: bar.height + 2
			Column {
				visible: !menu.sure
				width: parent.width
				Repeater {
					model: [
						{ icon: "back", text: "Back to its first page", does: () => v.url = root.app.url },
						{ icon: "open", text: "Open this page in Flare", does: () => root.inFlare(root.here) },
						{ icon: "copy", text: "Copy the address", does: () => { Native.copy(root.here); root.say("Address copied", "", null); } },
						{ icon: "trash", text: "Remove this app…", keep: true, does: () => menu.sure = true }
					]
					Rectangle {
						id: line
						required property var modelData
						width: parent.width; height: 36; radius: 9
						color: hit.containsMouse ? Fl.raised : "transparent"
						Ico { x: 9; anchors.verticalCenter: parent.verticalCenter; d: Fl.icons[line.modelData.icon]; size: 15; color: Fl.muted }
						Text { x: 36; anchors.verticalCenter: parent.verticalCenter; text: line.modelData.text; color: Fl.text; font.pixelSize: 13 }
						MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { if (!line.modelData.keep) menu.open = false; line.modelData.does(); } }
					}
				}
			}
			FText { visible: menu.sure; width: parent.width; text: "Remove " + root.app.name + "? Its icon goes from the Start menu and this window closes. The site keeps what it knows about you, as in Flare." }
			Row {
				visible: menu.sure
				anchors.right: parent.right
				spacing: 8
				Pill { text: "Keep"; onClicked: menu.open = false }
				Pill { text: "Remove"; primary: true; onClicked: { Native.removeWebApp(root.app.id); root.close(); } }
			}
		}
	}
	readonly property alias pageBars: bars
	readonly property alias menu: menu
}
