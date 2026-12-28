// Hyprland drops it when an app asks to be minimized, although the app already believes it is and
// stops drawing. This passes the request on as Hyprland's own "window.minimize" event, which
// hyprland.lua listens to. Maximize requests (which Hyprland is told to ignore) go to awl_maximize
// in hyprland.lua. It does nothing else.
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowBackend.hpp>

#include <hyprland/src/managers/eventLoop/EventLoopManager.hpp>

#include <format>
#include <map>
#include <stdexcept>

static CHyprSignalListener                        opened, focused, destroyed;
static std::map<uintptr_t, CHyprSignalListener> requests;

static void               watch(PHLWINDOW window) {
    if (!window || requests.contains((uintptr_t)window.get()))
        return;
    const PHLWINDOWREF ref = window;
    requests[(uintptr_t)window.get()] = window->backend().m_events.stateRequest.listen([ref](const Desktop::View::SBackendStateRequest& request) {
        const auto WINDOW = ref.lock();
        if (!WINDOW || !WINDOW->mapped())
            return;
        if (request.minimized.has_value())
            Event::bus()->m_events.window.minimize.emit(WINDOW, *request.minimized);
        // The app's maximize button: hyprland.lua decides (awl_maximize), once Hyprland is done
        if (request.maximized.has_value()) {
            const std::string call = std::format("awl_maximize('0x{:x}')", (uintptr_t)WINDOW.get());
            g_pEventLoopManager->doLater([call]() { HyprlandAPI::invokeHyprctlCommand("eval", call); });
        }
    });
}

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    // Built for another Hyprland: refuse, rather than crash it.
    if (std::string{__hyprland_api_get_hash()} != __hyprland_api_get_client_hash())
        throw std::runtime_error("[awl-minimize] built for a different Hyprland version");

    opened    = Event::bus()->m_events.window.open.listen([](PHLWINDOW window) { watch(window); });
    // Windows that were open before the plugin was loaded
    focused   = Event::bus()->m_events.window.active.listen([](PHLWINDOW window, Desktop::eFocusReason) { watch(window); });
    destroyed = Event::bus()->m_events.window.destroy.listen([](PHLWINDOWREF window) { requests.erase((uintptr_t)window.get()); });
    return {"awl-minimize", "Passes on minimize requests from apps", "awl", "1.0"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    opened.reset();
    focused.reset();
    destroyed.reset();
    requests.clear();
}
