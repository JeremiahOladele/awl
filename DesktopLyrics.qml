import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import QtQuick
import QtQuick.Effects

// The words of the song playing, over the wallpaper and under the windows (Settings.desktopLyrics,
// turned on in the Media tab). A carousel: the line being sung big, the ones before and after it
// smaller and fainter, rolling up as the song goes. Needs words with times (Lyrics.qml); a paused
// song's are dimmed. Dragged up or down to move it (Settings.lyricsY); it takes no other clicks,
// and none beside it. Config › Lyrics sets the rest: which side, how big, how many lines, and
// whether the words take their color from the wallpaper behind them.
// Or over every app, full screen ones too (Settings.lyricsOver): then clicks go through them while a
// window is there, and they make room for awl's own panels. Their color can be the inverse of what is
// behind them (Settings.lyricsInverse, see behind).
// Made by Frame, which says where the side panel and the wallpaper picker are while they are out:
// the words move aside for them, and come back once they close. The start menu just goes over them.
PanelWindow {
	id: root
	// In the screen's own pixels: the side panel's left edge (the screen's width while it is in), and
	// the wallpaper picker's box (empty while it is in)
	property real panelEdge: screen.width
	property rect pickerBox: Qt.rect(0, 0, 0, 0)
	property bool away: false // a full screen app is over them, or gaming mode: nothing drawn, so nothing to redraw
	property var blockers: [] // the shapes of awl's panels that are out, in awl's own units
	readonly property bool over: Settings.lyricsOver
	readonly property var monitor: Hyprland.monitorFor(screen)
	readonly property var windows: monitor?.activeWorkspace?.toplevels.values ?? []
	readonly property bool through: over && windows.length > 0 // the clicks are the app's
	readonly property bool blocked: over && blockers.some(b => {
		const k = Theme.scale;
		return b && b.width > 0 && b.height > 0 && b.x * k < words.x + words.width && (b.x + b.width) * k > words.x
			&& b.y * k < words.y + words.height && (b.y + b.height) * k > words.y;
	})
	readonly property bool wanted: Settings.desktopLyrics && Lyrics.state === "synced" && Lyrics.lines.length > 0 && Lyrics.player !== null
	readonly property bool playing: Lyrics.player?.isPlaying ?? false

	readonly property string side: ["left", "right"].includes(Settings.lyricsSide) ? Settings.lyricsSide : "center"
	readonly property int before: Math.round(Math.max(0, Math.min(8, Settings.lyricsBefore)))
	readonly property int after: Math.round(Math.max(0, Math.min(8, Settings.lyricsAfter)))
	readonly property real grow: Math.max(1, Settings.lyricsGrow) // the sung line, against the others
	// The sung line's size; the others are drawn as big and shrunk by `grow`, so they grow smoothly
	readonly property int big: Math.round(27 * Theme.scale * Math.max(0.3, Settings.lyricsSize) * grow)
	readonly property real gap: 14 * Theme.scale * Math.max(0.3, Settings.lyricsSize)
	readonly property real pad: 14 * Theme.scale
	// One line's height, sung and not (a line that wraps is taller: the rest make room)
	readonly property real nowHeight: metrics.height + gap
	readonly property real otherHeight: metrics.height / grow + gap
	FontMetrics { id: metrics; font { pixelSize: root.big; weight: Font.Bold } }

	// Which layer it is on counts from when it is shown: it goes for a moment to change it
	property bool moving: false
	onOverChanged: { moving = true; back.restart(); }
	Timer { id: back; interval: 120; onTriggered: root.moving = false }
	visible: (wanted || words.opacity > 0) && !away && !moving
	color: "transparent"
	exclusionMode: ExclusionMode.Ignore
	WlrLayershell.layer: over ? WlrLayer.Overlay : WlrLayer.Bottom
	WlrLayershell.namespace: "awl-lyrics"
	WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
	// The whole screen: the words move inside it, so neither a drag nor a push moves anything of the
	// compositor's. Only the words themselves take the cursor.
	anchors { top: true; bottom: true; left: true; right: true }
	mask: Region { item: root.through ? null : words }

	// Across: off the dock and the border, on their side, and clear of the side panel while it is out
	// (narrower if they must be)
	readonly property real roomL: Math.round((Theme.sides.l + 28) * Theme.scale)
	readonly property real roomR: Math.min(screen.width - Math.round((Theme.sides.r + 28) * Theme.scale), panelEdge - 28 * Theme.scale)
	readonly property real wide: Math.round(side === "center" ? Math.min(screen.width * 0.7, 1200 * Theme.scale)
		: Math.min(screen.width * 0.42, 820 * Theme.scale))
	readonly property real homeX: side === "left" ? roomL
		: side === "right" ? screen.width - Math.round((Theme.sides.r + 28) * Theme.scale) - wide : Math.round((screen.width - wide) / 2)
	readonly property real wordsWidth: Math.max(200 * Theme.scale, Math.min(wide, roomR - roomL))
	readonly property real wordsX: Math.max(roomL, Math.min(homeX, roomR - wordsWidth))

	// Up and down: from Settings.lyricsY, or under the cursor while dragged. Lifted over the wallpaper
	// picker while it is out and they would be behind it.
	readonly property real restY: Math.max(0, Math.min(height - words.height, Settings.lyricsY * height - words.height / 2))
	readonly property real lift: 20 * Theme.scale
	readonly property bool overPicker: pickerBox.width > 0 && wordsX < pickerBox.x + pickerBox.width && wordsX + wordsWidth > pickerBox.x
		&& restY + words.height > pickerBox.y - lift
	readonly property real homeY: overPicker ? Math.max(0, pickerBox.y - lift - words.height) : restY
	function settle(): void { words.y = Qt.binding(() => root.homeY); }
	// They glide to a new place (pushed, or a setting changed), but not into their first one
	property bool placed: false
	component Glide: NumberAnimation { duration: Theme.ms(450); easing.type: Easing.OutCubic }
	Timer { running: root.height > 0 && !root.placed; interval: 400; onTriggered: root.placed = true }

	// How faint a line is, k lines from the sung one, when n are shown on that side
	function fade(k: int, n: int): real { return k > n ? 0 : 0.62 * (1 - (k - 1) / (n + 0.5)); }

	// --- The words' color: white, or from the wallpaper behind them (Settings.lyricsTint) ---------
	property color ink: "white"
	property color shade: Qt.rgba(0, 0, 0, 0.7) // the shadow: light under dark words
	Behavior on ink { ColorAnimation { duration: Theme.ms(700) } }
	Behavior on shade { ColorAnimation { duration: Theme.ms(700) } }
	// What the screen shows: a still one's small picture; for a moving one, the frame picked for behind
	// the glass (of Wallpaper Engine's scenes, the one it saved of itself: their small picture is the
	// shop's square preview, not what is on screen)
	readonly property string picture: {
		const w = Wallpapers.current;
		const p = !w ? "" : w.kind === "image" ? w.thumb || w.path : w.picture || w.still || w.thumb;
		return p ? "file://" + p : "";
	}
	readonly property bool tinting: Settings.lyricsTint && !inverse && picture !== ""
	readonly property rect spot: Qt.rect(words.x, words.y, words.width, words.height)
	onSpotChanged: if (tinting) look.restart()
	onTintingChanged: {
		if (tinting) look.restart();
		else { ink = "white"; shade = Qt.rgba(0, 0, 0, 0.7); }
	}
	onVisibleChanged: if (visible && tinting) look.restart()
	Timer { id: look; interval: 120; onTriggered: sampler.requestPaint() }
	// The picture's shape, to lay it on the screen as the wallpaper is (filling it, cut to fit)
	Image {
		id: probe
		visible: false
		asynchronous: true
		source: root.tinting ? root.picture : ""
		sourceSize.width: 64
		onStatusChanged: if (status === Image.Ready) look.restart()
		onImplicitWidthChanged: look.restart() // one already loaded once is ready at once, unannounced
	}
	// The wallpaper, small, as the screen shows it: what is behind the words is read from here.
	// Never seen.
	Canvas {
		id: sampler
		opacity: 0
		width: 120
		height: Math.max(1, Math.round(120 * root.screen.height / Math.max(1, root.screen.width)))
		property string loaded: ""
		readonly property string want: root.tinting ? root.picture : ""
		// Only the one in use is kept. A picture loaded before is ready at once, and then the canvas
		// doesn't say so: it is looked at here, or the words kept the last wallpaper's color.
		onWantChanged: {
			if (loaded && loaded !== want) unloadImage(loaded);
			loaded = "";
			if (!want) return;
			loadImage(want);
			took();
		}
		onImageLoaded: took()
		function took(): void {
			if (!want) return;
			if (isImageLoaded(want)) {
				loaded = want;
				look.restart();
			} else if (isImageError(want)) {
				root.ink = "white";
				root.shade = Qt.rgba(0, 0, 0, 0.7);
			}
		}
		onPaint: root.sample()
	}
	function sample(): void {
		if (!tinting || probe.status !== Image.Ready || String(probe.source) !== picture || sampler.loaded !== picture || !sampler.isImageLoaded(picture)) return;
		const ctx = sampler.getContext("2d");
		const W = sampler.width, H = sampler.height;
		const k = Math.max(W / probe.implicitWidth, H / probe.implicitHeight);
		const dw = probe.implicitWidth * k, dh = probe.implicitHeight * k;
		ctx.clearRect(0, 0, W, H);
		ctx.drawImage(picture, (W - dw) / 2, (H - dh) / 2, dw, dh);
		const f = W / screen.width;
		const x = Math.max(0, Math.min(W - 1, Math.floor(spot.x * f))), y = Math.max(0, Math.min(H - 1, Math.floor(spot.y * f)));
		const w = Math.max(1, Math.min(W - x, Math.ceil(spot.width * f))), h = Math.max(1, Math.min(H - y, Math.ceil(spot.height * f)));
		const px = ctx.getImageData(x, y, w, h).data;
		// The colors behind, the vivid ones counting most (a plain average turns everything grey),
		// and how bright it is there overall
		let r = 0, g = 0, b = 0, weight = 0, light = 0, n = 0;
		for (let i = 0; i + 3 < px.length; i += 4) {
			const pr = px[i] / 255, pg = px[i + 1] / 255, pb = px[i + 2] / 255;
			const hi = Math.max(pr, pg, pb), c = hi - Math.min(pr, pg, pb);
			const wt = 0.02 + c * c * (0.3 + hi);
			r += pr * wt; g += pg * wt; b += pb * wt; weight += wt;
			light += 0.299 * pr + 0.587 * pg + 0.114 * pb; n++;
		}
		if (!n) return;
		const mean = Qt.rgba(r / weight, g / weight, b / weight, 1);
		const hue = Math.max(0, mean.hslHue), sat = mean.hslSaturation;
		const grey = sat < 0.08;
		const s = grey ? sat : Math.max(0.35, Math.min(0.85, sat * 1.25));
		if (light / n > 0.62) { // a bright spot: dark words of its color, a light glow under them
			ink = Qt.hsla(hue, grey ? sat : Math.max(0.4, s), 0.2, 1);
			shade = Qt.rgba(1, 1, 1, 0.6);
		} else { // light words of its color, never quite white
			ink = Qt.hsla(hue, s, grey ? 0.9 : 0.8, 1);
			shade = Qt.rgba(0, 0, 0, 0.7);
		}
	}

	// --- Or the inverse of what is behind them (Settings.lyricsInverse) ----------------------------
	// What the screen shows there, without the words: the wallpaper's picture (of a moving one, the same
	// frame as above), and the windows, drawn in their places. shaders/inverse.frag reads it, letter by
	// letter. The screen itself can't be read for this: the words are on it.
	readonly property bool inverse: Settings.lyricsInverse
	Loader {
		id: behind
		active: root.inverse && root.visible
		anchors.fill: parent
		sourceComponent: Item {
			id: scene
			readonly property var tex: texture
			// The windows under the words, the lowest first, from the highest one that hides the rest
			readonly property var under: {
				if (!root.over) return [];
				const s = root.spot, m = root.monitor;
				const box = t => { const o = t.lastIpcObject; return o?.at && o?.size ? Qt.rect(o.at[0] - root.screen.x, o.at[1] - root.screen.y, o.size[0], o.size[1]) : Qt.rect(0, 0, 0, 0); };
				const rank = t => { const o = t.lastIpcObject; return (o?.fullscreen ? 2e6 : o?.floating ? 1e6 : 0) - (o?.focusHistoryID ?? 0); };
				const all = root.windows.filter(t => t.wayland).map(t => ({ t: t, b: box(t), r: rank(t) }))
					.filter(w => w.b.x < s.x + s.width && w.b.x + w.b.width > s.x && w.b.y < s.y + s.height && w.b.y + w.b.height > s.y).sort((a, b) => a.r - b.r);
				for (let i = all.length - 1; i > 0; i--) {
					const b = all[i].b;
					if (b.x <= s.x && b.y <= s.y && b.x + b.width >= s.x + s.width && b.y + b.height >= s.y + s.height && !String(all[i].t.lastIpcObject?.class ?? "").startsWith("awl-")) return all.slice(i).map(w => w.t);
				}
				return all.map(w => w.t);
			}
			Item {
				id: laid
				anchors.fill: parent
				Rectangle { anchors.fill: parent; color: "black" }
				Image {
					anchors.fill: parent
					asynchronous: true
					fillMode: Image.PreserveAspectCrop
					sourceSize.width: root.screen.width
					source: root.picture
				}
				Repeater {
					model: ScriptModel { values: scene.under }
					ScreencopyView {
						id: shot
						required property var modelData
						readonly property var o: modelData.lastIpcObject
						z: scene.under.indexOf(modelData)
						x: (o?.at?.[0] ?? 0) - root.screen.x
						y: (o?.at?.[1] ?? 0) - root.screen.y
						width: o?.size?.[0] ?? 0
						height: o?.size?.[1] ?? 0
						captureSource: modelData.wayland
						// Not `live`: a new picture comes each time the screen changes, and coloring the words
						// changes it, so it would go round and round. Asked for now and then, a still screen is
						// only read once. No more often than this: each one copies the whole window.
						Timer { interval: 66; repeat: true; running: shot.hasContent; onTriggered: shot.captureFrame() }
					}
				}
			}
			// Windows' places aren't told as they move
			Timer { interval: 500; repeat: true; running: root.over && root.windows.some(t => t.lastIpcObject?.floating && !t.lastIpcObject?.fullscreen); onTriggered: Hyprland.refreshToplevels() }
			ShaderEffectSource {
				id: texture
				visible: false
				sourceItem: laid
				hideSource: true
				sourceRect: Qt.rect(words.x, words.y - inked.spill, words.width, words.height + 2 * inked.spill)
				width: words.width
				height: words.height + 2 * inked.spill
			}
		}
	}
	Component { // the effect on the words, one or the other
		id: inverted
		ShaderEffect {
			property var source
			property var behind: behind_.item?.tex ?? null
			readonly property var behind_: root.behindLoader
			fragmentShader: Qt.resolvedUrl("shaders/inverse.frag.qsb")
			// MultiEffect makes room for its shadow around the words' picture, and leaves it so when it
			// goes: the words came out smaller
			Component.onCompleted: inked.layer.sourceRect = Qt.rect(0, 0, 0, 0)
		}
	}
	readonly property var behindLoader: behind
	Component {
		id: shadowed
		MultiEffect {
			shadowEnabled: true
			shadowColor: root.shade
			shadowBlur: 0.7
			shadowVerticalOffset: 2
			shadowHorizontalOffset: 0
		}
	}

	// Shows it can be moved: a faint outline and a grip while the cursor is on it
	Rectangle {
		id: outline
		x: words.x; y: words.y
		width: words.width; height: words.height
		radius: 26 * Theme.scale
		color: Qt.alpha("white", 0.05)
		border { width: 1; color: Qt.alpha("white", 0.2) }
		opacity: words.opacity > 0 && (hover.hovered || drag.active || gear.hovered) ? 1 : 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(200) } }
		Icon {
			anchors { right: parent.right; rightMargin: 14 * Theme.scale; verticalCenter: parent.verticalCenter }
			name: "updown"
			size: 22 * Theme.scale
			color: Qt.alpha("white", 0.7)
		}
	}

	Item {
		id: words
		x: root.wordsX
		width: root.wordsWidth
		height: Math.round(root.pad * 2 + root.nowHeight + (root.before + root.after) * root.otherHeight)
		y: root.homeY
		Behavior on x { enabled: root.placed; Glide {} }
		Behavior on width { enabled: root.placed; Glide {} }
		Behavior on y { enabled: root.placed && !drag.active; Glide {} }
		HoverHandler { id: hover; cursorShape: Qt.SizeVerCursor }
		DragHandler {
			id: drag
			target: words
			xAxis.enabled: false
			yAxis.minimum: 0
			yAxis.maximum: root.height - words.height
			cursorShape: Qt.SizeVerCursor
			onActiveChanged: if (!active) {
				Settings.set("lyricsY", (words.y + words.height / 2) / root.height);
				root.settle();
			}
		}
		opacity: root.wanted && !root.blocked ? (root.playing ? 1 : 0.45) : 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(500); easing.type: Easing.InOutQuad } }

		// The lines themselves, with room above and below the block for lines that wrap (a layer
		// cuts off what is outside it). A soft shadow under all of it, so it reads on any wallpaper.
		Item {
			id: inked
			readonly property real spill: 3 * root.nowHeight
			anchors { fill: parent; topMargin: -spill; bottomMargin: -spill }
			layer.enabled: true
			layer.effect: root.inverse ? inverted : shadowed

			ListView {
				id: roll
				anchors.fill: parent
				interactive: false
				model: Lyrics.state === "synced" ? Lyrics.lines : []
				// The sung line held with `before` lines' room above it; before the first, the first waits there
				currentIndex: Math.max(0, Lyrics.line)
				highlight: Item {}
				highlightRangeMode: ListView.StrictlyEnforceRange
				preferredHighlightBegin: inked.spill + root.pad + root.before * root.otherHeight
				preferredHighlightEnd: preferredHighlightBegin + root.nowHeight
				highlightMoveDuration: Theme.ms(700)
				delegate: Item {
					id: line
					required property var modelData
					required property int index
					// Lines ahead of the sung one (more than 0) or behind it
					readonly property int ahead: index - (Lyrics.line < 0 ? -1 : Lyrics.line)
					readonly property bool now: ahead === 0
					property real size: now ? 1 : 1 / root.grow
					Behavior on size { NumberAnimation { duration: Theme.ms(550); easing.type: Easing.OutCubic } }
					width: roll.width
					height: sung.implicitHeight * size + root.gap
					opacity: now ? 1 : ahead < 0 ? root.fade(-ahead, root.before) : root.fade(ahead, root.after)
					Behavior on opacity { NumberAnimation { duration: Theme.ms(550) } }
					Text {
						id: sung
						// Laid out as wide as it will be once shrunk, so a small line wraps no sooner than a big one
						width: (roll.width - 40 * Theme.scale) / line.size
						x: root.side === "left" ? 20 * Theme.scale : root.side === "right" ? roll.width - 20 * Theme.scale - width : (roll.width - width) / 2
						anchors.verticalCenter: parent.verticalCenter
						scale: line.size
						transformOrigin: root.side === "left" ? Item.Left : root.side === "right" ? Item.Right : Item.Center
						horizontalAlignment: root.side === "left" ? Text.AlignLeft : root.side === "right" ? Text.AlignRight : Text.AlignHCenter
						wrapMode: Text.Wrap
						textFormat: Text.PlainText
						text: String(line.modelData[1] ?? "").trim() || "♪"
						color: root.ink
						font { pixelSize: root.big; weight: Font.Bold }
					}
				}
			}
		}
	}

	// Opens Config › Lyrics, at the top right while the cursor is on the words
	RoundIcon {
		id: gear
		x: words.x + words.width - width - 12 * Theme.scale
		y: words.y + 12 * Theme.scale
		width: Math.round(34 * Theme.scale)
		height: width
		icon: "sliders"
		iconSize: 16 * Theme.scale
		opacity: outline.opacity
		visible: opacity > 0
		onClicked: Lyrics.configure()
		Tip { visible: gear.hovered; text: "Desktop lyrics settings" }
	}
}
