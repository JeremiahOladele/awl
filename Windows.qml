pragma Singleton
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import QtQuick

// Every open window, and how to get to it.
Singleton {
	id: root
	property var recent: []

	// Last used first. Includes minimized windows.
	readonly property var ordered: {
		const open = Array.from(ToplevelManager.toplevels.values);
		return recent.filter(w => open.includes(w)).concat(open.filter(w => !recent.includes(w)));
	}

	function noteActive(): void {
		const now = ToplevelManager.activeToplevel;
		if (now) recent = [now].concat(ordered.filter(w => w !== now));
	}
	Component.onCompleted: noteActive()
	Connections {
		target: ToplevelManager
		function onActiveToplevelChanged() { root.noteActive(); }
	}

	// Each minimized window waits on a hidden workspace of its own, "special:minimized-<address>".
	function isMinimized(window: Toplevel): bool {
		return Hyprland.toplevels.values.find(t => t.wayland === window)?.workspace?.name.startsWith("special:minimized") ?? false;
	}

	// Switches to a window, bringing it back first if it is minimized. Hyprland normally throws the
	// cursor into a window it focuses; keepCursor switches that off for this one change.
	function focus(window: Toplevel, keepCursor: bool): void {
		const found = Hyprland.toplevels.values.find(t => t.wayland === window)?.address;
		if (!found) return window.activate();
		const address = "address:0x" + found.replace(/^0x/, "");
		Quickshell.execDetached(["hyprctl", "eval", `local old = hl.get_config("cursor.no_warps")
			hl.config({ cursor = { no_warps = ${keepCursor} or old } })
			local window = hl.get_window("${address}")
			if window.workspace.name:find("special:minimized", 1, true) then
				hl.dispatch(hl.dsp.window.move({ workspace = hl.get_active_workspace().id, follow = false, window = "${address}" }))
			end
			hl.dispatch(hl.dsp.focus({ window = "${address}" }))
			if window.class == "awl-terminal" then
				hl.dispatch(hl.dsp.window.fullscreen({ mode = "maximized", action = "set", window = "${address}" }))
			end
			hl.config({ cursor = { no_warps = old } })`]);
	}
}
