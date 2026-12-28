import Quickshell
import Quickshell.Widgets
import QtQuick
import QtQuick.Effects

// The start menu grown into quick search (Search.qml does the work). Only for looking:
// the overview can't be answered, a page opens in the real browser, a picture can be saved or copied.
FocusScope {
	id: root
	property bool shown: false
	signal closed
	readonly property var s: Search
	property var preview: null   // the picture shown big, or null
	property bool longOverview: false

	onShownChanged: if (shown) { preview = null; Qt.callLater(() => { field.forceActiveFocus(); field.selectAll(); }); }
	Connections {
		target: root.s
		function onQueryChanged() { if (field.text !== root.s.query) field.text = root.s.query; root.longOverview = false; root.preview = null; pane.contentY = 0; }
	}
	Keys.onEscapePressed: { if (root.preview) root.preview = null; else root.closed(); }

	component Round: Rectangle {
		id: round
		property alias icon: drawn.name
		property alias iconSize: drawn.size
		property color tone: Theme.text
		property real rest: 0
		signal clicked
		width: 32; height: 32; radius: width / 2
		color: Qt.alpha(tone, hit.pressed ? 0.24 : hit.containsMouse ? 0.14 : rest)
		Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
		Icon { id: drawn; anchors.centerIn: parent; size: 17; color: round.tone }
		MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: round.clicked() }
	}
	// A grey bar that breathes while something loads
	component Shimmer: Rectangle {
		radius: height / 2
		color: Qt.alpha(Theme.text, 0.1)
		SequentialAnimation on opacity {
			running: visible
			loops: Animation.Infinite
			NumberAnimation { from: 0.45; to: 1; duration: 700; easing.type: Easing.InOutSine }
			NumberAnimation { from: 1; to: 0.45; duration: 700; easing.type: Easing.InOutSine }
		}
	}
	component Heading: Text {
		color: Theme.textDim
		font { pixelSize: 11; weight: Font.DemiBold; letterSpacing: 0.8 }
	}

	// ---------------------------------------------------------------- top: back, the search bar, close
	Item {
		id: top
		anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16; topMargin: 14 }
		height: 44
		Round { id: back; anchors.verticalCenter: parent.verticalCenter; icon: "left"; onClicked: Ui.menuPage = "" }
		Rectangle {
			id: bar
			anchors { left: back.right; leftMargin: 10; right: shut.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
			height: 44
			radius: height / 2
			color: Qt.alpha(Theme.text, 0.09)
			border { width: 1; color: Qt.alpha(field.activeFocus ? Theme.slider : Theme.text, field.activeFocus ? 0.7 : 0.2) }
			Icon { id: glass; anchors { left: parent.left; leftMargin: 16; verticalCenter: parent.verticalCenter } name: "search"; size: 18; color: Theme.textDim }
			TextInput {
				id: field
				anchors { left: glass.right; leftMargin: 12; right: wipe.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
				color: Theme.text
				selectionColor: Qt.alpha(Theme.slider, 0.6)
				font.pixelSize: 15
				clip: true
				selectByMouse: true
				Keys.onReturnPressed: root.s.find(text)
				Keys.onEnterPressed: root.s.find(text)
				Keys.onEscapePressed: e => e.accepted = false
				Text { visible: field.text === ""; text: "Look something up"; color: Theme.textDim; font: field.font }
			}
			Round {
				id: wipe
				anchors { right: go.left; rightMargin: 2; verticalCenter: parent.verticalCenter }
				visible: field.text !== ""
				width: visible ? 32 : 0
				icon: "close"; iconSize: 14
				onClicked: { field.clear(); field.forceActiveFocus(); }
			}
			Rectangle { // search
				id: go
				anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
				width: 32; height: 32; radius: 16
				color: Qt.lighter(Theme.slider, goHit.pressed ? 0.9 : goHit.containsMouse ? 1.1 : 1)
				opacity: field.text.trim() ? 1 : 0.4
				Icon { anchors.centerIn: parent; name: "right"; size: 16; color: Theme.ink; stroke: 2.2 }
				MouseArea { id: goHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.s.find(field.text) }
			}
		}
		Round { id: shut; anchors { right: parent.right; verticalCenter: parent.verticalCenter } icon: "close"; onClicked: root.closed() }
	}

	Item {
		id: body
		anchors { left: parent.left; right: parent.right; top: top.bottom; bottom: parent.bottom; margins: 18; topMargin: 16 }

		// ============================================================ before searching
		Column {
			visible: root.s.query === ""
			anchors.centerIn: parent
			width: Math.min(parent.width, 520)
			spacing: 12
			Icon { anchors.horizontalCenter: parent.horizontalCenter; name: "globe"; size: 46; color: Theme.slider }
			Text {
				anchors.horizontalCenter: parent.horizontalCenter
				text: "Look something up"
				color: Theme.text
				font { pixelSize: 19; weight: Font.DemiBold }
			}
			Text {
				width: parent.width
				horizontalAlignment: Text.AlignHCenter
				wrapMode: Text.WordWrap
				text: "Google's AI overview, the top pages and pictures, without opening a browser. Pages open in your browser; pictures can be saved or copied."
				color: Theme.textDim
				font.pixelSize: 13
			}
			Item { width: 1; height: 10; visible: root.s.recent.length > 0 }
			Item {
				visible: root.s.recent.length > 0
				width: parent.width
				height: 18
				Heading { anchors.verticalCenter: parent.verticalCenter; text: "RECENT" }
				Text {
					anchors { right: parent.right; verticalCenter: parent.verticalCenter }
					text: "Clear"
					color: forgetHit.containsMouse ? Theme.text : Theme.textDim
					font.pixelSize: 12
					MouseArea { id: forgetHit; anchors { fill: parent; margins: -6 } hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.s.forget() }
				}
			}
			Flow {
				width: parent.width
				spacing: 8
				Repeater {
					model: root.s.recent
					Rectangle {
						required property string modelData
						width: Math.min(recentText.implicitWidth + 50, 260)
						height: 34
						radius: 17
						color: Qt.alpha(Theme.text, recentHit.pressed ? 0.2 : recentHit.containsMouse ? 0.13 : 0.07)
						Icon { id: recentIcon; anchors { left: parent.left; leftMargin: 12; verticalCenter: parent.verticalCenter } name: "history"; size: 14; color: Theme.textDim }
						Text {
							id: recentText
							anchors { left: recentIcon.right; leftMargin: 8; right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
							text: parent.modelData
							elide: Text.ElideRight
							color: Theme.text
							font.pixelSize: 13
						}
						MouseArea { id: recentHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.s.find(parent.modelData) }
					}
				}
			}
		}

		// ============================================================ the answers: overview and pages on the left, pictures on the right
		Flickable {
			id: pane
			visible: root.s.query !== ""
			anchors { left: parent.left; top: parent.top; bottom: parent.bottom; right: pictures.left; rightMargin: 18 }
			contentHeight: answers.height + 8
			clip: true
			boundsBehavior: Flickable.StopAtBounds

			Column {
				id: answers
				width: pane.width - 10
				spacing: 14

				// ---- the AI overview
				Rectangle {
					id: card
					width: parent.width
					readonly property bool loading: root.s.overview === "" && !root.s.overviewDone
					readonly property bool none: root.s.overview === "" && root.s.overviewDone
					readonly property bool tall: words.implicitHeight > 260
					height: none ? 46 : cardTop.height + 14 + (loading ? 90 : Math.min(words.implicitHeight, tall && !root.longOverview ? 220 : 100000))
						+ (tall ? 40 : 6) + (cited.visible ? cited.height + 12 : 0) + 14
					Behavior on height { enabled: !card.loading; NumberAnimation { duration: Theme.ms(220); easing.type: Easing.OutCubic } }
					radius: 20
					color: Qt.alpha(Theme.slider, 0.12)
					border { width: 1; color: Qt.alpha(Theme.slider, 0.25) }
					clip: true

					Item {
						id: cardTop
						x: 16; y: 12
						width: parent.width - 32
						height: 22
						Icon { id: sparkle; anchors.verticalCenter: parent.verticalCenter; name: "spark"; size: 16; color: Theme.slider; fill: Theme.slider }
						Text {
							anchors { left: sparkle.right; leftMargin: 8; verticalCenter: parent.verticalCenter }
							text: card.none ? (root.s.busy ? "AI Overview" : "No AI overview for this search") : "AI Overview"
							color: card.none ? Theme.textDim : Theme.text
							font { pixelSize: 13; weight: Font.DemiBold }
						}
						Round {
							anchors { right: parent.right; verticalCenter: parent.verticalCenter }
							width: 28; height: 28
							visible: root.s.overview !== ""
							icon: "copy"; iconSize: 15
							onClicked: root.s.copyText(root.s.plain(root.s.overview), "Overview")
						}
					}
					Column {
						visible: card.loading
						x: 16; y: cardTop.y + cardTop.height + 14
						width: parent.width - 32
						spacing: 12
						Shimmer { width: parent.width; height: 12 }
						Shimmer { width: parent.width * 0.92; height: 12 }
						Shimmer { width: parent.width * 0.75; height: 12 }
						Shimmer { width: parent.width * 0.5; height: 12 }
					}
					TextEdit {
						id: words
						visible: !card.loading && !card.none
						x: 16; y: cardTop.y + cardTop.height + 10
						width: parent.width - 32
						height: card.tall && !root.longOverview ? 220 : implicitHeight
						clip: true
						readOnly: true
						selectByMouse: true
						textFormat: TextEdit.MarkdownText
						text: root.s.overview
						wrapMode: TextEdit.Wrap
						color: Theme.text
						selectionColor: Qt.alpha(Theme.slider, 0.6)
						font.pixelSize: 14
						// Fades out where it is cut off
						layer.enabled: card.tall && !root.longOverview
						layer.effect: MultiEffect {
							maskEnabled: true
							maskSource: fade
							maskThresholdMin: 0.0
							maskSpreadAtMin: 1.0
						}
					}
					Item { // the mask: solid, then fading towards the bottom
						id: fade
						width: words.width
						height: words.height
						visible: false
						layer.enabled: true
						Rectangle {
							anchors.fill: parent
							gradient: Gradient {
								GradientStop { position: 0; color: "white" }
								GradientStop { position: 0.72; color: "white" }
								GradientStop { position: 1; color: "transparent" }
							}
						}
					}
					Rectangle {
						visible: card.tall && !card.loading
						anchors { horizontalCenter: parent.horizontalCenter; top: words.bottom; topMargin: 8 }
						width: moreText.implicitWidth + 40
						height: 28
						radius: 14
						color: Qt.alpha(Theme.text, moreHit.pressed ? 0.2 : moreHit.containsMouse ? 0.14 : 0.08)
						Row {
							anchors.centerIn: parent
							spacing: 6
							Text { id: moreText; text: root.longOverview ? "Show less" : "Show more"; color: Theme.text; font { pixelSize: 12; weight: Font.DemiBold } }
							Icon { name: root.longOverview ? "up" : "down"; size: 13; anchors.verticalCenter: parent.verticalCenter }
						}
						MouseArea { id: moreHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.longOverview = !root.longOverview }
					}
					Flow { // where the overview got it from
						id: cited
						visible: root.s.sources.length > 0 && !card.loading
						x: 16
						anchors { bottom: parent.bottom; bottomMargin: 14 }
						width: parent.width - 32
						spacing: 6
						Repeater {
							model: root.s.sources
							Rectangle {
								required property var modelData
								width: Math.min(srcText.implicitWidth + 36, 240)
								height: 26
								radius: 13
								color: Qt.alpha(Theme.text, srcHit.pressed ? 0.2 : srcHit.containsMouse ? 0.14 : 0.07)
								Icon { id: srcIcon; anchors { left: parent.left; leftMargin: 9; verticalCenter: parent.verticalCenter } name: "link"; size: 12; color: Theme.textDim }
								Text {
									id: srcText
									anchors { left: srcIcon.right; leftMargin: 5; right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
									text: parent.modelData.title
									elide: Text.ElideRight
									color: Theme.text
									font.pixelSize: 11
								}
								MouseArea { id: srcHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.s.open(parent.modelData.url) }
							}
						}
					}
				}

				// ---- the top pages
				Item {
					width: parent.width
					height: 16
					Heading { text: root.s.fromDuck ? "TOP PAGES  ·  FROM DUCKDUCKGO" : "TOP PAGES" }
				}
				Repeater { // while they load
					model: root.s.results.length === 0 && root.s.busy ? 3 : 0
					Item {
						width: answers.width
						height: 70
						Shimmer { x: 12; y: 10; width: 22; height: 22; radius: 7 }
						Shimmer { x: 46; y: 10; width: parent.width * 0.3; height: 10 }
						Shimmer { x: 46; y: 28; width: parent.width * 0.7; height: 13 }
						Shimmer { x: 46; y: 50; width: parent.width * 0.55; height: 10 }
					}
				}
				Text {
					visible: root.s.results.length === 0 && !root.s.busy
					width: parent.width
					wrapMode: Text.WordWrap
					text: root.s.problem || "No pages found."
					color: Theme.textDim
					font.pixelSize: 13
				}
				Repeater {
					model: root.s.results
					Rectangle {
						id: page
						required property var modelData
						width: answers.width
						height: pageText.height + 22
						radius: 16
						color: Qt.alpha(Theme.text, pageHit.pressed ? 0.12 : pageHit.containsMouse ? 0.07 : 0)
						Behavior on color { ColorAnimation { duration: Theme.ms(100) } }
						Rectangle {
							id: favicon
							x: 12; y: 12
							width: 26; height: 26; radius: 8
							color: Qt.alpha(Theme.text, 0.1)
							Image {
								id: faviconImage
								anchors.centerIn: parent
								width: 16; height: 16
								source: page.modelData.host ? "https://www.google.com/s2/favicons?sz=32&domain=" + page.modelData.host : ""
								sourceSize { width: 32; height: 32 }
								asynchronous: true
								smooth: true
							}
							Icon { anchors.centerIn: parent; visible: faviconImage.status !== Image.Ready; name: "globe"; size: 14; color: Theme.textDim }
						}
						Column {
							id: pageText
							anchors { left: favicon.right; leftMargin: 12; right: parent.right; rightMargin: 40; top: parent.top; topMargin: 10 }
							spacing: 3
							Text {
								width: parent.width
								text: [page.modelData.site, page.modelData.where].filter(x => x).join("  ·  ")
								textFormat: Text.PlainText
								elide: Text.ElideRight
								color: Theme.textDim
								font.pixelSize: 11
							}
							Text {
								width: parent.width
								text: page.modelData.title
								textFormat: Text.PlainText
								elide: Text.ElideRight
								color: pageHit.containsMouse ? Qt.lighter(Theme.slider, Theme.light ? 0.6 : 1.25) : Theme.text
								font { pixelSize: 15; weight: Font.DemiBold; underline: pageHit.containsMouse }
							}
							Text {
								width: parent.width
								visible: text !== ""
								text: page.modelData.snippet ?? ""
								textFormat: Text.PlainText
								wrapMode: Text.WordWrap
								maximumLineCount: 2
								elide: Text.ElideRight
								color: Theme.textDim
								font.pixelSize: 12
							}
						}
						Icon {
							anchors { right: parent.right; rightMargin: 14; top: parent.top; topMargin: 14 }
							name: "open"; size: 16; color: Theme.textDim
							opacity: pageHit.containsMouse ? 1 : 0
							Behavior on opacity { NumberAnimation { duration: Theme.ms(120) } }
						}
						MouseArea { id: pageHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.s.open(page.modelData.url) }
					}
				}
				PillButton {
					visible: !root.s.busy
					anchors.horizontalCenter: parent.horizontalCenter
					height: 34
					text: "Search Google in your browser"
					icon: "open"
					onClicked: root.s.openGoogle()
				}
			}
		}
		Rectangle { // scroll position
			visible: pane.visible && pane.visibleArea.heightRatio < 1
			x: pane.x + pane.width - 3
			y: pane.y + pane.visibleArea.yPosition * pane.height
			width: 3
			height: pane.visibleArea.heightRatio * pane.height
			radius: 1.5
			color: Qt.alpha(Theme.text, 0.25)
		}

		// ---- pictures
		Item {
			id: pictures
			visible: root.s.query !== ""
			anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
			width: Math.round(Math.min(330, body.width * 0.36))
			Heading { id: picHead; text: "PICTURES" }
			GridView {
				id: grid
				anchors { left: parent.left; right: parent.right; top: picHead.bottom; topMargin: 10; bottom: parent.bottom }
				cellWidth: width / 2
				cellHeight: Math.round(cellWidth * 0.78)
				clip: true
				boundsBehavior: Flickable.StopAtBounds
				model: root.s.images.length ? root.s.images : root.s.imagesDone ? [] : 6
				delegate: Item {
					id: tile
					required property var modelData
					required property int index
					readonly property bool real: typeof modelData === "object"
					property bool thumbFailed: false
					readonly property string busyWith: real ? (root.s.saving[modelData.url] ?? "") : ""
					width: grid.cellWidth
					height: grid.cellHeight
					Shimmer { anchors { fill: parent; margins: 4 } radius: 12; visible: !tile.real || shot.status !== Image.Ready }
					ClippingRectangle {
						anchors { fill: parent; margins: 4 }
						radius: 12
						color: "transparent"
						visible: tile.real
						Image {
							id: shot
							anchors.fill: parent
							source: !tile.real ? "" : tile.thumbFailed ? tile.modelData.url : tile.modelData.thumb
							sourceSize.width: 400
							onStatusChanged: if (status === Image.Error && !tile.thumbFailed) tile.thumbFailed = true
							fillMode: Image.PreserveAspectCrop
							asynchronous: true
							opacity: status === Image.Ready ? 1 : 0
							Behavior on opacity { NumberAnimation { duration: Theme.ms(200) } }
						}
						Rectangle { // darker at the bottom, under the buttons
							anchors.fill: parent
							opacity: tileHit.containsMouse || tile.busyWith ? 1 : 0
							Behavior on opacity { NumberAnimation { duration: Theme.ms(120) } }
							gradient: Gradient {
								GradientStop { position: 0.45; color: "transparent" }
								GradientStop { position: 1; color: Qt.alpha("#000000", 0.65) }
							}
						}
					}
					MouseArea {
						id: tileHit
						anchors.fill: parent
						enabled: tile.real
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onClicked: root.preview = tile.index
						Row { // inside, so pointing at them still counts as over the picture
							anchors { right: parent.right; bottom: parent.bottom; margins: 10 }
							spacing: 4
							visible: tile.real && (tileHit.containsMouse || tile.busyWith !== "")
							Round {
								width: 28; height: 28; rest: 0.25; tone: "#ffffff"
								icon: tile.busyWith === "save" ? "dots" : "download"; iconSize: 14
								onClicked: root.s.picture(tile.modelData, "save")
							}
							Round {
								width: 28; height: 28; rest: 0.25; tone: "#ffffff"
								icon: tile.busyWith === "copy" ? "dots" : "copy"; iconSize: 14
								onClicked: root.s.picture(tile.modelData, "copy")
							}
						}
					}
				}
			}
			Text {
				anchors.centerIn: grid
				visible: root.s.imagesDone && root.s.images.length === 0
				text: "No pictures found"
				color: Theme.textDim
				font.pixelSize: 13
			}
		}
	}

	// ---------------------------------------------------------------- a picture, big
	Rectangle {
		id: big
		anchors.fill: parent
		radius: Theme.rounding
		color: Qt.alpha(Theme.deep, 0.97)
		readonly property var img: root.preview !== null ? root.s.images[root.preview] ?? null : null
		opacity: img ? 1 : 0
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(180) } }
		MouseArea { anchors.fill: parent; onClicked: root.preview = null; onWheel: w => w.accepted = true }

		Image { // the small one, until the big one has loaded
			anchors { fill: full }
			source: big.img?.thumb ?? ""
			fillMode: Image.PreserveAspectFit
			visible: full.status !== Image.Ready
			asynchronous: true
		}
		Image {
			id: full
			anchors { left: parent.left; right: parent.right; top: parent.top; bottom: bigBar.top; margins: 24; bottomMargin: 14 }
			source: big.img?.url ?? ""
			fillMode: Image.PreserveAspectFit
			asynchronous: true
			sourceSize { width: 1600; height: 1600 }
			MouseArea { // clicking the picture itself doesn't close it
				x: (parent.width - parent.paintedWidth) / 2; y: (parent.height - parent.paintedHeight) / 2
				width: parent.paintedWidth; height: parent.paintedHeight
			}
		}
		Round {
			anchors { left: parent.left; leftMargin: 14; verticalCenter: full.verticalCenter }
			visible: (root.preview ?? 0) > 0
			width: 40; height: 40; rest: 0.1
			icon: "left"
			onClicked: root.preview = root.preview - 1
		}
		Round {
			anchors { right: parent.right; rightMargin: 14; verticalCenter: full.verticalCenter }
			visible: root.preview !== null && root.preview < root.s.images.length - 1
			width: 40; height: 40; rest: 0.1
			icon: "right"
			onClicked: root.preview = root.preview + 1
		}
		Round {
			anchors { right: parent.right; top: parent.top; margins: 14 }
			icon: "close"; rest: 0.1
			onClicked: root.preview = null
		}
		Item {
			id: bigBar
			anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 20 }
			height: 40
			Column {
				anchors { left: parent.left; right: bigButtons.left; rightMargin: 16; verticalCenter: parent.verticalCenter }
				spacing: 2
				Text { width: parent.width; text: big.img?.title ?? ""; textFormat: Text.PlainText; elide: Text.ElideRight; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
				Text {
					width: parent.width
					text: { try { return new URL(big.img?.page || big.img?.url).hostname.replace(/^www\./, ""); } catch (e) { return ""; } }
					elide: Text.ElideRight
					color: Theme.textDim
					font.pixelSize: 12
				}
			}
			Row {
				id: bigButtons
				anchors { right: parent.right; verticalCenter: parent.verticalCenter }
				spacing: 8
				PillButton { height: 36; visible: !!big.img?.page; text: "Open page"; icon: "open"; onClicked: root.s.open(big.img.page) }
				PillButton { height: 36; text: root.s.saving[big.img?.url ?? ""] === "copy" ? "Copying…" : "Copy"; icon: "copy"; onClicked: root.s.picture(big.img, "copy") }
				PillButton { height: 36; strong: true; text: root.s.saving[big.img?.url ?? ""] === "save" ? "Saving…" : "Download"; icon: "download"; onClicked: root.s.picture(big.img, "save") }
			}
		}
		Keys.onLeftPressed: if (root.preview > 0) root.preview--
		Keys.onRightPressed: if (root.preview < root.s.images.length - 1) root.preview++
		onImgChanged: if (img) forceActiveFocus(); else if (root.shown) field.forceActiveFocus()
		Keys.onEscapePressed: root.preview = null
	}

	// What just happened (saved, copied)
	Rectangle {
		anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 18 }
		width: noteRow.width + 32
		height: 36
		radius: 18
		color: Theme.deep
		border { width: 1; color: Qt.alpha(Theme.text, 0.15) }
		opacity: root.s.note ? 1 : 0
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(160) } }
		Row {
			id: noteRow
			anchors.centerIn: parent
			spacing: 12
			Text { anchors.verticalCenter: parent.verticalCenter; text: root.s.note; color: Theme.text; font.pixelSize: 13 }
			Text {
				anchors.verticalCenter: parent.verticalCenter
				visible: root.s.note.startsWith("Saved to")
				text: "Show"
				color: Theme.slider
				font { pixelSize: 13; weight: Font.DemiBold }
				MouseArea { anchors { fill: parent; margins: -6 } cursorShape: Qt.PointingHandCursor; onClicked: root.s.showSaved() }
			}
		}
	}
}
