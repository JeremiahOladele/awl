import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import QtQuick

// Power: the battery and how worn it is, the power mode, when the screen turns off and the computer
// sleeps (on battery and plugged in apart), what the lid and the power button do, and what happens
// when the battery runs low. The shell does what's set here (Idle.qml, Power.qml).
SettingsPage {
	id: page
	readonly property var bat: UPower.devices.values.find(d => d.isLaptopBattery) ?? null
	readonly property bool battery: UPower.onBattery
	// A desktop: no battery (its cards and settings stay hidden) and no lid (UPower's LidIsPresent)
	readonly property bool hasBattery: bat !== null
	property bool hasLid: true
	Process {
		running: true
		command: ["busctl", "--system", "get-property", "org.freedesktop.UPower", "/org/freedesktop/UPower", "org.freedesktop.UPower", "LidIsPresent"]
		stdout: StdioCollector { onStreamFinished: page.hasLid = text.trim() !== "b false" }
	}
	function minutes(v: real): string { return v <= 0 ? "Never" : v < 60 ? `${Math.round(v)} min` : `${Math.floor(v / 60)} h${v % 60 ? " " + Math.round(v % 60) + " min" : ""}`; }
	function hours(seconds: real): string {
		if (!seconds || seconds <= 0) return "";
		const h = Math.floor(seconds / 3600), m = Math.round(seconds % 3600 / 60);
		return h ? `${h} h ${m} min` : `${m} min`;
	}
	FileView { id: cycles; path: page.bat ? "/sys/class/power_supply/" + page.bat.nativePath + "/cycle_count" : ""; blockLoading: true }

	// a row of choices, one picked
	component Choices: Flow {
		id: choices
		property string setting
		property var options: [] // { id, name, icon }
		width: parent.width
		spacing: 8
		Repeater {
			model: choices.options
			PillButton {
				required property var modelData
				height: 34
				strong: Settings[choices.setting] === modelData.id
				icon: modelData.icon ?? ""
				text: modelData.name
				onClicked: Settings.set(choices.setting, modelData.id)
			}
		}
	}

	SettingCard {
		title: "Battery"
		visible: page.hasBattery
		lit: page.flash === title
		about: !page.bat ? "No battery: this computer runs plugged in."
			: page.bat.state === UPowerDeviceState.Charging ? "Charging" + (page.bat.timeToFull > 0 ? ", full in " + page.hours(page.bat.timeToFull) : "")
			: page.bat.state === UPowerDeviceState.FullyCharged ? "Fully charged, plugged in"
			: page.battery ? "On battery" + (page.bat.timeToEmpty > 0 ? ", about " + page.hours(page.bat.timeToEmpty) + " left" : "")
			: "Plugged in, not charging"
		Column {
			visible: page.bat !== null
			width: parent.width
			spacing: 8
			Text { text: page.bat ? Math.round(page.bat.percentage * 100) + "%" : ""; color: Theme.text; font { pixelSize: 26; weight: Font.DemiBold } }
			Text {
				width: parent.width
				wrapMode: Text.Wrap
				text: !page.bat ? "" : [
					page.bat.healthSupported ? "Health " + Math.round(page.bat.healthPercentage) + "%: it holds that much of what it did new" : "",
					cycles.text().trim() && cycles.text().trim() !== "0" ? "charged " + cycles.text().trim() + " times" : ""
				].filter(t => t).join(", ")
				color: Theme.textDim
				font.pixelSize: 12
			}
		}
	}

	SettingCard {
		title: "Power mode"
		lit: page.flash === title
		about: PowerProfiles.profile === PowerProfile.PowerSaver ? "Power saver: slower, quieter and cooler, and the battery lasts longer."
			: PowerProfiles.profile === PowerProfile.Performance ? "Performance: as fast as it goes, warmer and louder, and the battery goes quicker."
			: "Balanced: fast when it's needed, saving power when it isn't."
		Flow {
			width: parent.width
			spacing: 8
			Repeater {
				model: [{ id: PowerProfile.PowerSaver, name: "Power saver", icon: "battery" }, { id: PowerProfile.Balanced, name: "Balanced", icon: "gauge" },
					{ id: PowerProfile.Performance, name: "Performance", icon: "bolt" }].filter(p => p.id !== PowerProfile.Performance || PowerProfiles.hasPerformanceProfile)
				PillButton {
					required property var modelData
					height: 34
					strong: PowerProfiles.profile === modelData.id
					icon: modelData.icon
					text: modelData.name
					onClicked: PowerProfiles.profile = modelData.id
				}
			}
		}
	}
	SettingRow {
		setting: "batterySaver"
		visible: page.hasBattery
		title: "Power saver on low battery"
		about: Settings.batterySaver > 0 ? "On battery, it switches to Power saver at this much, and back once it's plugged in." : "Never switches by itself."
		from: 0
		to: 50
		step: 5
		format: v => v <= 0 ? "Never" : Math.round(v) + "%"
	}

	SettingRow {
		setting: "screenOffPlugged"
		title: page.hasBattery ? "Screen off when plugged in" : "Screen off"
		about: "Doing nothing for this long turns the screen off. All the way down, never."
		from: 0
		to: 60
		step: 1
		format: v => page.minutes(v)
	}
	SettingRow {
		setting: "screenOff"
		visible: page.hasBattery
		title: "Screen off on battery"
		about: "On the lock screen it turns off after a minute either way."
		from: 0
		to: 60
		step: 1
		format: v => page.minutes(v)
	}
	SettingRow {
		setting: "sleepPlugged"
		title: page.hasBattery ? "Sleep when plugged in" : "Sleep"
		about: !page.hasBattery ? (Settings.sleepPlugged > 0 ? "Doing nothing for this long, it sleeps." : "Never sleeps by itself.")
			: Settings.sleepPlugged > 0 ? "Doing nothing for this long, it sleeps while charging too." : "Never sleeps by itself while it's charging."
		from: 0
		to: 180
		step: 5
		format: v => page.minutes(v)
	}
	SettingRow {
		setting: "sleepAfter"
		visible: page.hasBattery
		title: "Sleep on battery"
		about: "Doing nothing for this long, it sleeps. Keep awake, gaming mode and a video playing hold it off."
		from: 0
		to: 120
		step: 5
		format: v => page.minutes(v)
	}

	SettingCard {
		title: "Closing the lid"
		visible: page.hasLid
		lit: page.flash === title
		about: "What happens when you close the lid. With a screen plugged in, it keeps going on that screen."
		Column {
			width: parent.width
			spacing: 10
			readonly property var options: [{ id: "sleep", name: "Sleep", icon: "power" }, { id: "lock", name: "Lock", icon: "lock" },
				{ id: "screen", name: "Turn the screen off", icon: "screen" }, { id: "nothing", name: "Nothing" }]
			Text { text: "On battery"; color: Theme.textDim; font { pixelSize: 12; weight: Font.DemiBold } }
			Choices { setting: "lidBattery"; options: parent.options }
			Text { text: "Plugged in"; color: Theme.textDim; font { pixelSize: 12; weight: Font.DemiBold } }
			Choices { setting: "lidPlugged"; options: parent.options }
		}
	}
	SettingCard {
		title: "Power button"
		lit: page.flash === title
		about: Settings.powerButton === "menu" ? "Pressing it opens the power menu: lock, sleep, restart or shut down."
			: Settings.powerButton === "off" ? "Pressing it shuts the computer down." : Settings.powerButton === "sleep" ? "Pressing it puts the computer to sleep."
			: "Pressing it does nothing. Holding it down still forces the computer off."
		Choices {
			setting: "powerButton"
			options: [{ id: "menu", name: "Power menu", icon: "power" }, { id: "sleep", name: "Sleep" }, { id: "off", name: "Shut down" }, { id: "nothing", name: "Nothing" }]
		}
	}
	SettingRow {
		setting: "lowSleep"
		visible: page.hasBattery
		title: "Sleep when the battery is nearly empty"
		about: Settings.lowSleep > 0 ? "On battery, at this much it sleeps, so nothing open is lost when it runs out." : "Keeps going until the battery runs out."
		from: 0
		to: 15
		step: 1
		format: v => v <= 0 ? "Never" : Math.round(v) + "%"
	}
	SettingCard {
		title: "Locking"
		about: "When the screen locks, dimming first and locking before sleep are in Config › Lock."
		side: PillButton {
			height: 34
			text: "Open"
			icon: "lock"
			onClicked: Quickshell.execDetached({ command: ["qs", "-p", Quickshell.shellPath("Config.qml")], environment: { AWL_CONFIG_TAB: "lock" } })
		}
	}
}
