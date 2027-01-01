import Quickshell
import Quickshell.Io
import QtQuick

// Airlock's window (Airlock.qml): a link goes in, and a report comes out. scripts/airlock.py opens it
// in the mini OS and tells what happens, a line of json each time; this shows it as it comes.
// Everything in a report was written by someone you don't trust: it's always shown as plain text
// (Plain, below), never as markup, which could load pictures from the internet out here.
AppWindow {
	id: root
	title: "Airlock"
	barHeight: 58

	readonly property string script: Quickshell.shellPath("scripts/airlock.py")
	property string phase: "idle" // idle, ask (it may be a link that works once), busy, done, error
	property string link: ""      // the one being looked at
	property string problem: ""   // why it couldn't
	property var needs: null      // airlock.py check
	property var about: null      // airlock.py link: what the link says by itself
	property string stage: ""
	property var hosts: []
	property var coming: null     // a file on its way
	property string shot: ""
	property var result: null
	property bool allHosts: false
	readonly property bool usable: needs !== null && needs.problem === "" && needs.missing.length === 0
	readonly property color tone: !result ? Theme.slider : !result.came ? Theme.textDim : [Theme.good, Theme.warning, Theme.danger][result.level]

	function begin(): void {
		if (!usable || phase === "busy") return;
		problem = "";
		asking.command = ["python3", script, "link", field.text];
		asking.running = true;
	}
	function open(): void {
		phase = "busy"; stage = "start"; hosts = []; coming = null; shot = ""; result = null; problem = ""; allHosts = false;
		clock.since = Date.now();
		looking.command = ["python3", script, "look", link];
		looking.running = true;
	}
	function stop(): void { looking.running = false; phase = "idle"; }
	function heard(m: var): void {
		if (phase !== "busy") return;
		if (m.e === "stage") stage = m.stage;
		else if (m.e === "host") hosts = hosts.concat([{ host: m.host, ok: m.ok }]);
		else if (m.e === "shot") shot = m.path;
		else if (m.e === "coming") coming = m;
		else if (m.e === "result") { result = m; hosts = m.hosts; phase = "done"; }
		else if (m.e === "error") { problem = m.text; phase = "error"; }
	}
	function size(n: real): string {
		return n >= 1e9 ? (n / 1e9).toFixed(1) + " GB" : n >= 1e6 ? (n / 1e6).toFixed(1) + " MB" : n >= 1000 ? Math.round(n / 1000) + " KB" : n + " bytes";
	}

	Component.onCompleted: {
		field.text = Quickshell.env("AWL_AIRLOCK_LINK") || "";
		field.take();
	}
	Component.onDestruction: Quickshell.execDetached(["python3", script, "forget"])
	IpcHandler {
		target: "airlock"
		function show(): void {}
		function open(link: string): void { if (root.phase !== "busy") { root.phase = "idle"; root.problem = ""; field.text = link; field.take(); } }
	}
	Process {
		id: checking
		command: ["python3", root.script, "check"]
		running: true
		stdout: StdioCollector { onStreamFinished: { try { root.needs = JSON.parse(text); } catch (e) {} } }
	}
	Process {
		id: asking
		stdout: StdioCollector {
			onStreamFinished: {
				let m = null;
				try { m = JSON.parse(text); } catch (e) { return; }
				if (m.problem) { root.problem = m.problem; root.phase = "idle"; return; }
				root.about = m;
				root.link = m.url;
				if (m.once) root.phase = "ask";
				else root.open();
			}
		}
	}
	Process {
		id: looking
		stdout: SplitParser { onRead: line => { try { root.heard(JSON.parse(line)); } catch (e) {} } }
		onExited: if (root.phase === "busy") { root.problem = "Airlock stopped before it was done. Try again."; root.phase = "error"; }
	}
	Timer {
		id: clock
		property real since: 0
		property int secs: 0
		interval: 500
		repeat: true
		triggeredOnStart: true
		running: root.phase === "busy"
		onTriggered: secs = Math.round((Date.now() - since) / 1000)
	}

	// Words from a page or about one
	component Plain: Text {
		textFormat: Text.PlainText
		color: Theme.text
		wrapMode: Text.Wrap
		font.pixelSize: 14
	}
	component Card: Rectangle {
		radius: 18
		color: AppLook.surface
		border { width: 1; color: AppLook.line }
	}
	component Heading: Plain {
		width: parent ? parent.width : 0
		color: Theme.textDim
		font { pixelSize: 13; weight: Font.DemiBold }
	}
	component Dot: Rectangle { width: 10; height: 10; radius: 5 }

	Item {
		id: page
		width: Math.min(parent.width - 56, 1400)
		anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; bottom: parent.bottom; topMargin: 6; bottomMargin: 26 }

		// ---- the link
		Row {
			id: top
			width: parent.width
			spacing: 12
			Field {
				id: field
				width: parent.width - go.width - 12
				height: 48
				radius: 24
				icon: "globe"
				hint: "Paste a link you're not sure about"
				enabled: root.phase !== "busy"
				opacity: enabled ? 1 : 0.6
				onAccepted: root.begin()
			}
			PillButton {
				id: go
				height: 48
				width: 168
				strong: root.phase !== "busy"
				enabled: root.usable
				icon: root.phase === "busy" ? "" : "eye"
				text: root.phase === "busy" ? "Stop" : "Look inside"
				onClicked: root.phase === "busy" ? root.stop() : root.begin()
			}
		}
		Plain {
			id: under
			anchors { top: top.bottom; topMargin: 10 }
			width: parent.width
			leftPadding: 18
			font.pixelSize: 13
			color: root.problem && root.phase === "idle" ? Theme.danger : Theme.textDim
			text: root.problem && root.phase === "idle" ? root.problem
				: "There's no tunnel yet: the site sees your own internet address, as in any browser."
		}
		Item {
			id: room
			anchors { top: under.bottom; topMargin: 18; left: parent.left; right: parent.right; bottom: parent.bottom }

			// ---- something is missing
			Column {
				visible: root.needs !== null && !root.usable
				anchors.centerIn: parent
				width: Math.min(parent.width, 640)
				spacing: 16
				Plain { width: parent.width; text: root.needs && root.needs.problem ? "Airlock can't run here yet" : "Airlock needs a few programs first"; font { pixelSize: 20; weight: Font.Bold } }
				Plain { width: parent.width; visible: text !== ""; text: root.needs ? root.needs.problem : ""; color: Theme.textDim }
				InstallHint {
					visible: root.needs !== null && root.needs.problem === "" && root.needs.missing.length > 0
					about: "They run the mini OS. Nothing else has to be downloaded: it starts from the system you have."
					tone: Theme.textDim
					command: root.needs ? "sudo pacman -S --needed " + root.needs.missing.join(" ") : ""
					onCheckAgain: checking.running = true
				}
			}

			// ---- before anything
			Column {
				visible: root.usable && root.phase === "idle"
				anchors { centerIn: parent; verticalCenterOffset: -20 }
				width: Math.min(parent.width, 660)
				spacing: 22
				Plain { width: parent.width; horizontalAlignment: Text.AlignHCenter; text: "See what a link does before it touches your computer"; font { pixelSize: 21; weight: Font.Bold } }
				Repeater {
					model: [
						{ icon: "box", title: "It opens in a mini OS of its own", text: "It can't see your files, passwords, clipboard or home network." },
						{ icon: "eye", title: "You see what happened", text: "Where it really went, how the page looks, the files it gave, and what's wrong with it." },
						{ icon: "trash", title: "Then it's wiped", text: "The page, its files and the mini OS are gone. Nothing is kept." }
					]
					Row {
						required property var modelData
						spacing: 18
						Rectangle {
							width: 46; height: 46; radius: 23
							color: Qt.alpha(Theme.slider, 0.18)
							Icon { anchors.centerIn: parent; name: modelData.icon; size: 21; color: Theme.slider }
						}
						Column {
							anchors.verticalCenter: parent.verticalCenter
							width: 590
							spacing: 3
							Plain { width: parent.width; text: modelData.title; font { pixelSize: 15; weight: Font.DemiBold } }
							Plain { width: parent.width; text: modelData.text; color: Theme.textDim }
						}
					}
				}
			}

			// ---- a link that may work only once
			Card {
				visible: root.phase === "ask"
				anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 50 }
				width: Math.min(parent.width, 620)
				height: once.height + 48
				Column {
					id: once
					x: 26; y: 24
					width: parent.width - 52
					spacing: 14
					Plain { width: parent.width; text: "This link may work only once"; font { pixelSize: 18; weight: Font.Bold } }
					Plain { width: parent.width; color: Theme.textDim; text: "It looks personal, like a password reset, a sign-in or an invitation. Opening it here can use it up, and the site will know it was opened." }
					Plain { width: parent.width; text: root.about ? "It goes to " + root.about.host : ""; font.weight: Font.DemiBold }
					Row {
						anchors.right: parent.right
						spacing: 10
						PillButton { text: "Open it anyway"; onClicked: root.open() }
						PillButton { text: "Don't open it"; strong: true; onClicked: root.phase = "idle" }
					}
				}
			}

			// ---- it went wrong
			Column {
				visible: root.phase === "error"
				anchors { centerIn: parent; verticalCenterOffset: -30 }
				width: Math.min(parent.width, 560)
				spacing: 14
				Plain { width: parent.width; horizontalAlignment: Text.AlignHCenter; text: "That didn't work"; font { pixelSize: 20; weight: Font.Bold } }
				Plain { width: parent.width; horizontalAlignment: Text.AlignHCenter; color: Theme.textDim; text: root.problem }
				PillButton { anchors.horizontalCenter: parent.horizontalCenter; text: "Try again"; icon: "restart"; onClicked: root.open() }
			}

			// ---- the page on the left, what came of it on the right
			Item {
				visible: root.phase === "busy" || root.phase === "done"
				anchors.fill: parent

				Card {
					id: look
					width: Math.round((parent.width - 20) * 0.56)
					height: Math.min(parent.height, picture.height + 58)
					clip: true
					Row { // the address it's at, as a browser shows it
						id: where
						x: 18
						height: 46
						spacing: 10
						Icon { anchors.verticalCenter: parent.verticalCenter; name: "globe"; size: 15; color: Theme.textDim }
						Plain {
							anchors.verticalCenter: parent.verticalCenter
							width: look.width - 62
							wrapMode: Text.NoWrap
							elide: Text.ElideRight
							font.pixelSize: 13
							color: Theme.textDim
							text: root.result ? root.result.url : root.link
						}
					}
					Item {
						id: picture
						y: 46
						x: 12
						width: parent.width - 24
						height: width * 800 / 1280
						Rectangle { anchors.fill: parent; radius: 10; color: Qt.alpha(Theme.text, 0.05) }
						Image {
							id: seen
							anchors.fill: parent
							source: root.shot ? "file://" + root.shot : ""
							visible: status === Image.Ready || root.shot !== ""
							retainWhileLoading: true
							asynchronous: true
							smooth: true
							mipmap: true
						}
						Plain {
							visible: root.shot === ""
							anchors.centerIn: parent
							color: Theme.textDim
							text: root.stage === "start" ? "Starting the mini OS…" : "Opening the link…"
						}
						Rectangle { // only a picture: nothing in it can be clicked
							visible: root.shot !== ""
							anchors { right: parent.right; bottom: parent.bottom; margins: 10 }
							width: only.width + 20; height: 26; radius: 13
							color: "#c016141f"
							Text { id: only; anchors.centerIn: parent; text: root.phase === "busy" ? "Live picture" : "Picture only"; color: "#f4f2fa"; font.pixelSize: 12 }
						}
					}
				}

				Flickable {
					id: side
					anchors { left: look.right; leftMargin: 20; right: parent.right; top: parent.top; bottom: parent.bottom }
					contentHeight: report.height
					clip: true
					boundsBehavior: Flickable.StopAtBounds
					Column {
						id: report
						width: side.width
						spacing: 14

						// the verdict, or how far it is
						Rectangle {
							width: parent.width
							height: verdict.height + 36
							radius: 18
							color: Qt.alpha(root.tone, 0.13)
							border { width: 1; color: Qt.alpha(root.tone, 0.4) }
							Column {
								id: verdict
								x: 20; y: 18
								width: parent.width - 40
								spacing: 6
								Plain {
									width: parent.width
									font { pixelSize: 20; weight: Font.Bold }
									color: root.phase === "busy" ? Theme.text : root.tone
									text: root.phase === "busy" ? (root.coming ? "A file is coming" : root.stage === "start" ? "Starting the mini OS" : "Watching what it does")
										: !root.result ? "" : !root.result.came && !root.result.late ? "It didn't open" : ["Nothing bad seen", "Be careful", "Don't trust this"][root.result.level]
								}
								Plain {
									width: parent.width
									color: Theme.textDim
									text: {
										if (root.phase === "busy") {
											const c = root.coming;
											return (c ? c.name + " · " + root.size(c.got) + (c.of > 0 ? " of " + root.size(c.of) : "") + " · " : "") + clock.secs + " s";
										}
										const r = root.result;
										if (!r) return "";
										if (!r.came && !r.late) return "The site didn't answer, or its address is wrong. Some sites only answer in their own country.";
										return r.level === 0 ? "That isn't a promise: some bad pages behave when they notice they're being watched."
											: r.level === 1 ? "Nothing here proves it's bad, but have a look at these first." : "There are clear signs that this isn't honest.";
									}
								}
							}
						}

						// what stood out
						Column {
							visible: root.result !== null && root.result.notes.length > 0
							width: parent.width
							spacing: 12
							Repeater {
								model: root.result ? root.result.notes : []
								Row {
									id: one
									required property var modelData
									width: report.width
									spacing: 14
									leftPadding: 6
									Dot { y: 5; color: [Theme.textDim, Theme.warning, Theme.danger][one.modelData.level] }
									Column {
										width: one.width - 40
										spacing: 2
										Plain { width: parent.width; text: one.modelData.title; font { pixelSize: 14; weight: Font.DemiBold } }
										Plain { visible: text !== ""; width: parent.width; text: one.modelData.text; color: Theme.textDim; font.pixelSize: 13 }
									}
								}
							}
						}

						// the files it gave
						Card {
							visible: root.result !== null && root.result.files.length > 0
							width: parent.width
							height: files.height + 32
							Column {
								id: files
								x: 18; y: 16
								width: parent.width - 36
								spacing: 12
								Heading { text: "Files it gave" }
								Repeater {
									model: root.result ? root.result.files : []
									Row {
										id: got
										required property var modelData
										width: files.width
										spacing: 12
										Icon { y: 3; name: "file"; size: 18; color: got.modelData.runs ? Theme.warning : Theme.textDim }
										Column {
											width: got.width - 30
											spacing: 2
											Plain { width: parent.width; text: got.modelData.name; wrapMode: Text.WrapAnywhere; font.weight: Font.DemiBold }
											Plain { width: parent.width; text: got.modelData.kind + " · " + root.size(got.modelData.size); color: Theme.textDim; font.pixelSize: 13 }
											Plain { visible: got.modelData.sha256 !== ""; width: parent.width; wrapMode: Text.NoWrap; elide: Text.ElideMiddle; text: "SHA-256 " + got.modelData.sha256; color: Theme.textDim; font { pixelSize: 11; family: AppLook.mono } }
										}
									}
								}
								Plain { width: parent.width; text: "They were wiped with the mini OS. None of them is on your computer."; color: Theme.textDim; font.pixelSize: 12 }
							}
						}

						// the way it took
						Card {
							visible: root.result !== null && root.result.hops.length > 1
							width: parent.width
							height: way.height + 32
							Column {
								id: way
								x: 18; y: 16
								width: parent.width - 36
								spacing: 8
								Heading { text: "Where it went" }
								Repeater {
									model: root.result ? root.result.hops : []
									Row {
										id: step
										required property string modelData
										required property int index
										width: way.width
										spacing: 10
										Plain { width: 18; text: step.index + 1; color: Theme.textDim; font.pixelSize: 13 }
										Plain { width: step.width - 28; text: step.modelData; wrapMode: Text.WrapAnywhere; maximumLineCount: 3; elide: Text.ElideRight; font.pixelSize: 13 }
									}
								}
							}
						}

						// who it talked to
						Card {
							visible: root.hosts.length > 0
							width: parent.width
							height: who.height + 32
							Column {
								id: who
								x: 18; y: 16
								width: parent.width - 36
								spacing: 7
								Heading { text: root.hosts.length === 1 ? "It talked to 1 server" : "It talked to " + root.hosts.length + " servers" }
								Repeater {
									model: root.allHosts ? root.hosts : root.hosts.slice(0, 6)
									Plain {
										required property var modelData
										width: who.width
										wrapMode: Text.NoWrap
										elide: Text.ElideMiddle
										font.pixelSize: 13
										color: modelData.ok ? Theme.text : Theme.textDim
										text: modelData.host + (modelData.ok ? "" : " · didn't answer")
									}
								}
								Plain {
									visible: root.hosts.length > 6
									color: Theme.slider
									font.pixelSize: 13
									text: root.allHosts ? "Show fewer" : "Show all"
									MouseArea { anchors { fill: parent; margins: -5 } cursorShape: Qt.PointingHandCursor; onClicked: root.allHosts = !root.allHosts }
								}
							}
						}

						Flow {
							visible: root.phase === "done"
							width: parent.width
							spacing: 10
							PillButton { height: 38; icon: "restart"; text: "Look again"; onClicked: root.open() }
							PillButton {
								height: 38
								icon: "open"
								visible: root.result !== null && root.result.came && root.result.level < 2
								text: "Open in my browser"
								onClicked: Quickshell.execDetached(["xdg-open", root.link])
							}
						}
						Item { width: 1; height: 4 }
					}
				}
			}
		}
	}
}
