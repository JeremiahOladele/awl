pragma Singleton
import Quickshell
import QtQuick

// Which screen has the start menu open, and on what page.
Singleton {
	id: root
	property string menuScreen: "" // "" = closed
	property string keySheet: "" // the screen showing what Super does (KeySheet.qml, Super+/); "" = none
	signal islandDemo() // show the island's sample (Config › Island)
	property bool ctrl: false // Ctrl is held down (hyprland.lua tells, whichever app has the keyboard)
	// Where Flare lays a built-in music site over the Media tab (WebSpot.qml), on which screen: the
	// border leaves that part to it (Frame.qml), so the pointer goes to the site
	property rect musicSpot: Qt.rect(0, 0, 0, 0)
	property string musicSpotScreen: ""
	property rect sideSpot: Qt.rect(0, 0, 0, 0) // the same for the page sent to the side panel
	property string sideSpotScreen: ""
	property string statusScreen: "" // the status menu (bottom right corner); "" = closed
	property string powerScreen: "" // the power menu, opened by the power button (Power.qml); "" = closed
	property string sideScreen: "" // the side panel (right edge); "" = closed
	property string pocketScreen: "" // the top-right panel, Vault and Mail (PocketPanel.qml); "" = closed
	property int pocketTab: 0        // 0 the Vault, 1 Mail
	// one of these at a time: the top-right panel and the others close each other
	onPocketScreenChanged: if (pocketScreen !== "") { menuScreen = ""; statusScreen = ""; sideScreen = ""; }
	onStatusScreenChanged: if (statusScreen !== "") pocketScreen = ""
	onSideScreenChanged: if (sideScreen !== "") pocketScreen = ""
	onMenuScreenChanged: if (menuScreen !== "") pocketScreen = ""
	property bool menuByEdge: false // opened by pushing the cursor against the bottom edge, not by a key
	property string menuPage: ""   // "" = apps and commands, "wallpaper"
	// The screen edge the cursor rests against over a full screen window, as Hyprland sees it
	// (hyprland.lua): "l", "t", "r", "b"; "near-l" and so on while close to one; or "". On the
	// focused screen.
	property string edgePushed: ""
	property bool hyprFull: false // the workspace in front has a window in full screen (hyprland.lua)

	// The app whose icon the cursor is on, for the plate beside the dock:
	// { key, title, detail, y, screen, windows, tray }, or null
	property var app: null
	function showApp(item: Item, app: var): void {
		root.app = Object.assign({
			key: String(item),
			y: item.mapToItem(null, 0, item.height / 2).y / Theme.scale,
			screen: item.QsWindow.window?.screen?.name ?? ""
		}, app);
	}
	function hideApp(item: Item): void { if (app?.key === String(item)) app = null; }

	function openMenu(screen: string, page: string): void {
		menuByEdge = false;
		menuPage = page;
		menuScreen = screen;
		statusScreen = "";
		sideScreen = "";
	}
	function closeMenu(): void { menuScreen = ""; }
}
