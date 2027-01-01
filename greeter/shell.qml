//@ pragma AppId awl-greeter
//@ pragma ShellId awl-greeter
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import Quickshell.Services.Greetd
import QtQuick
import QtQuick.Effects

// awl's login screen. greetd starts it (run.sh, in a Hyprland of its own: hyprland-greeter.lua) as
// the "greeter" user, who can't read your home folder: so it uses nothing of awl's, only what
// install.sh copied next to it (wallpaper.jpg, look.json). It asks greetd to check the password,
// then to start the session picked, and quits; greetd starts the session.
//
// Remembers the last user and session in /var/cache/awl-greeter/last.json.
// AWL_GREETER_DRY=1: Restart and Turn off only say what they'd do (for testing).
// AWL_GREETER_ICONS: where people's pictures are, in place of /var/lib/AccountsService/icons (for testing).
ShellRoot {
	id: root
	readonly property string here: Quickshell.shellPath("")
	readonly property string cache: Quickshell.env("AWL_GREETER_CACHE") || "/var/cache/awl-greeter"
	readonly property bool dry: Quickshell.env("AWL_GREETER_DRY") === "1"

	// ---- the look (install.sh writes look.json from awl's settings)
	property color accent: "#8fabb8"
	property bool clock24: false
	FileView {
		path: root.here + "look.json"
		printErrors: false
		onLoaded: {
			try {
				const l = JSON.parse(text());
				if (l.color)
					root.accent = l.color;
				root.clock24 = !!l.clock24;
			} catch (e) {}
		}
	}
	readonly property color ink: "#f4f2fa"
	readonly property color dim: "#c4c0d4"
	readonly property color bad: "#ff6b7d"

	// ---- who can log in: people's accounts in /etc/passwd
	property var users: []
	FileView {
		path: Quickshell.env("AWL_GREETER_PASSWD") || "/etc/passwd"
		onLoaded: {
			const out = [];
			for (const line of text().split("\n")) {
				const f = line.split(":");
				if (f.length < 7)
					continue;
				const uid = Number(f[2]);
				if (uid < 1000 || uid >= 60000 || /nologin|false$/.test(f[6]))
					continue;
				out.push({
					name: f[0],
					full: f[4].split(",")[0] || f[0],
					// their picture, as the system's account service keeps it (awl's Dashboard sets it)
					face: (Quickshell.env("AWL_GREETER_ICONS") || "/var/lib/AccountsService/icons") + "/" + f[0]
				});
			}
			root.users = out;
		}
	}
	// ---- what can be started: the Wayland sessions
	property var sessions: []
	Process {
		running: true
		command: ["python3", root.here + "sessions.py"]
		stdout: StdioCollector {
			onStreamFinished: {
				try {
					root.sessions = JSON.parse(text);
				} catch (e) {}
			}
		}
	}
	// ---- last time's choices
	property string lastUser: ""
	property string lastSession: ""
	FileView {
		id: last
		path: root.cache + "/last.json"
		printErrors: false
		onLoaded: {
			try {
				const l = JSON.parse(text());
				root.lastUser = l.user ?? "";
				root.lastSession = l.session ?? "";
			} catch (e) {}
		}
	}
	function remember(): void {
		last.setText(JSON.stringify({
			user: user?.name ?? "",
			session: session?.name ?? ""
		}));
	}

	property int userAt: 0
	property int sessionAt: 0
	readonly property var user: users[userAt] ?? null
	readonly property var session: sessions[sessionAt] ?? null
	// once both lists are in, start on last time's (or awl's own session, or the plain Hyprland login)
	property bool placed: false
	function place(): void {
		if (placed || users.length === 0 || sessions.length === 0)
			return;
		placed = true;
		userAt = Math.max(0, users.findIndex(u => u.name === lastUser));
		let s = sessions.findIndex(x => x.name === lastSession);
		if (s < 0)
			s = sessions.findIndex(x => x.file === "awl.desktop");
		if (s < 0)
			s = sessions.findIndex(x => x.name === "Hyprland");
		sessionAt = Math.max(0, s);
	}
	onUsersChanged: place()
	onSessionsChanged: place()
	onLastUserChanged: if (placed)
		userAt = Math.max(0, users.findIndex(u => u.name === lastUser))

	// ---- logging in, through greetd
	// A finger works too. greetd's PAM (pam-greetd) waits up to 5 s for one on the reader (pam_fprintd)
	// before it asks for the password, and while it waits greetd can't be stopped or answered. So the
	// login screen listens in rounds: a session started for the person shown, the reader's "Place your
	// finger…" taken as the sign that it's listening, and when the password is asked for (the round is
	// over), the password typed meanwhile is handed over, or the next round started. Someone with no
	// finger added is asked for the password straight away: then it waits for the password, as before.
	readonly property var gd: fakeGd.item ?? Greetd // the real one, or (testing) FakeGreetd.qml
	property string message: ""
	property bool wrong: false
	property bool busy: false // a password was typed, and is being checked
	property string typed: "" // typed while a round listened for a finger: handed over when it asks
	property string lockedOut: "" // what to say when too many wrong passwords locked the account for a while
	property int tries: 0 // wrong passwords: each one shakes the card
	property bool asked: false // PAM is waiting for the password
	property bool fingerHere: false // the reader is listening for this person's finger
	property bool launching: false
	property int errorsInRow: 0
	property bool wantListen: false
	readonly property string hint: busy || launching ? "Checking…" : fingerHere ? "Password, or touch the fingerprint reader" : "Password"
	function listen(): void {
		wantListen = true;
		listenSoon.restart();
	}
	Timer {
		id: listenSoon
		interval: 250
		onTriggered: {
			if (!root.wantListen || root.launching || !root.user || !root.session || !root.gd.available)
				return;
			if (root.gd.state !== GreetdState.Inactive) { // the last round still ending
				restart();
				return;
			}
			root.wantListen = false;
			root.asked = false;
			root.gd.createSession(root.user.name);
		}
	}
	onPlacedChanged: if (placed)
		listen()
	onUserChanged: {
		fingerHere = false;
		typed = "";
		busy = false;
		if (!placed)
			return;
		if (asked && gd.state !== GreetdState.Inactive) // a round still listening is ended when it asks
			gd.cancelSession();
		listen();
	}
	function login(password: string): void {
		if (!user || !session || busy || launching)
			return;
		if (!gd.available) {
			message = "The login service (greetd) isn't running.";
			wrong = true;
			return;
		}
		typed = password;
		lockedOut = "";
		busy = true;
		wrong = false;
		message = "";
		if (asked && gd.user === user.name)
			give();
		else if (gd.state === GreetdState.Inactive) {
			wantListen = false;
			asked = false;
			gd.createSession(user.name);
		}
		// else a round is listening for a finger: the password goes when it asks, within 5 s
	}
	function give(): void {
		asked = false;
		const p = typed;
		typed = "";
		gd.respond(p);
	}
	function failed(why: string): void {
		busy = false;
		wrong = true;
		typed = "";
		message = why;
		tries++;
		asked = false;
		fingerHere = false;
		if (gd.state !== GreetdState.Inactive)
			gd.cancelSession();
		if (errorsInRow < 3)
			listen();
	}
	Connections {
		target: root.gd
		function onAuthMessage(text, error, responseRequired, echoResponse) {
			if (root.gd.user !== (root.user?.name ?? "")) { // a round for someone no longer shown
				if (responseRequired) {
					root.gd.cancelSession();
					root.listen();
				}
				return;
			}
			if (responseRequired) {
				root.asked = true;
				root.errorsInRow = 0;
				if (root.busy)
					root.give();
				else if (root.fingerHere) { // the round is over: listen again
					root.fingerHere = false;
					root.gd.cancelSession();
					root.listen();
				}
				// else no finger added: it waits for the password
				return;
			}
			// the reader: "Place your finger on …", "Swipe your finger across …", "Failed to match fingerprint"
			if (/finger|thumb|swipe/i.test(text)) {
				root.fingerHere = true;
				if (/failed|again|too fast|too short|not centered/i.test(text)) {
					root.message = "That finger wasn't recognised. Try again, or type your password.";
					root.wrong = true;
				}
				return;
			}
			// pam_faillock: "The account is locked due to 3 failed logins." "(10 minutes left to unlock)"
			if (/account is locked/i.test(text)) {
				root.lockedOut = "Too many wrong passwords. Try again in a few minutes.";
				return;
			}
			const left = text.match(/(\d+) minutes? left to unlock/i);
			if (left) {
				const n = Math.max(1, Number(left[1]));
				root.lockedOut = "Too many wrong passwords. Try again in " + n + (n === 1 ? " minute." : " minutes.");
				return;
			}
			if (error) {
				root.message = text;
				root.wrong = true;
			}
		}
		function onAuthFailure(text) {
			// greetd only says "pam_authenticate: AUTH_ERR" and the like; a locked account says so in auth
			// messages before this
			root.failed(root.lockedOut ? root.lockedOut : root.message && root.wrong && !/finger/.test(root.message) ? root.message : "That password isn't right.");
		}
		function onError(text) {
			root.errorsInRow++;
			root.failed("Couldn't log in: " + text);
		}
		function onReadyToLaunch() {
			root.launching = true;
			root.fingerHere = false;
			root.remember();
			root.message = "Starting " + root.session.name + "…";
			root.wrong = false;
			root.gd.launch(root.session.command, root.session.env, true);
		}
	}
	// For testing only (AWL_GREETER_DRY=1 and AWL_GREETER_FAKE=1): a pretend greetd, not installed
	LazyLoader {
		id: fakeGd
		active: root.dry && Quickshell.env("AWL_GREETER_FAKE") === "1"
		source: "FakeGreetd.qml"
	}

	function power(what: string): void {
		if (dry) {
			console.log("AWL_GREETER_POWER", what);
			message = "(test) would " + what;
			return;
		}
		Quickshell.execDetached(["systemctl", what]);
	}

	SystemClock {
		id: clock
		precision: SystemClock.Minutes
	}

	// For testing only (AWL_GREETER_DRY=1): type a password, or take a picture of the screen
	property Item shown: null
	LazyLoader {
		active: root.dry
		IpcHandler {
			target: "greeter"
			function login(password: string): void {
				root.login(password);
			}
			function shot(path: string): void {
				root.shown?.grabToImage(r => r.saveToFile(path));
			}
			function state(): string {
				return JSON.stringify({
					user: root.user?.name,
					session: root.session?.name,
					message: root.message,
					wrong: root.wrong,
					busy: root.busy,
					asked: root.asked,
					fingerHere: root.fingerHere,
					hint: root.hint
				});
			}
			function finger(right: bool): void { // with the pretend greetd: a finger on the reader
				root.gd.touch?.(right);
			}
			function next(): void { // the next person
				root.userAt = (root.userAt + 1) % root.users.length;
			}
		}
	}

	Variants {
		model: Quickshell.screens
		PanelWindow {
			id: win
			required property ShellScreen modelData
			screen: modelData
			anchors {
				top: true
				bottom: true
				left: true
				right: true
			}
			exclusionMode: ExclusionMode.Ignore
			WlrLayershell.layer: WlrLayer.Overlay
			WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
			WlrLayershell.namespace: "awl-greeter"
			color: "#101013"
			readonly property real u: Math.max(0.6, Math.min(width / 1280, height / 720)) // 1 at 1280×720
			Component.onCompleted: if (!root.shown)
				root.shown = page
			Item {
				id: page
				anchors.fill: parent

				// the wallpaper, blurred behind the card
				Image {
					id: wall
					anchors.fill: parent
					source: "file://" + root.here + "wallpaper.jpg"
					fillMode: Image.PreserveAspectCrop
					asynchronous: true
					visible: false
				}
				MultiEffect {
					anchors.fill: parent
					source: wall
					visible: wall.status === Image.Ready
					blurEnabled: true
					blurMax: 64
					blur: 0.55
					brightness: -0.12
				}
				Rectangle { // no picture: a soft gradient
					anchors.fill: parent
					visible: wall.status !== Image.Ready
					gradient: Gradient {
						GradientStop {
							position: 0
							color: Qt.darker(root.accent, 3.2)
						}
						GradientStop {
							position: 1
							color: "#101013"
						}
					}
				}

				// the time
				Column {
					anchors {
						horizontalCenter: parent.horizontalCenter
						top: parent.top
						topMargin: 70 * win.u
					}
					spacing: 2 * win.u
					Text {
						anchors.horizontalCenter: parent.horizontalCenter
						text: Qt.formatDateTime(clock.date, root.clock24 ? "HH:mm" : "h:mm")
						color: root.ink
						font {
							pixelSize: 96 * win.u
							weight: Font.Light
						}
					}
					Text {
						anchors.horizontalCenter: parent.horizontalCenter
						text: Qt.formatDateTime(clock.date, "dddd, d MMMM")
						color: root.dim
						font.pixelSize: 18 * win.u
					}
				}

				// the card: who, and the password
				Rectangle {
					id: card
					anchors {
						horizontalCenter: parent.horizontalCenter
						top: parent.verticalCenter // grows downwards when a message shows under the password
						topMargin: -90 * win.u
					}
					width: 340 * win.u
					height: inner.height + 48 * win.u
					radius: 28 * win.u
					color: Qt.rgba(1, 1, 1, 0.09)
					border {
						width: 1
						color: Qt.rgba(1, 1, 1, 0.16)
					}
					transform: Translate {
						id: nudge
					}
					Connections {
						target: root
						function onTriesChanged() {
							shake.restart();
						}
					}
					SequentialAnimation {
						id: shake
						loops: 1
						NumberAnimation {
							target: nudge
							property: "x"
							to: -14 * win.u
							duration: 50
						}
						NumberAnimation {
							target: nudge
							property: "x"
							to: 12 * win.u
							duration: 70
						}
						NumberAnimation {
							target: nudge
							property: "x"
							to: -7 * win.u
							duration: 70
						}
						NumberAnimation {
							target: nudge
							property: "x"
							to: 0
							duration: 60
						}
					}

					Column {
						id: inner
						anchors {
							horizontalCenter: parent.horizontalCenter
							top: parent.top
							topMargin: 24 * win.u
						}
						width: parent.width - 48 * win.u
						spacing: 14 * win.u

						// who: a round initial, the name, arrows when there are more people
						Item {
							width: parent.width
							height: 84 * win.u
							Rectangle {
								id: face
								anchors.horizontalCenter: parent.horizontalCenter
								width: 84 * win.u
								height: width
								radius: width / 2
								color: Qt.alpha(root.accent, 0.55)
								border {
									width: 2
									color: Qt.rgba(1, 1, 1, 0.25)
								}
								ClippingRectangle {
									anchors.fill: parent
									anchors.margins: 2
									radius: width / 2
									color: "transparent"
									visible: picture.status === Image.Ready
									Image {
										id: picture
										anchors.fill: parent
										source: root.user ? "file://" + root.user.face : ""
										sourceSize: Qt.size(256, 256)
										fillMode: Image.PreserveAspectCrop
										asynchronous: true
										cache: false
									}
								}
								Text {
									anchors.centerIn: parent
									visible: picture.status !== Image.Ready
									text: (root.user?.full ?? "?").slice(0, 1).toUpperCase()
									color: root.ink
									font {
										pixelSize: 38 * win.u
										weight: Font.DemiBold
									}
								}
							}
							Repeater {
								model: root.users.length > 1 ? [-1, 1] : []
								Rectangle {
									required property int modelData
									anchors {
										verticalCenter: face.verticalCenter
										horizontalCenter: face.horizontalCenter
										horizontalCenterOffset: modelData * 80 * win.u
									}
									width: 30 * win.u
									height: width
									radius: width / 2
									color: Qt.rgba(1, 1, 1, swap.containsMouse ? 0.16 : 0.07)
									Text {
										anchors.centerIn: parent
										text: parent.modelData < 0 ? "‹" : "›"
										color: root.ink
										font.pixelSize: 20 * win.u
									}
									MouseArea {
										id: swap
										anchors.fill: parent
										hoverEnabled: true
										cursorShape: Qt.PointingHandCursor
										onClicked: {
											root.userAt = (root.userAt + parent.modelData + root.users.length) % root.users.length;
											field.text = "";
											root.message = "";
											root.wrong = false;
											field.forceActiveFocus();
										}
									}
								}
							}
						}
						Text {
							anchors.horizontalCenter: parent.horizontalCenter
							text: root.user?.full ?? ""
							color: root.ink
							font {
								pixelSize: 20 * win.u
								weight: Font.DemiBold
							}
						}

						// the password
						Rectangle {
							width: parent.width
							height: 44 * win.u
							radius: height / 2
							color: Qt.rgba(1, 1, 1, 0.1)
							border {
								width: 1
								color: root.wrong ? root.bad : field.activeFocus ? Qt.alpha(root.accent, 0.95) : Qt.rgba(1, 1, 1, 0.2)
							}
							TextInput {
								id: field
								anchors {
									left: parent.left
									leftMargin: 18 * win.u
									right: go.left
									rightMargin: 8 * win.u
									verticalCenter: parent.verticalCenter
								}
								echoMode: TextInput.Password
								passwordCharacter: "•"
								color: root.ink
								font.pixelSize: 16 * win.u
								enabled: !root.busy && !root.launching
								focus: true
								clip: true
								Component.onCompleted: forceActiveFocus()
								onTextChanged: if (text !== "")
									root.wrong = false
								Keys.onReturnPressed: {
									const p = text;
									text = "";
									root.login(p);
								}
								Keys.onEnterPressed: {
									const p = text;
									text = "";
									root.login(p);
								}
								Keys.onEscapePressed: {
									text = "";
									root.message = "";
									root.wrong = false;
								}
								Text {
									visible: field.text === ""
									anchors.verticalCenter: parent.verticalCenter
									text: root.hint
									color: root.dim
									font: field.font
								}
							}
							Rectangle { // log in
								id: go
								anchors {
									right: parent.right
									rightMargin: 6 * win.u
									verticalCenter: parent.verticalCenter
								}
								width: 32 * win.u
								height: width
								radius: width / 2
								color: Qt.alpha(root.accent, peek.containsMouse ? 0.9 : 0.6)
								visible: field.text !== ""
								Text {
									anchors.centerIn: parent
									text: "→"
									color: root.ink
									font.pixelSize: 16 * win.u
								}
								MouseArea {
									id: peek
									anchors.fill: parent
									hoverEnabled: true
									cursorShape: Qt.PointingHandCursor
									onClicked: {
										const p = field.text;
										field.text = "";
										root.login(p);
									}
								}
							}
						}
						Text {
							width: parent.width
							horizontalAlignment: Text.AlignHCenter
							wrapMode: Text.Wrap
							visible: text !== ""
							text: root.message
							color: root.wrong ? root.bad : root.dim
							font.pixelSize: 13 * win.u
						}
					}
				}

				// the session, picked from a little list
				Rectangle {
					id: pick
					anchors {
						horizontalCenter: parent.horizontalCenter
						top: card.bottom
						topMargin: 18 * win.u
					}
					width: pickRow.width + 28 * win.u
					height: 34 * win.u
					radius: height / 2
					color: Qt.rgba(1, 1, 1, pickHit.containsMouse || list.visible ? 0.14 : 0.07)
					Row {
						id: pickRow
						anchors.centerIn: parent
						spacing: 8 * win.u
						Text {
							text: root.session?.name ?? "…"
							color: root.ink
							font.pixelSize: 13 * win.u
						}
						Text {
							text: list.visible ? "▴" : "▾"
							color: root.dim
							font.pixelSize: 13 * win.u
						}
					}
					MouseArea {
						id: pickHit
						anchors.fill: parent
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onClicked: list.visible = !list.visible
					}
				}
				Rectangle {
					id: list
					visible: false
					anchors {
						horizontalCenter: parent.horizontalCenter
						top: pick.bottom
						topMargin: 8 * win.u
					}
					width: 280 * win.u
					height: col.height + 12 * win.u
					radius: 18 * win.u
					color: Qt.rgba(0.08, 0.08, 0.1, 0.92)
					border {
						width: 1
						color: Qt.rgba(1, 1, 1, 0.14)
					}
					Column {
						id: col
						anchors {
							horizontalCenter: parent.horizontalCenter
							top: parent.top
							topMargin: 6 * win.u
						}
						width: parent.width - 12 * win.u
						Repeater {
							model: root.sessions
							Rectangle {
								required property var modelData
								required property int index
								width: col.width
								height: 34 * win.u
								radius: 12 * win.u
								color: Qt.rgba(1, 1, 1, index === root.sessionAt ? 0.14 : rowHit.containsMouse ? 0.08 : 0)
								Text {
									anchors {
										left: parent.left
										leftMargin: 12 * win.u
										verticalCenter: parent.verticalCenter
									}
									text: modelData.name
									color: root.ink
									font.pixelSize: 13 * win.u
								}
								MouseArea {
									id: rowHit
									anchors.fill: parent
									hoverEnabled: true
									cursorShape: Qt.PointingHandCursor
									onClicked: {
										root.sessionAt = index;
										list.visible = false;
										field.forceActiveFocus();
									}
								}
							}
						}
					}
				}

				// restart and turn off, bottom right: two clicks each
				Row {
					anchors {
						right: parent.right
						bottom: parent.bottom
						margins: 24 * win.u
					}
					spacing: 10 * win.u
					Repeater {
						model: [
							{
								what: "reboot",
								word: "Restart"
							},
							{
								what: "poweroff",
								word: "Turn off"
							}
						]
						Rectangle {
							id: btn
							required property var modelData
							property bool sure: false
							width: label.width + 28 * win.u
							height: 34 * win.u
							radius: height / 2
							color: sure ? Qt.alpha(root.bad, 0.5) : Qt.rgba(1, 1, 1, btnHit.containsMouse ? 0.16 : 0.07)
							Text {
								id: label
								anchors.centerIn: parent
								text: btn.sure ? btn.modelData.word + "?" : btn.modelData.word
								color: root.ink
								font.pixelSize: 13 * win.u
							}
							Timer {
								id: unsure
								interval: 4000
								onTriggered: btn.sure = false
							}
							MouseArea {
								id: btnHit
								anchors.fill: parent
								hoverEnabled: true
								cursorShape: Qt.PointingHandCursor
								onClicked: {
									if (btn.sure) {
										btn.sure = false;
										root.power(btn.modelData.what);
									} else {
										btn.sure = true;
										unsure.restart();
									}
								}
							}
						}
					}
				}
			}
		}
	}
}
