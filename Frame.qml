import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import QtQuick
import QtQuick.Effects

// The permanent glass border of one screen. Its left side is the dock. Displays placed inside
// become part of its shape (up to 3 per screen).
Scope {
	id: root
	required property ShellScreen screen
	default property alias displays: area.data
	readonly property bool menuOpen: Ui.menuScreen === screen.name
	// The compressor stays open beside the windows (files are dragged in from them; the calculator, to read numbers off them): it doesn't take
	// the whole screen's clicks or the keyboard, and a click elsewhere doesn't close it.
	readonly property bool menuBeside: menuOpen && ["compress", "convert", "search", "calc"].includes(Ui.menuPage)
	readonly property bool statusOpen: Ui.statusScreen === screen.name
	readonly property bool sideOpen: Ui.sideScreen === screen.name
	readonly property bool pocketOpen: Ui.pocketScreen === screen.name // the top-right panel, Vault and Mail

	// ---- Fullscreen: the border hides, and touching a screen edge brings that edge back ----
	readonly property bool fullscreen: covered || (Hyprland.monitorFor(screen)?.activeWorkspace?.toplevels.values
		.some(t => t.wayland?.fullscreen || t.lastIpcObject?.fullscreen === 2) ?? false)
		|| (Ui.hyprFull && Hyprland.focusedMonitor === Hyprland.monitorFor(screen)) // as hyprland.lua says
	// An app's free window covering the screen (hyprland.lua opens apps so) counts too, while you're
	// on a free window: a window in focus mode, or awl's own apps, bring the border back.
	readonly property bool covered: {
		const monitor = Hyprland.monitorFor(screen);
		const active = Hyprland.activeToplevel?.lastIpcObject;
		if (!monitor || !active || !active.floating || active.monitor !== monitor.id) return false;
		// a minimized window waits on a hidden workspace, and Hyprland may still call it active
		if (active.workspace?.id !== monitor.activeWorkspace?.id) return false;
		const s = root.screen;
		const covers = o => o && o.floating && o.size && o.at && o.workspace?.id === active.workspace?.id
			&& o.size[0] >= s.width - 4 && o.size[1] >= s.height - 4 && Math.abs(o.at[0] - s.x) < 4 && Math.abs(o.at[1] - s.y) < 4;
		return covers(active) || (monitor.activeWorkspace?.toplevels.values.some(t => covers(t.lastIpcObject)) ?? false);
	}
	// Window sizes aren't sent as they change: hyprland.lua says when it moves one ("awl:layout"),
	// and a free window you are resizing yourself is looked at now and then.
	Connections {
		target: Hyprland
		function onRawEvent(event) {
			if (["activewindowv2", "changefloatingmode", "openwindow", "closewindow", "movewindowv2", "workspacev2", "fullscreen"].includes(event.name)) {
				Hyprland.refreshToplevels();
				settle.restart(); // and again once a window that just opened has settled
			}
		}
	}
	Timer { id: settle; interval: 400; onTriggered: Hyprland.refreshToplevels() }
	Timer {
		interval: 1500
		repeat: true
		running: Hyprland.activeToplevel?.lastIpcObject?.floating ?? false
		onTriggered: Hyprland.refreshToplevels()
	}

	component Edge: QtObject {
		id: edge
		required property string side
		property bool touched: false  // cursor is against the screen edge
		property real touchedAt: 0    // and where along it
		property bool over: false     // cursor is on the revealed border
		// pushed: the same, as Hyprland itself sees the cursor (hyprland.lua), whatever window has it
		readonly property bool pushed: Ui.edgePushed === side && root.fullscreen && !Mode.edgesOff && Hyprland.focusedMonitor === Hyprland.monitorFor(root.screen)
		readonly property bool wanted: touched || pushed || over || (side === "r" && (controls.open || controls.held || root.statusOpen || root.sideOpen || root.pocketOpen)) || (side === "b" && root.statusOpen) || (side === "t" && (dash.open || clipBar.open || root.pocketOpen)) || (side === "l" && plate.hovered) || Array.from(area.children).some(d =>
			d.links?.[side] && (d.hovered || d.pressed))
		property bool revealed: false
		// 0 = off screen, 1 = in place
		property real shown: !root.fullscreen || revealed ? 1 : 0
		Behavior on shown { NumberAnimation { duration: Theme.ms(300); easing.type: Easing.OutCubic } }
		onWantedChanged: wait.restart()
		// A brief touch is ignored; leaving has a little grace.
		property Timer wait: Timer {
			interval: edge.wanted ? 80 : 450
			onTriggered: edge.revealed = edge.wanted
		}
	}
	// Over a full screen window the cursor leaving the edge strips, or the border once it is out,
	// can go unnoticed; Hyprland's word on where the cursor is settles it.
	Connections {
		target: Ui
		function onEdgePushedChanged() {
			if (!root.fullscreen) return;
			for (const edge of [edgeL, edgeT, edgeR, edgeB]) {
				if (Ui.edgePushed !== edge.side) edge.touched = false;
				if (Ui.edgePushed !== edge.side && Ui.edgePushed !== "near-" + edge.side) edge.over = false;
			}
		}
	}
	Edge { id: edgeL; side: "l" }
	Edge { id: edgeT; side: "t" }
	Edge { id: edgeR; side: "r" }
	Edge { id: edgeB; side: "b" }
	readonly property bool anyShown: edgeL.shown + edgeT.shown + edgeR.shown + edgeB.shown > 0

	component Trigger: PanelWindow {
		id: trigger
		required property Edge edge
		// Always there, so it is ready the moment something goes full screen, and taking the cursor
		// only then (gaming: touching an edge brings nothing out).
		readonly property bool active: root.fullscreen && !Mode.edgesOff
		onActiveChanged: if (!active) edge.touched = false
		mask: active ? whole : none
		Region { id: whole; x: 0; y: 0; width: trigger.width; height: trigger.height }
		Region { id: none }
		screen: root.screen
		color: "transparent"
		implicitWidth: 1
		implicitHeight: 1
		exclusionMode: ExclusionMode.Ignore
		WlrLayershell.layer: WlrLayer.Overlay
		WlrLayershell.namespace: "awl-trigger"
		HoverHandler {
			onHoveredChanged: edge.touched = hovered && trigger.active
			onPointChanged: edge.touchedAt = (edge.side === "l" || edge.side === "r" ? point.position.y : point.position.x) / Theme.scale
		}
	}
	Trigger { edge: edgeL; anchors { left: true; top: true; bottom: true } }
	Trigger { edge: edgeT; anchors { top: true; left: true; right: true } }
	Trigger { edge: edgeR; anchors { right: true; top: true; bottom: true } }
	Trigger { edge: edgeB; anchors { bottom: true; left: true; right: true } }

	// ---- Keeps tiled windows clear of the border and of the displays attached to it ----
	component Reserve: PanelWindow {
		screen: root.screen
		color: "transparent"
		implicitWidth: 1
		implicitHeight: 1
		required property string side
		exclusiveZone: Math.ceil(Theme.scale * Array.from(area.children).reduce((most, d) =>
			d.room?.side === side ? Math.max(most, d.room.depth) : most, Theme.sides[side]))
		mask: Region {}
		WlrLayershell.namespace: "awl-reserve"
	}
	Reserve { side: "t"; anchors { top: true; left: true; right: true } }
	Reserve { side: "b"; anchors { bottom: true; left: true; right: true } }
	Reserve { side: "l"; anchors { left: true; top: true; bottom: true } }
	Reserve { side: "r"; anchors { right: true; top: true; bottom: true } }

	PanelWindow {
		screen: root.screen
		visible: Wallpapers.current !== null && !wallpaper.covered
		color: "black"
		anchors { top: true; bottom: true; left: true; right: true }
		exclusionMode: ExclusionMode.Ignore
		// Clicks go through it, except while quick search is open: a click on the bare desktop then
		// closes it (windows are above this layer, so clicks on them still reach them).
		readonly property bool catching: root.menuOpen && Ui.menuPage === "search"
		mask: catching ? deskAll : deskNone
		Region { id: deskNone }
		Region { id: deskAll; item: wallpaper }
		WlrLayershell.layer: WlrLayer.Background
		WlrLayershell.namespace: "awl-wallpaper"
		WallpaperView {
			id: wallpaper
			anchors.fill: parent
			screenName: root.screen.name
			pixels: Math.ceil(root.screen.width * root.screen.devicePixelRatio)
			paused: root.fullscreen || Mode.wallpaperOff
			hidden: root.covered
			loud: root.screen === Quickshell.screens[0]
		}
		MouseArea {
			anchors.fill: parent
			enabled: parent.catching
			acceptedButtons: Qt.AllButtons
			onPressed: Ui.closeMenu()
		}
	}

	// The song's words over the wallpaper, when turned on (Settings.desktopLyrics). The side panel and
	// the wallpaper picker push them aside while they are out; the start menu goes over them.
	// Where each will be once out, in the screen's own pixels.
	DesktopLyrics {
		screen: root.screen
		away: Mode.lyricsOff || root.fullscreen && !Settings.lyricsOver
		blockers: [menu.glass, keySheet.glass, controls.glass, dash.glass, opening.glass, clipBar.glass, status.glass, pocket.glass]
		panelEdge: root.sideOpen ? (canvas.width - Theme.sides.r - sidePanel.full) * Theme.scale : root.screen.width
		pickerBox: root.menuOpen && menu.choosing ? Qt.rect(menu.x * Theme.scale, (canvas.height - Theme.sides.b - menu.height) * Theme.scale,
			menu.width * Theme.scale, (menu.height + Theme.sides.b) * Theme.scale) : Qt.rect(0, 0, 0, 0)
	}

	PowerMenu { id: power; screen: root.screen }
	Connections {
		target: Ui
		function onPowerScreenChanged() { if (Ui.powerScreen === root.screen.name) { power.open = true; Ui.powerScreen = ""; } }
	}

	PanelWindow {
		id: window
		screen: root.screen
		color: "transparent"
		anchors { top: true; bottom: true; left: true; right: true }
		exclusionMode: ExclusionMode.Ignore
		// Fullscreen windows cover the top layer, so the border lives above them, on the overlay
		// layer: drawing nothing and taking no clicks while its edges are away. (Moving it up only
		// when an edge comes out was unreliable: Hyprland at times kept it on the top layer, and the
		// edge came out unseen behind the window.) In gaming mode too: it used to drop below a full screen
		// game and come back up for the menu or a message, and on this machine it at times stayed
		// below, so Super+G's "Back to regular mode" never showed over a full screen app. Gaming mode
		// keeps the edges, notes and media away from a game anyway.
		WlrLayershell.layer: WlrLayer.Overlay
		WlrLayershell.namespace: "awl-frame"
		WlrLayershell.keyboardFocus: root.menuBeside || dash.open && dash.wantsKeys ? WlrKeyboardFocus.OnDemand : root.menuOpen || clipBar.open || sidePanel.wantsKeys || (root.statusOpen && status.wantsKeys) || (root.pocketOpen && pocket.wantsKeys) ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

		// Blurring what's behind the glass is most of what a moving screen costs: the graphics chip does
		// it again for the whole screen each time anything moves, even with none of the glass showing.
		// So it's asked for only while there is glass: not over a full screen app, and in gaming mode
		// only behind a panel that's out. (hyprland.lua's "awl-glass" rule must not ask for it too.)
		// (11: the island's place in the glass's boxes. Playing music over an app it draws its own backing.)
		readonly property bool panelOut: glass.boxes.some((b, i) => b && !(island.solid && i === 11) && b.width > 0 && b.height > 0 && b.x < canvas.width && b.y < canvas.height && b.x + b.width > 0 && b.y + b.height > 0)
		readonly property bool blurring: Settings.glassBlur && (panelOut || root.anyShown && !Mode.blurOff)
		// For looking into it: qs -c awl ipc call frame-eDP-1 glass
		IpcHandler {
			target: "frame-" + root.screen.name
			function glass(): string {
				return JSON.stringify({ blurring: window.blurring, fullscreen: root.fullscreen, covered: root.covered, edges: [edgeL.shown, edgeT.shown, edgeR.shown, edgeB.shown],
					panels: ["plate", "menu", "keySheet", "controls", "dash", "opening", "clipBar", "clipPill", "status", "pocket", "sidePanel", "island"].filter((n, i) => (glass.boxes[i]?.width ?? 0) > 0), boxes: glass.boxes.length });
			}
		}
		// Shrunk to nothing, not taken away: after a reload Quickshell doesn't send a missing one, and the
		// old one would stay.
		BackgroundEffect.blurRegion: Region { x: 0; y: 0; width: window.blurring ? window.width : 0; height: window.blurring ? window.height : 0 }

		// Only the border and displays take the mouse; everything else clicks through.
		// While a display is held, take the whole screen: a fast drag would otherwise outrun
		// the display's own area and Hyprland would end the drag.
		// The open start menu takes it too, so a click anywhere else closes it. So does a drag on the
		// border that pulls something out: the border is thinner than the drag.
		// A video in the side panel: it stays open and the rest of the screen stays usable
		mask: Clipper.picking === root.screen.name ? wholeScreen : root.menuBeside && !(root.statusOpen || root.sideOpen) ? besideMenu : root.menuOpen || root.statusOpen || root.pocketOpen || pocketCorner.pressed || (root.sideOpen && !sidePanel.pinned) || controls.held || sidePanel.dragging || island.held || corner.pressed || besidePull.pressed || Array.from(area.children).some(d => d.pressed) ? everything : solid
		Region { id: everything; item: area; regions: [musicHole, sideHole] }
		Region {
			id: sideHole
			readonly property rect spot: Ui.sideSpotScreen === root.screen.name ? Ui.sideSpot : Qt.rect(0, 0, 0, 0)
			x: spot.x
			y: spot.y
			width: spot.width
			height: spot.height
			intersection: Intersection.Subtract
		}
		// Where Flare lays a built-in music site over the Media tab (WebSpot.qml): left to the site.
		// Taking it too, both under the pointer, Hyprland handed the pointer back and forth.
		Region {
			id: musicHole
			readonly property rect spot: Ui.musicSpotScreen === root.screen.name ? Ui.musicSpot : Qt.rect(0, 0, 0, 0)
			x: spot.x
			y: spot.y
			width: spot.width
			height: spot.height
			intersection: Intersection.Subtract
		}
		// Sized by hand, not by the picker: the picker only shows as this mask comes in, and a region
		// read from a hidden item comes out empty (every click went through to the windows below).
		Region { id: wholeScreen; x: 0; y: 0; width: window.width; height: window.height }
		// Keep awake (the status menu): the screen doesn't dim or sleep for being left alone
		IdleInhibitor { window: window; enabled: Mode.awake }
		Region { id: besideMenu; regions: solid.regions.concat([menuRegion]) }
		Region { id: menuRegion; item: menu }
		Region {
			id: solid
			regions: [stripL.region, stripT.region, stripR.region, stripB.region, controls.region, dash.region, opening.region, plate.region, clipBar.region, clipPill.region, status.region, sidePanel.region, island.region]
				.concat(Array.from(area.children, d => d.region)).filter(r => r).concat([musicHole, sideHole])
		}

		// Clipper's box and window picker: under the border and the bar, in the screen's own units
		ClipperPick { id: clipPick; anchors.fill: parent; screenName: root.screen.name }

		// What is behind the panels that are out, so their writing shows on it (Backdrop.qml). Over a full
		// screen app that is everything awl shows.
		BackdropEye {
			screen: root.screen
			panels: {
				const w = canvas.width, h = canvas.height, s = Theme.sides;
				const out = [menu.glass, keySheet.glass, controls.glass, dash.glass, opening.glass, clipBar.glass, status.glass, pocket.glass, sidePanel.glass];
				if (root.fullscreen) {
					out.push(plate.glass, clipPill.glass);
					if (!island.solid) out.push(island.glass);
					if (edgeL.shown > 0) out.push(Qt.rect(0, 0, s.l, h));
					if (edgeT.shown > 0) out.push(Qt.rect(0, 0, w, s.t));
					if (edgeR.shown > 0) out.push(Qt.rect(w - s.r, 0, s.r, h));
					if (edgeB.shown > 0) out.push(Qt.rect(0, h - s.b, w, s.b));
				}
				return w > 0 && h > 0 ? out.filter(b => b && b.width > 0 && b.height > 0 && b.x < w && b.y < h && b.x + b.width > 0 && b.y + b.height > 0)
					.map(b => Qt.rect(b.x / w, b.y / h, b.width / w, b.height / h)) : [];
			}
			dock: root.fullscreen ? Qt.rect(0, 0, 0, 0) : Qt.rect(0, 0, Theme.sides.l / Math.max(1, canvas.width), 1)
		}

		// Everything below is laid out in awl's own units, whatever size it is shown at.
		Scaled {
			id: canvas

			Glass {
				id: glass
				anchors.fill: parent
				screen: root.screen
				capturing: !root.fullscreen || root.anyShown || clipPill.reach > 0 || island.phase > 0
				// Hidden sides go far enough out that their curve and shadow leave the screen too.
				function side(edge: Edge): real {
					const full = Theme.sides[edge.side];
					return full - (1 - edge.shown) * (full + 60);
				}
				sides: Qt.vector4d(side(edgeL), side(edgeT), side(edgeR), side(edgeB))
				boxes: [plate.glass, menu.glass, keySheet.glass, controls.glass, dash.glass, opening.glass, clipBar.glass, clipPill.glass, status.glass, pocket.glass, sidePanel.glass, island.glass].concat(Array.from(area.children, d => d.glass ?? Qt.rect(0, 0, 0, 0)))
			}

			MouseArea {
				anchors.fill: parent
				enabled: root.menuOpen && !root.menuBeside
				onPressed: Ui.closeMenu()
			}
			MouseArea { // a click away from the status menu, the top-right panel or the side panel closes it
				anchors.fill: parent
				enabled: root.statusOpen || root.pocketOpen || root.sideOpen && !sidePanel.pinned
				onPressed: { Ui.statusScreen = ""; Ui.pocketScreen = ""; if (!sidePanel.pinned) Ui.sideScreen = ""; }
			}

			component Strip: Item {
				id: strip
				required property Edge edge
				readonly property Region region: Region { item: edge.shown > 0 ? strip : null }
				HoverHandler { onHoveredChanged: strip.edge.over = hovered }
			}
			Strip {
				id: stripT
				edge: edgeT
				width: parent.width
				height: Theme.sides.t
				y: (edgeT.shown - 1) * height
				// The middle of the edge brings out the dashboard.
				Item {
					x: dash.x + (dash.width - width) / 2
					width: dash.open ? dash.width : Math.min(dash.width, 460)
					height: parent.height
					HoverHandler { id: above }
					Item {
						width: parent.width
						height: 2
						HoverHandler { id: pushed; enabled: !Mode.edgesOff }
					}
				}
				// The right part of the top edge, round the corner: pressed there and dragged down, it pulls
				// out the top-right panel (the Vault and Mail), as the bottom right one does the status menu
				Item {
					anchors { right: parent.right; top: parent.top }
					width: Math.min(Math.max(300, parent.width / 5), parent.width / 2 - 240)
					height: parent.height
					MouseArea {
						id: pocketCorner
						anchors.fill: parent
						enabled: !Clipper.picking
						hoverEnabled: true
						cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
						property real fromY: 0
						onPressed: mouse => fromY = mouse.y
						onPositionChanged: mouse => { if (pressed && mouse.y - fromY > 14 && !root.pocketOpen) Ui.pocketScreen = root.screen.name; }
					}
				}
			}
			Strip {
				id: stripB
				edge: edgeB
				width: parent.width
				height: Theme.sides.b
				y: parent.height - edgeB.shown * height
				// The middle of the bottom edge: pushing the cursor against it opens the start menu.
				Item {
					x: (parent.width + Theme.sides.l - Theme.sides.r - width) / 2
					width: 320
					height: 2
					anchors.bottom: parent.bottom
					HoverHandler { id: pushedB; enabled: !Mode.edgesOff }
				}
				// The right part of the bottom edge, as wide as the status menu and on round the corner:
				// pressed anywhere there and dragged up, it pulls out the status menu. (A click alone does
				// nothing, and neither does the cursor resting there.)
				Item {
					anchors { right: parent.right; bottom: parent.bottom }
					width: Math.max(420, parent.width / 4)
					height: parent.height
					MouseArea {
						id: corner
						anchors.fill: parent
						enabled: !Clipper.picking
						hoverEnabled: true
						cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
						property real fromY: 0
						onPressed: mouse => fromY = mouse.y
						onPositionChanged: mouse => { if (pressed && fromY - mouse.y > 14 && !root.statusOpen) { Ui.closeMenu(); Ui.statusScreen = root.screen.name; } }
					}
				}
			}
			// The cursor has to rest there a moment (passing by doesn't count), and leave and come
			// back before it opens the menu again.
			readonly property bool atMenuSpot: Settings.menuSpot && !root.menuOpen && (pushedB.hovered
				|| (edgeB.touched && Math.abs(edgeB.touchedAt - (width + Theme.sides.l - Theme.sides.r) / 2) < 160))
			property bool spotArmed: true
			onAtMenuSpotChanged: {
				if (atMenuSpot && spotArmed) spotWait.restart();
				else spotWait.stop();
				if (!atMenuSpot && !pushedB.hovered && !edgeB.touched) spotArmed = true;
			}
			Timer {
				id: spotWait
				interval: 140
				onTriggered: if (canvas.atMenuSpot) { canvas.spotArmed = false; Ui.openMenu(root.screen.name, ""); Ui.menuByEdge = true; }
			}
			Strip {
				id: stripR
				edge: edgeR
				height: parent.height
				width: Theme.sides.r
				x: parent.width - edgeR.shown * width
				// The middle of the edge brings out the volume and brightness sliders.
				Item {
					anchors.verticalCenter: parent.verticalCenter
					width: parent.width
					height: controls.height
					HoverHandler { id: beside }
					// Beside the open sliders, out to the screen's edge: dragged left, the side panel
					MouseArea {
						id: besidePull
						anchors.fill: parent
						enabled: controls.open && !controls.mixer && !Clipper.picking
						cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
						property real fromX: 0
						onPressed: mouse => fromX = mouse.x
						onPositionChanged: mouse => { if (pressed && fromX - mouse.x > 24) controls.pulled(); }
					}
					Item {
						anchors.right: parent.right
						width: 2
						height: parent.height
						HoverHandler { id: pressed; enabled: !Mode.edgesOff }
					}
				}
			}
			Strip {
				id: stripL
				edge: edgeL
				height: parent.height
				width: Theme.sides.l
				x: (edgeL.shown - 1) * width
				Dock {
					id: dock
					keep: plate.hovered
					// On clear glass, a soft shadow keeps icons readable over any wallpaper.
					layer.enabled: Theme.liquid
					layer.smooth: true
					layer.textureSize: Qt.size(width * Screen.devicePixelRatio, height * Screen.devicePixelRatio) // exactly the screen's pixels, or the icons go soft
					layer.effect: MultiEffect {
						shadowEnabled: true
						shadowColor: Theme.light ? Qt.rgba(1, 1, 1, 0.7) : Qt.rgba(0, 0, 0, 0.75)
						shadowBlur: 0.5
						shadowVerticalOffset: 1
					}
					anchors.fill: parent
					onPowerClicked: power.open = true
					onSystemAsked: what => {
						if (what === "clipper") return Clipper.toggle(root.screen.name);
						Ui.closeMenu();
						Ui.statusScreen = "";
						Ui.sideScreen = root.screen.name;
						sidePanel.tab = what === "notifications" ? 0 : 1;
						sidePanel.page = ({ network: "wifi", bluetooth: "bluetooth", hotspot: "hotspot", project: "project", pill: "pill" })[what] ?? "";
					}
				}
			}

			StartMenu {
				id: menu
				open: root.menuOpen
				onClosed: Ui.closeMenu()
			}
			// What Super does, while it's held (shell.qml)
			KeySheet { id: keySheet; open: Ui.keySheet === root.screen.name && !root.menuOpen }

			Opening {
				id: opening
				allowed: !root.menuOpen && menu.reach === 0
			}

			Dashboard {
				id: dash
				touched: !clipBar.open && edgeT.shown === 1 && (pushed.hovered
					|| (edgeT.touched && Math.abs(edgeT.touchedAt - dash.x - dash.width / 2) < 230))
				near: above.hovered
			}

			ClipperBar { id: clipBar; screenName: root.screen.name }
			ClipperPill { id: clipPill; edgeT: edgeT.shown; edgeR: edgeR.shown }
			StatusMenu { id: status; screenName: root.screen.name; onClosed: Ui.statusScreen = "" }
			PocketPanel { id: pocket; screenName: root.screen.name; topGap: clipPill.visible ? clipPill.y + clipPill.height - Theme.sides.t : 0 }

			SidePanel { id: sidePanel; screenName: root.screen.name; topGap: clipPill.visible ? clipPill.y + clipPill.height - Theme.sides.t : 0 }
			// What is playing, and notifications: on a border or free, wherever it was put
			Island {
				id: island
				visible: !(Clipper.recording && ClipSettings.get("hideIsland")) // Clipper's "keep it out of recordings"
				screenName: root.screen.name
				shown: area.shown
				fullscreen: root.fullscreen
				blockers: [menu.glass, keySheet.glass, dash.glass, clipBar.glass, status.glass, pocket.glass, sidePanel.glass, controls.glass, opening.glass, clipPill.glass]
				onOpened: { Ui.closeMenu(); Ui.statusScreen = ""; Ui.sideScreen = root.screen.name; sidePanel.tab = 0; sidePanel.page = ""; }
			}

			Controls {
				id: controls
				blocked: root.sideOpen
				onPulled: { Ui.closeMenu(); Ui.statusScreen = ""; Ui.sideScreen = root.screen.name; }
				anchors.verticalCenter: parent.verticalCenter
				// Over a fullscreen window, the strip that brings back the border has the cursor.
				touched: edgeR.shown === 1 && (pressed.hovered
					|| (edgeR.touched && Math.abs(edgeR.touchedAt - canvas.height / 2) < height / 2))
				near: beside.hovered
			}

			NamePlate { id: plate; hint: edgeL.shown !== 1 ? null : dock.hint ?? (Ui.app?.screen === root.screen.name ? Ui.app : null) }
			// What the tour (Tutor.qml) watches for, from the first screen
			readonly property bool tourScreen: root.screen === Quickshell.screens[0]
			Binding { target: Tutor; property: "plateOpen"; value: plate.opened; when: canvas.tourScreen }
			Binding { target: Tutor; property: "controlsOpen"; value: controls.open; when: canvas.tourScreen }
			Binding { target: Tutor; property: "dashOpen"; value: dash.open; when: canvas.tourScreen }
			Binding { target: Tutor; property: "commanding"; value: menu.open && menu.commanding; when: canvas.tourScreen }
			Binding { target: Tutor; property: "sideTab"; value: sidePanel.tab; when: canvas.tourScreen }
			Binding { target: Tutor; property: "frameCanvas"; value: canvas; when: canvas.tourScreen }
			Binding { target: Tutor; property: "finders"; when: canvas.tourScreen
				value: ({ "side.System": () => sidePanel.tabButton(1), "menu.field": () => menu.searchField, "dash.face": () => dash.faceItem() }) }
			Binding { target: Tutor; property: "rects"; when: canvas.tourScreen
				value: ({ menu: menu.glass, plate: plate.glass, controls: controls.glass, side: sidePanel.glass, dash: dash.glass, status: status.glass }) }

			Item {
				id: area
				anchors.fill: parent
				// Read by each Display so it leaves and returns with its edge.
				readonly property var shown: ({ l: edgeL.shown, t: edgeT.shown, r: edgeR.shown, b: edgeB.shown })
				readonly property bool fullscreen: root.fullscreen
			}
		}
	}
}
