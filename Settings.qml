pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// What you can change in awl's config window. Every awl window reads the same file and follows it
// live. To add an option: a property here, a row in ConfigView.qml.
Singleton {
	id: root
	readonly property string folder: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/awl"

	readonly property var defaults: ({ scale: 0, clear: 0.73, speed: 1, style: "liquid", color: "#1a172b", edge: "plain", sound: 0.4, menuSpot: true, pill: ["network", "bluetooth", "battery"], islandSize: 1, islandSpeed: 1, lyricsSize: 1, lyricsGrow: 1.4, lyricsBefore: 2, lyricsAfter: 3, lyricsY: 0.5, wallSwapTime: 0.9, lockAfter: 5, screenOff: 7, sleepAfter: 20, screenOffPlugged: 15, sleepPlugged: 0, batterySaver: 20, lowSleep: 5, kbRepeatRate: 25, kbRepeatDelay: 600, pointerSpeed: 0, touchScroll: 1, mouseScroll: 1, nightWarmth: 4000, duckLevel: 0.25 })
	readonly property alias scale: adapter.scale // size of everything; 0: fitted to the screen (Theme.autoScale)
	readonly property alias clear: adapter.clear // how see-through the glass is, 0 to 1
	readonly property alias speed: adapter.speed // of animations

	readonly property alias style: adapter.style // of the border and panels: flat, frosted or liquid
	readonly property alias color: adapter.color // their tint
	// What the rim of liquid glass bends: "frame" (a picture of the wallpaper, a frame you pick if it
	// moves), "plain" (only still pictures; moving ones leave it clear) or "live" (the screen itself)
	readonly property alias edge: adapter.edge
	readonly property alias sound: adapter.sound // volume of wallpapers that come with sound, 0 = silent
	readonly property alias wallMoving: adapter.wallMoving // moving wallpapers move; off: a still picture of them
	readonly property alias glassBlur: adapter.glassBlur // what's behind awl's glass is blurred (Frame.qml)
	readonly property alias clipHistory: adapter.clipHistory // what's copied is kept for Super+V (Clipboard.qml)
	readonly property alias menuSpot: adapter.menuSpot // the cursor pushed against the middle of the bottom opens the start menu
	readonly property alias pill: adapter.pill // what the dock's small pill shows, top to bottom (SystemState.choices)
	// The island (Island.qml): how big, how quick on top of `speed`, which way it is turned ("auto"
	// follows its border, or "0", "90", "270" degrees), where it is (on border "t", "b", "l" or
	// "r" at a share of its length, or free with its middle at a share of the screen: edge ""),
	// and what it shows
	readonly property alias islandSize: adapter.islandSize
	readonly property alias islandSpeed: adapter.islandSpeed
	readonly property alias islandTurn: adapter.islandTurn
	readonly property alias islandEdge: adapter.islandEdge
	readonly property alias islandAt: adapter.islandAt
	readonly property alias islandX: adapter.islandX
	readonly property alias islandY: adapter.islandY
	readonly property alias islandMedia: adapter.islandMedia
	readonly property alias islandNotes: adapter.islandNotes
	readonly property alias lyrics: adapter.lyrics // the Media tab looks up the words of songs (Lyrics.qml)
	readonly property alias mediaSource: adapter.mediaSource // the Media tab's built-in source: "builtin:sp", "builtin:yt" or ""
	readonly property alias desktopLyrics: adapter.desktopLyrics // the words of the song over the wallpaper (DesktopLyrics.qml)
	readonly property alias lyricsY: adapter.lyricsY // where they are: their middle, as a share of the screen's height
	// How they look (Config › Lyrics): on which side ("left", "center", "right"), how big the words,
	// how much bigger the line being sung, how many lines before and after it, and whether the words
	// take their color from the wallpaper behind them instead of white
	readonly property alias lyricsSide: adapter.lyricsSide
	readonly property alias lyricsSize: adapter.lyricsSize
	readonly property alias lyricsGrow: adapter.lyricsGrow
	readonly property alias lyricsBefore: adapter.lyricsBefore
	readonly property alias lyricsAfter: adapter.lyricsAfter
	readonly property alias lyricsTint: adapter.lyricsTint
	readonly property alias lyricsInverse: adapter.lyricsInverse // the inverse of whatever is behind them, instead
	readonly property alias lyricsOver: adapter.lyricsOver // over every app, full screen ones too, not only on the wallpaper
	readonly property alias dinoBest: adapter.dinoBest // Dino Runner's best, as the game counts it (its distance run)
	readonly property alias snakeBest: adapter.snakeBest // Snake's: the most apples eaten in a run
	readonly property alias newYearSeen: adapter.newYearSeen // the last year whose fireworks were shown (NewYear.qml)
	// Changing wallpapers (WallpaperView.qml): how the new one comes in ("shapes", "circle", "fade" or
	// "instant"), in how many seconds, and whether the shape turns as it grows
	readonly property alias wallSwap: adapter.wallSwap
	readonly property alias wallSwapTime: adapter.wallSwapTime
	readonly property alias wallSpin: adapter.wallSpin
	// Locking and doing nothing (Lock.qml, Idle.qml), in minutes, 0 = never: when the screen locks,
	// turns off and the computer sleeps; and what the lock screen does
	readonly property alias lockAfter: adapter.lockAfter
	readonly property alias dimFirst: adapter.dimFirst // the screen dims a little before it locks or turns off
	readonly property alias screenOff: adapter.screenOff
	readonly property alias sleepAfter: adapter.sleepAfter
	readonly property alias sleepOnBattery: adapter.sleepOnBattery // sleeps only when not plugged in
	// Power (Settings › Power, Power.qml): plugged in, the screen and sleep have their own times (0 =
	// never; sleepAfter and screenOff are on battery); what the lid and the power button do;
	// power saver below this much battery (0 = never); sleeping when the battery is this low (0 = never)
	readonly property alias screenOffPlugged: adapter.screenOffPlugged
	readonly property alias sleepPlugged: adapter.sleepPlugged
	readonly property alias lidBattery: adapter.lidBattery // "sleep", "lock", "screen" (off) or "nothing"
	readonly property alias lidPlugged: adapter.lidPlugged
	readonly property alias powerButton: adapter.powerButton // "off" (shut down), "sleep", "menu" or "nothing"
	readonly property alias batterySaver: adapter.batterySaver
	readonly property alias lowSleep: adapter.lowSleep
	readonly property alias lockOnSleep: adapter.lockOnSleep // locked before the computer sleeps
	readonly property alias nightLight: adapter.nightLight // the screen warmer, only when turned on (NightLight.qml)
	readonly property alias nightWarmth: adapter.nightWarmth // in kelvin: 6500 is the screen as it is
	// Sounds that overlap (Duck.qml, Settings › Sound): the others are lowered to duckLevel while the
	// app you're using plays (duckFocus), or while an app higher in duckOrder does. duckApps: apps put
	// in a group by hand, "name=group" each (assistant, calls, video, music)
	readonly property alias duckAuto: adapter.duckAuto
	readonly property alias duckFocus: adapter.duckFocus
	readonly property alias duckLevel: adapter.duckLevel
	readonly property alias duckOrder: adapter.duckOrder
	readonly property alias duckApps: adapter.duckApps
	readonly property alias lockKey: adapter.lockKey // a key drive plugged in unlocks the lock screen (Drive Manager)
	readonly property alias driveAuto: adapter.driveAuto // drives plugged in are opened (mounted) at once (Drives.qml)
	readonly property alias driveOpen: adapter.driveOpen // and shown in Files Plus
	readonly property alias clock24: adapter.clock24 // 24-hour clock (Settings › Date and time)
	// Keyboard and touchpad (Settings › Keyboard, written to ~/.config/awl/input.lua for hyprland.lua)
	readonly property alias kbLayouts: adapter.kbLayouts // "us" or several, "us,fr"
	readonly property alias kbRepeatRate: adapter.kbRepeatRate // letters a second while a key is held
	readonly property alias kbRepeatDelay: adapter.kbRepeatDelay // ms before a held key repeats
	readonly property alias pointerSpeed: adapter.pointerSpeed // -1 to 1
	readonly property alias touchScroll: adapter.touchScroll // how far two fingers scroll: 1 is Hyprland's usual
	readonly property alias mouseScroll: adapter.mouseScroll // how far a wheel notch scrolls
	readonly property alias mouseNatural: adapter.mouseNatural
	readonly property alias touchNatural: adapter.touchNatural
	readonly property alias touchTap: adapter.touchTap
	readonly property alias touchTyping: adapter.touchTyping // the touchpad is off while typing
	readonly property alias lockFinger: adapter.lockFinger // unlock with the fingerprint reader too
	readonly property alias lockMedia: adapter.lockMedia // what's playing shows on the lock screen
	// Voice (Voice.qml, voice/lex.py): Lex, by holding Super+Space, or by its wake word (its name),
	// saying what it did; and the clean mic (RNNoise), for Lex and Notes, or for every app
	readonly property alias voiceOn: adapter.voiceOn
	readonly property alias voiceWake: adapter.voiceWake
	readonly property alias voiceName: adapter.voiceName
	readonly property alias voiceReplies: adapter.voiceReplies
	readonly property alias voiceMine: adapter.voiceMine // only your voice while the key is held (voice/voiceprint.py)
	readonly property alias voiceBrain: adapter.voiceBrain // a model run here works out what the rules didn't (voice/brain.py)
	readonly property alias voiceBrainModel: adapter.voiceBrainModel
	readonly property alias voiceBrainSwitched: adapter.voiceBrainSwitched // Lex moved to the faster brain on its own (once only)
	readonly property alias voiceBrainSlow: adapter.voiceBrainSlow // the better brain was too slow on this computer
	readonly property alias mailTidy: adapter.mailTidy // read sign-in codes and security alerts go to Gmail's bin (scripts/mail.py)
	readonly property alias mailBinPromotions: adapter.mailBinPromotions // Gmail's Promotions mails go to its bin as they come
	readonly property alias mailBinSocial: adapter.mailBinSocial // and its Social ones
	readonly property alias voiceBrainWhere: adapter.voiceBrainWhere // "here" (Ollama) or "online" (a Claude API key, voice/brain.py)
	readonly property alias voiceBrainOnlineModel: adapter.voiceBrainOnlineModel
	readonly property alias voiceLearn: adapter.voiceLearn // Lex learns what you mean as you go (voice/learned.py)
	// What gaming mode does while it's on (Mode.qml, Config › Gaming): true rests, or turns on, that thing
	readonly property alias gameEdges: adapter.gameEdges
	readonly property alias gameBlur: adapter.gameBlur
	readonly property alias gameWallpaper: adapter.gameWallpaper
	readonly property alias gameLyrics: adapter.gameLyrics
	readonly property alias gameMusic: adapter.gameMusic
	readonly property alias gameNotes: adapter.gameNotes // notifications in the island: "all", "urgent" or "none"
	readonly property alias gameLex: adapter.gameLex
	readonly property alias gameReplay: adapter.gameReplay
	readonly property alias gameAwake: adapter.gameAwake
	readonly property alias gamePower: adapter.gamePower
	readonly property alias cleanMic: adapter.cleanMic
	readonly property alias cleanMicEcho: adapter.cleanMicEcho // the computer's own sound taken out of it
	readonly property alias cleanMicEverywhere: adapter.cleanMicEverywhere
	readonly property alias updateCheck: adapter.updateCheck // a newer awl, looked for at login (Updates.qml)
	readonly property alias callEcho: adapter.callEcho // your own voice coming back on a call, taken out (voice/call-echo.py)

	function set(name: string, value: var): void {
		adapter[name] = value;
		if (!save.running) save.start();
	}

	// Called once by the shell: makes sure the file exists, as only then can changes to it be noticed.
	function start(): void { save.start(); }

	Timer { id: save; interval: 50; onTriggered: file.writeAdapter() }
	FileView {
		id: file
		path: root.folder + "/settings.json"
		blockLoading: true
		printErrors: false
		watchChanges: true
		onFileChanged: if (!save.running) reload()
		onSaved: if (!save.running) reload() // a file that did not exist yet is only watched from here on
		JsonAdapter {
			id: adapter
			property real scale: 0
			property real clear: 0.73
			property real speed: 1
			property string style: "liquid"
			property string color: "#1a172b"
			property string edge: "plain"
			property real sound: 0.4
			property bool menuSpot: true
			property list<string> pill: ["network", "bluetooth", "battery"]
			property real islandSize: 1
			property real islandSpeed: 1
			property string islandTurn: "auto"
			property string islandEdge: "t"
			property real islandAt: 0.5
			property real islandX: 0.5
			property real islandY: 0.15
			property bool islandMedia: true
			property bool islandNotes: true
			property bool lyrics: true
			property string mediaSource: ""
			property bool desktopLyrics: false
			property real lyricsY: 0.5
			property string lyricsSide: "center"
			property real lyricsSize: 1
			property real lyricsGrow: 1.4
			property real lyricsBefore: 2
			property real lyricsAfter: 3
			property bool lyricsTint: false
			property bool lyricsInverse: false
			property bool lyricsOver: false
			property real dinoBest: 0
			property int snakeBest: 0
			property int newYearSeen: 0
			property string wallSwap: "shapes"
			property real wallSwapTime: 0.9
			property bool wallSpin: true
			property real lockAfter: 5
			property bool dimFirst: true
			property real screenOff: 7
			property real sleepAfter: 20
			property bool sleepOnBattery: true
			property bool lockOnSleep: true
			property real screenOffPlugged: 15
			property real sleepPlugged: 0
			property string lidBattery: "sleep"
			property string lidPlugged: "sleep"
			property string powerButton: "off"
			property real batterySaver: 20
			property real lowSleep: 5
			property bool clock24: false
			property bool driveAuto: true
			property bool lockKey: false
			property bool nightLight: false
			property int nightWarmth: 4000
			property bool duckAuto: true
			property bool duckFocus: true
			property real duckLevel: 0.25
			property list<string> duckOrder: ["assistant", "calls", "video", "music"]
			property list<string> duckApps: []
			property bool driveOpen: false
			property string kbLayouts: "us"
			property real kbRepeatRate: 25
			property real kbRepeatDelay: 600
			property real pointerSpeed: 0
			property real touchScroll: 1
			property real mouseScroll: 1
			property bool mouseNatural: false
			property bool touchNatural: false
			property bool touchTap: true
			property bool touchTyping: true
			property bool lockFinger: true
			property bool lockMedia: true
			property bool voiceOn: false // Lex is off until turned on in Config › Voice
			property bool voiceWake: false
			property string voiceName: "Lex"
			property bool voiceReplies: true
			property bool voiceMine: false
			property bool voiceBrain: false
			property string voiceBrainModel: "qwen2.5:3b"
			property bool voiceBrainSwitched: false
			property bool voiceBrainSlow: false
			property bool mailTidy: true
			property bool mailBinPromotions: false
			property bool mailBinSocial: false
			property bool voiceLearn: true
			property string voiceBrainWhere: "here"
			property string voiceBrainOnlineModel: "claude-haiku-5-5"
			property bool cleanMic: false
			property bool cleanMicEcho: true
			property bool cleanMicEverywhere: false
			property bool callEcho: false
			property bool updateCheck: true
			property bool wallMoving: true
			property bool clipHistory: true
			property bool glassBlur: true
			property bool gameEdges: true
			property bool gameBlur: true
			property bool gameWallpaper: true
			property bool gameLyrics: true
			property bool gameMusic: true
			property string gameNotes: "all"
			property bool gameLex: true
			property bool gameReplay: false
			property bool gameAwake: true
			property bool gamePower: false
		}
	}
}
