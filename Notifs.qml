pragma Singleton
import Quickshell
import Quickshell.Services.Notifications
import QtQuick

// awl's notification service: apps' notifications come here. They are kept (until dismissed) for the
// side panel's Notifications tab, grouped by app, and the newest shows for a moment in the island
// at the top (Island.qml). In gaming mode all, only urgent ones or none show there, as picked in
// Config › Gaming; the rest wait in the panel.
Singleton {
	id: root
	readonly property var all: server.trackedNotifications.values
	property var times: ({})   // notification id → when it came
	property var latest: null   // the one the island shows; null = none

	// [{ app, icon, list: [notifications, newest first], newest }] — the app with the newest first
	readonly property var groups: {
		const by = {};
		for (const n of all) {
			const key = n.appName || n.desktopEntry || "Other";
			(by[key] = by[key] ?? { app: key, icon: "", list: [] }).list.push(n);
		}
		const out = Object.values(by);
		for (const g of out) {
			g.list.sort((a, b) => (root.times[b.id] ?? 0) - (root.times[a.id] ?? 0));
			g.newest = root.times[g.list[0].id] ?? 0;
			g.icon = root.iconOf(g.list[0]);
		}
		return out.sort((a, b) => b.newest - a.newest);
	}
	readonly property int count: all.length
	onAllChanged: if (latest && !all.includes(latest)) latest = null

	function iconOf(n: var): string {
		if (n.appIcon) return n.appIcon.startsWith("/") || n.appIcon.startsWith("file:") ? n.appIcon : Quickshell.iconPath(n.appIcon, true);
		const entry = n.desktopEntry ? DesktopEntries.byId(n.desktopEntry) : DesktopEntries.byId(n.appName.toLowerCase());
		return entry?.icon ? Quickshell.iconPath(entry.icon, true) : "";
	}
	function when(n: var): string {
		const t = times[n.id];
		if (!t) return "";
		const m = Math.round((Date.now() - t) / 60000);
		return m < 1 ? "now" : m < 60 ? m + " min" : m < 1440 ? Math.floor(m / 60) + " h" : Qt.formatDate(new Date(t), "d MMM");
	}
	function dismiss(n: var): void { if (latest === n) latest = null; n.dismiss(); }
	function clearApp(app: string): void { for (const g of groups) if (g.app === app) for (const n of g.list.slice()) dismiss(n); }
	function clearAll(): void { for (const n of all.slice()) dismiss(n); }

	NotificationServer {
		id: server
		keepOnReload: true
		actionsSupported: true
		bodySupported: true
		bodyMarkupSupported: true
		imageSupported: true
		persistenceSupported: true
		onNotification: n => {
			n.tracked = true;
			const t = Object.assign({}, root.times);
			t[n.id] = Date.now();
			root.times = t;
			if (Mode.notes === "all" || Mode.notes === "urgent" && n.urgency === NotificationUrgency.Critical) {
				root.latest = n;
				away.interval = n.urgency === NotificationUrgency.Critical ? 12000 : 5500;
				away.restart();
			}
		}
	}
	Timer { id: away; onTriggered: root.latest = null }
	function keep(): void { away.stop(); }
	function letGo(): void { away.restart(); }
}
