import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import QtQuick

// What SharePicker.qml shows: the screens (each with a small picture of it), the open windows, and
// "A part of the screen". The portal gives the windows it can share in XDPH_WINDOW_SHARING_LIST
// ("id[HC>]class[HT>]title[HE>]address[HA>]" each); hyprctl adds the screens and where each window
// is. The answer is one line, "[SELECTION]<r if it may share again>/screen:NAME", "/window:ID" or
// "/region:SCREEN@X,Y,W,H" (in the screen's own coordinates), the format the portal reads.
AwlWindow {
	id: root
	title: "Share your screen"

	property var screens: []  // hyprctl monitors: name, description, width, height, scale
	property var windows: []  // { id, cls, title, workspace, name, icon }
	property string chosen: "" // "screen:eDP-1" or "window:12345"
	property bool again: Quickshell.env("AWL_SHARE_TOKEN") === "1" // the app may share it again without asking
	property bool drawing: false // drawing a box over a screen (SharePicker.qml)
	readonly property string out: Quickshell.env("AWL_SHARE_OUT") ?? ""
	readonly property string shots: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/awl-share-" + Quickshell.processId

	// ---- the windows the portal offers, with names and icons
	function parseWindows(list: string): var {
		const out = [];
		const ends = list.includes("[HA>]") ? "[HA>]" : "[HE>]";
		for (const item of list.split(ends)) {
			if (!item.includes("[HC>]")) continue;
			const id = item.split("[HC>]")[0];
			const rest = item.split("[HC>]")[1];
			const cls = rest.split("[HT>]")[0];
			const after = rest.split("[HT>]")[1] ?? "";
			const title = after.split("[HE>]")[0];
			const address = after.split("[HE>]")[1] ?? "";
			out.push({ id: id.trim(), cls: cls, title: title, address: address });
		}
		return out;
	}
	Component.onCompleted: {
		note("opened: " + (Quickshell.env("XDPH_WINDOW_SHARING_LIST") ?? "").split("[HC>]").length + " window marks");
		screenLook.running = true;
	}
	Process {
		id: screenLook
		command: ["hyprctl", "monitors", "-j"]
		stdout: StdioCollector {
			onStreamFinished: {
				try { root.screens = JSON.parse(text).filter(m => !m.disabled); } catch (e) { root.screens = []; }
				if (!root.chosen && root.screens.length) root.chosen = "screen:" + (root.screens.find(m => m.focused) ?? root.screens[0]).name;
				shooter.running = true;
				clientLook.running = true;
			}
		}
	}
	// a small picture of each screen
	Process {
		id: shooter
		command: ["sh", "-c", 'd="$1"; shift; mkdir -p "$d" && for m in "$@"; do grim -s 0.25 -o "$m" "$d/$m.png" 2>/dev/null; done', "sh", root.shots].concat(root.screens.map(m => m.name))
		onExited: root.shotsReady = true
	}
	property bool shotsReady: false
	Component.onDestruction: Quickshell.execDetached(["rm", "-rf", root.shots])
	Process {
		id: clientLook
		command: ["hyprctl", "clients", "-j"]
		stdout: StdioCollector {
			onStreamFinished: {
				let clients = [];
				try { clients = JSON.parse(text); } catch (e) {}
				const offered = root.parseWindows(Quickshell.env("XDPH_WINDOW_SHARING_LIST") ?? "");
				root.windows = offered.map(w => {
					// the portal gives the address in decimal, hyprctl in hex
					let c = null;
					try { c = w.address ? clients.find(c => BigInt(c.address) === BigInt(w.address)) : null; } catch (e) {}
					c = c ?? clients.find(c => c.class === w.cls && c.title === w.title) ?? null;
					const entry = Apps.find(w.cls);
					return { id: w.id, cls: w.cls, title: w.title || entry?.name || w.cls, name: entry?.name || Apps.nameOf(w.cls) || "Window",
						icon: Apps.iconOf(w.cls), workspace: c?.workspace?.name ?? "", hidden: (c?.workspace?.name ?? "").startsWith("special:") };
				}).filter(w => w.cls !== "awl-share-picker");
			}
		}
	}

	// ---- the answer
	function answer(selection: string): void {
		note("chose " + selection.split(":")[0]);
		answerFile.setText(`[SELECTION]${root.again ? "r" : ""}/${selection}\n`);
		Qt.quit();
	}
	function cancel(): void { note("cancelled"); Qt.quit(); }
	function share(): void { if (chosen) answer(chosen); }
	function shareRegion(screen: string, box: rect): void {
		answer(`region:${screen}@${Math.round(box.x)},${Math.round(box.y)},${Math.round(box.width)},${Math.round(box.height)}`);
	}
	FileView { id: answerFile; path: root.out; blockWrites: true; atomicWrites: false }
	// a line per use in ~/.local/state/awl/share-picker.log (what was offered and picked, never titles)
	function note(what: string): void {
		Quickshell.execDetached(["sh", "-c", 'd="${XDG_STATE_HOME:-$HOME/.local/state}/awl"; mkdir -p "$d"; echo "$(date "+%F %T") $1" >> "$d/share-picker.log"', "sh", what]);
	}

	focus: true
	Keys.onEscapePressed: root.cancel()
	Keys.onReturnPressed: root.share()

	// ------------------------------------------------------------------------------------------ look
	Item {
		anchors { fill: parent; margins: 18; topMargin: 6 }
		Text {
			id: ask
			width: parent.width
			wrapMode: Text.Wrap
			text: "An app wants to share your screen. Pick what it may show: everything else stays private."
			color: Theme.textDim
			font.pixelSize: 13
		}
		Flickable {
			anchors { top: ask.bottom; topMargin: 14; left: parent.left; right: parent.right; bottom: foot.top; bottomMargin: 12 }
			contentHeight: col.height
			clip: true
			boundsBehavior: Flickable.StopAtBounds
			Column {
				id: col
				width: parent.width
				spacing: 10
				Text { text: "SCREENS"; color: Theme.textDim; font { pixelSize: 11; weight: Font.DemiBold; letterSpacing: 0.8 } }
				Flow {
					width: parent.width
					spacing: 12
					Repeater {
						model: root.screens
						Rectangle {
							id: screenCard
							required property var modelData
							readonly property bool on: root.chosen === "screen:" + modelData.name
							width: 250
							height: 190
							radius: 16
							color: Qt.alpha(Theme.text, on ? 0.14 : screenHit.containsMouse ? 0.09 : 0.05)
							border { width: on ? 2 : 0; color: Theme.slider }
							Rectangle {
								id: frame
								x: 12; y: 12
								width: parent.width - 24
								height: 120
								radius: 10
								color: Qt.alpha(Theme.text, 0.06)
								clip: true
								Image {
									anchors.fill: parent
									fillMode: Image.PreserveAspectFit
									source: root.shotsReady ? "file://" + root.shots + "/" + screenCard.modelData.name + ".png" : ""
									cache: false
									asynchronous: true
								}
								Icon { visible: !root.shotsReady; anchors.centerIn: parent; name: "screen"; size: 30; color: Theme.textDim }
							}
							Column {
								anchors { left: parent.left; leftMargin: 14; right: parent.right; rightMargin: 14; top: frame.bottom; topMargin: 8 }
								Text { width: parent.width; elide: Text.ElideRight; text: /^(eDP|LVDS|DSI)-/.test(screenCard.modelData.name) ? "Built-in screen" : (screenCard.modelData.model || screenCard.modelData.name); color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
								Text { text: `${screenCard.modelData.width} × ${screenCard.modelData.height} · ${screenCard.modelData.name}`; color: Theme.textDim; font.pixelSize: 11 }
							}
							MouseArea { id: screenHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.chosen = "screen:" + screenCard.modelData.name; onDoubleClicked: root.answer("screen:" + screenCard.modelData.name) }
						}
					}
					// a part of a screen
					Rectangle {
						width: 250
						height: 190
						radius: 16
						color: Qt.alpha(Theme.text, partHit.containsMouse ? 0.09 : 0.05)
						Column {
							anchors.centerIn: parent
							spacing: 10
							Rectangle {
								anchors.horizontalCenter: parent.horizontalCenter
								width: 120; height: 76; radius: 10
								color: "transparent"
								border { width: 2; color: Qt.alpha(Theme.text, 0.35) }
								Rectangle { x: 26; y: 18; width: 60; height: 38; radius: 4; color: Qt.alpha(Theme.slider, 0.25); border { width: 2; color: Theme.slider } }
							}
							Text { anchors.horizontalCenter: parent.horizontalCenter; text: "A part of the screen"; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
							Text { anchors.horizontalCenter: parent.horizontalCenter; text: "Drag a box over what to share"; color: Theme.textDim; font.pixelSize: 11 }
						}
						MouseArea { id: partHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.drawing = true }
					}
				}
				Item { width: 1; height: 4 }
				Text { visible: root.windows.length > 0; text: "WINDOWS"; color: Theme.textDim; font { pixelSize: 11; weight: Font.DemiBold; letterSpacing: 0.8 } }
				Text {
					visible: root.windows.length === 0
					text: "No windows can be shared one by one right now: share a screen or a part of it."
					color: Theme.textDim
					font.pixelSize: 12
				}
				Repeater {
					model: root.windows
					Rectangle {
						id: winRow
						required property var modelData
						readonly property bool on: root.chosen === "window:" + modelData.id
						width: col.width
						height: 52
						radius: 12
						color: Qt.alpha(Theme.text, on ? 0.14 : winHit.containsMouse ? 0.09 : 0.04)
						border { width: on ? 2 : 0; color: Theme.slider }
						IconImage {
							id: winIcon
							x: 14
							anchors.verticalCenter: parent.verticalCenter
							implicitSize: 28
							source: winRow.modelData.icon
						}
						Icon { visible: !winRow.modelData.icon; x: 18; anchors.verticalCenter: parent.verticalCenter; name: "screen"; size: 20; color: Theme.textDim }
						Column {
							anchors { left: winIcon.right; leftMargin: 12; right: where.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
							Text { width: parent.width; elide: Text.ElideRight; text: winRow.modelData.title; color: Theme.text; font.pixelSize: 13 }
							Text { width: parent.width; elide: Text.ElideRight; text: winRow.modelData.name; color: Theme.textDim; font.pixelSize: 11 }
						}
						Text {
							id: where
							anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
							text: winRow.modelData.hidden ? "minimized" : winRow.modelData.workspace ? "Workspace " + winRow.modelData.workspace : ""
							color: Theme.textDim
							font.pixelSize: 11
						}
						MouseArea { id: winHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.chosen = "window:" + winRow.modelData.id; onDoubleClicked: root.answer("window:" + winRow.modelData.id) }
					}
				}
			}
		}
		// ---- foot: may it share again, Cancel, Share
		Item {
			id: foot
			anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
			height: 42
			Row {
				anchors.verticalCenter: parent.verticalCenter
				spacing: 10
				Toggle { on: root.again; onToggled: v => root.again = v; anchors.verticalCenter: parent.verticalCenter }
				Text { anchors.verticalCenter: parent.verticalCenter; text: "Let this app share it again without asking"; color: Theme.textDim; font.pixelSize: 12 }
			}
			Row {
				anchors { right: parent.right; verticalCenter: parent.verticalCenter }
				spacing: 8
				PillButton { height: 38; text: "Cancel"; onClicked: root.cancel() }
				PillButton { height: 38; text: "Share"; icon: "screen"; strong: true; enabled: root.chosen !== ""; onClicked: root.share() }
			}
		}
	}
}
