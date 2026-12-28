pragma Singleton
import Quickshell
import QtQuick

Singleton {
	function size(bytes: real): string {
		const units = ["B", "KB", "MB", "GB", "TB"];
		let i = 0;
		while (bytes >= 1000 && i < units.length - 1) { bytes /= 1000; i++; }
		return `${i === 0 || bytes >= 100 ? Math.round(bytes) : bytes.toFixed(1)} ${units[i]}`;
	}
}
