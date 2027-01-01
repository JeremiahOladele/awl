// A title bar for every app that doesn't draw its own: the app's name, and minimize, maximize and close
// on the right. Dragged, it moves a free window; double-clicked, it maximizes; the maximize button held
// opens the split screen picker. The buttons call awl_bar in hyprland.lua, which does what the ones of
// awl's own apps do. A window that belongs to another (a dialog) only gets close.
//
// Who draws their own: Wayland apps say so (xdg-decoration): those that leave it to the desktop get a
// bar, those that ask to draw it or never ask (GTK) don't. X11 apps get one unless they say they want
// none (Motif hints: Discord, borderless games, splash screens) or are menus and tooltips.
#include <algorithm>
#include <any>
#include <chrono>
#include <format>
#include <map>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

#include <cairo/cairo.h>
#include <pango/pangocairo.h>

#include <hyprland/src/plugins/PluginAPI.hpp>
// Hyprland keeps what each app asked for to itself
#define private public
#include <hyprland/src/protocols/XDGDecoration.hpp>
#undef private
#include <hyprland/src/desktop/state/FocusState.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowBackend.hpp>
#include <hyprland/src/desktop/view/window/WindowMetadata.hpp>
#include <hyprland/src/desktop/view/window/WindowPresentation.hpp>
#include <hyprland/src/layout/LayoutManager.hpp>
#include <hyprland/src/layout/target/Target.hpp>
#include <hyprland/src/managers/eventLoop/EventLoopManager.hpp>
#include <hyprland/src/managers/input/InputManager.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/protocols/XDGShell.hpp>
#include <hyprland/src/render/Renderer.hpp>
#include <hyprland/src/render/decorations/IHyprWindowDecoration.hpp>
#include <hyprland/src/render/pass/RectPassElement.hpp>
#include <hyprland/src/render/pass/TexPassElement.hpp>

static constexpr double HEIGHT = 30, BUTTON = 15, PITCH = 24, EDGE = 12; // in the screen's own (scaled) pixels
enum eButton { NOTHING = -1, CLOSE, MAXIMIZE, MINIMIZE };                 // from the right

static HANDLE                           handle = nullptr;
static std::vector<CHyprSignalListener> listeners;
class CBar;
static std::map<uintptr_t, CBar*>       bars; // by window; owned by the windows
static CBar*                            dragged = nullptr;

static std::string addressOf(const PHLWINDOW& w) { return std::format("0x{:x}", (uintptr_t)w.get()); }
static void        tell(const std::string& lua) { // once Hyprland is done with the event it is in
    g_pEventLoopManager->doLater([lua]() { HyprlandAPI::invokeHyprctlCommand("eval", lua); });
}

class CBar : public IHyprWindowDecoration {
  public:
    CBar(PHLWINDOW window, bool dialog) : IHyprWindowDecoration(window), m_window(window), m_key((uintptr_t)window.get()), m_dialog(dialog) {
        bars[m_key] = this;
    }
    virtual ~CBar() {
        if (dragged == this)
            dragged = nullptr;
        if (auto it = bars.find(m_key); it != bars.end() && it->second == this)
            bars.erase(it);
    }

    SDecorationPositioningInfo getPositioningInfo() override {
        SDecorationPositioningInfo info;
        info.policy         = DECORATION_POSITION_STICKY;
        info.edges          = DECORATION_EDGE_TOP;
        info.priority       = 10005; // against the window, inside its border
        info.reserved       = true;
        info.desiredExtents = {Vector2D(0.0, HEIGHT), Vector2D(0.0, 0.0)};
        return info;
    }
    void            onPositioningReply(const SDecorationPositioningReply& reply) override { m_box = reply.assignedGeometry; }
    eDecorationType getDecorationType() override { return DECORATION_CUSTOM; }
    eDecorationLayer getDecorationLayer() override { return DECORATION_LAYER_UNDER; }
    uint64_t        getDecorationFlags() override { return DECORATION_ALLOWS_MOUSE_INPUT | DECORATION_PART_OF_MAIN_WINDOW; }
    std::string     getDisplayName() override { return "awl title bar"; }
    void            updateWindow(PHLWINDOW) override { damageEntire(); }
    void            damageEntire() override {
        CBox box = global();
        g_pHyprRenderer->damageBox(box.expand(2));
    }

    void draw(Render::CRenderContext& ctx, PHLMONITOR monitor, float const& a, const Render::SWindowRenderPresentation& presentation) override {
        const auto w = m_window.lock();
        if (!w || !monitor || !w->mapped() || m_box.w < 1 || !w->m_ruleApplicator->decorate().valueOrDefault())
            return;
        const float scale = monitor->m_scale;
        CBox        box   = global().translate(presentation.workspaceOffset + presentation.floatingOffset).translate(-monitor->m_position).scale(scale).round();
        if (box.w < 1 || box.h < 1)
            return;
        const bool  active = Desktop::focusState()->isWindowActive(w);
        const float round  = w->presentation().rounding() * scale;

        // Down behind the window's own rounded top corners, so none of the background shows in them
        CRectPassElement::SRectData rect;
        rect.box           = CBox{box.x, box.y, box.w, box.h + round * 2};
        rect.clipBox       = CBox{box.x, box.y, box.w, box.h + round};
        rect.color         = active ? CHyprColor(0xff1c1a28).modifyA(a) : CHyprColor(0xff171521).modifyA(a);
        rect.round         = std::round(round);
        rect.roundingPower = w->presentation().roundingPower();
        g_pHyprRenderer->addPassElement(ctx, makeUnique<CRectPassElement>(rect));

        const std::string title = w->metadata().title();
        const SDrawn      want  = {(int)box.w, (int)box.h, count(), scale, title, active, m_over, m_pressed};
        if (!m_texture || !(want == m_drawn)) {
            m_drawn   = want;
            m_texture = paint(want);
        }
        if (!m_texture)
            return;
        CTexPassElement::SRenderData tex;
        tex.tex = m_texture;
        tex.box = box;
        tex.a   = a;
        g_pHyprRenderer->addPassElement(ctx, makeUnique<CTexPassElement>(std::move(tex)));
    }

    bool onInputOnDeco(const eInputType type, const Vector2D& at, std::any data) override {
        const auto w = m_window.lock();
        if (!w)
            return false;
        if (type == INPUT_TYPE_MOTION) {
            over(at);
            return false;
        }
        if (type != INPUT_TYPE_BUTTON)
            return false;
        const auto event = std::any_cast<IPointer::SButtonEvent>(&data);
        if (!event || event->button != 0x110 /* BTN_LEFT */)
            return false;
        return event->state == WL_POINTER_BUTTON_STATE_PRESSED ? press(w, at) : release(at);
    }

    // where the cursor is, whether over this bar or not
    void over(const Vector2D& at) {
        if (const auto now = buttonAt(at); now != m_over) {
            m_over = now;
            damageEntire();
        }
    }
    bool hovered() const { return m_over != NOTHING; }
    // the left button let go anywhere
    bool release(const Vector2D& at) {
        const auto w = m_window.lock();
        if (dragged == this) {
            dragged = nullptr;
            g_layoutManager->endDragTarget();
            return true;
        }
        const auto button = m_pressed;
        if (button == NOTHING)
            return false;
        m_pressed = NOTHING;
        damageEntire();
        if (w && buttonAt(at) == button) {
            const bool held = std::chrono::steady_clock::now() - m_pressedAt > std::chrono::milliseconds(450);
            act(w, button == CLOSE ? "close" : button == MINIMIZE ? "minimize" : held ? "split" : "maximize");
        }
        return true;
    }
    bool busy() const { return m_pressed != NOTHING || dragged == this; }

  private:
    struct SDrawn {
        int         w = 0, h = 0, buttons = 3;
        float       scale = 0;
        std::string title;
        bool        active  = false;
        eButton     over    = NOTHING;
        eButton     pressed = NOTHING;
        bool        operator==(const SDrawn&) const = default;
    };

    PHLWINDOWREF                          m_window;
    uintptr_t                             m_key;
    bool                                  m_dialog;
    CBox                                  m_box = {0, 0, 0, 0};
    SP<Render::ITexture>                  m_texture;
    SDrawn                                m_drawn;
    eButton                               m_over = NOTHING, m_pressed = NOTHING;
    std::chrono::steady_clock::time_point m_pressedAt, m_lastPress;

    int                                   count() const { return m_dialog ? 1 : 3; }

    CBox                                  global() const { // where it is on the desktop
        CBox       box = m_box;
        const auto w   = m_window.lock();
        return w ? box.translate(g_pDecorationPositioner->getEdgeDefinedPoint(DECORATION_EDGE_TOP, w)) : box;
    }

    eButton buttonAt(const Vector2D& at) const {
        const CBox box = global();
        if (at.y < box.y || at.y >= box.y + box.h || at.x >= box.x + box.w)
            return NOTHING;
        // each has the whole height of the bar, and the last one the corner
        const double in = box.x + box.w - at.x - EDGE - BUTTON / 2 + PITCH / 2;
        const int    n  = in < 0 ? 0 : (int)(in / PITCH);
        return n < count() ? (eButton)n : NOTHING;
    }

    static void act(const PHLWINDOW& w, const std::string& what) { tell(std::format("awl_bar('{}', '{}')", what, addressOf(w))); }

    bool        press(const PHLWINDOW& w, const Vector2D& at) {
        m_pressedAt = std::chrono::steady_clock::now();
        m_pressed   = buttonAt(at);
        if (m_pressed != NOTHING) {
            damageEntire();
            return true; // the button alone: minimizing a window doesn't bring it to the front first
        }
        Desktop::focusState()->fullWindowFocus(w, Desktop::FOCUS_REASON_CLICK);
        const bool twice = m_pressedAt - m_lastPress < std::chrono::milliseconds(400);
        m_lastPress      = twice ? std::chrono::steady_clock::time_point{} : m_pressedAt;
        if (twice) {
            if (!m_dialog)
                act(w, "maximize");
        } else if (w->isFloating()) { // a window in focus mode or a split stays in its place
            Desktop::windowState()->raise(w);
            dragged = this;
            g_layoutManager->beginDragTarget(w->layoutTarget(), MBIND_MOVE);
        }
        return true;
    }

    static SP<Render::ITexture> paint(const SDrawn& d);
};

static void round(cairo_t* c, double x, double y, double r) {
    cairo_new_path(c);
    cairo_arc(c, x, y, r, 0, 2 * M_PI);
}

// the title and the buttons, on nothing (the bar itself is a rectangle below it)
SP<Render::ITexture> CBar::paint(const SDrawn& d) {
    const int  count   = d.buttons;
    auto       surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, d.w, d.h);
    auto       c       = cairo_create(surface);
    cairo_scale(c, d.scale, d.scale);
    const double w = d.w / d.scale, h = d.h / d.scale, dim = d.active ? 1 : 0.55;

    for (int i = 0; i < count; i++) {
        const double x = w - EDGE - BUTTON / 2 - i * PITCH, y = h / 2, lit = d.pressed == i ? 0.24 : d.over == i ? 0.14 : 0;
        if (x < BUTTON)
            break;
        round(c, x, y, BUTTON / 2);
        if (i == CLOSE)
            cairo_set_source_rgba(c, 0xe0 / 255., 0x56 / 255., 0x6b / 255., dim);
        else
            cairo_set_source_rgba(c, 0x3a / 255., 0x37 / 255., 0x48 / 255., 1);
        cairo_fill_preserve(c);
        cairo_set_source_rgba(c, 1, 1, 1, lit);
        cairo_fill(c);
        const double s = 2.6;
        cairo_set_source_rgba(c, 0xe8 / 255., 0xe6 / 255., 0xf0 / 255., d.over == i ? 1 : dim);
        cairo_set_line_width(c, 1.2);
        cairo_set_line_cap(c, CAIRO_LINE_CAP_ROUND);
        if (i == CLOSE) {
            cairo_move_to(c, x - s, y - s);
            cairo_line_to(c, x + s, y + s);
            cairo_move_to(c, x + s, y - s);
            cairo_line_to(c, x - s, y + s);
        } else if (i == MAXIMIZE)
            cairo_rectangle(c, x - s, y - s, 2 * s, 2 * s);
        else {
            cairo_move_to(c, x - s - 0.3, y);
            cairo_line_to(c, x + s + 0.3, y);
        }
        cairo_stroke(c);
    }

    // in the middle of the bar, or of the room there is beside the buttons when it is long
    const double taken = EDGE * 2 + count * PITCH, room = w - taken - EDGE;
    if (room > 20 && !d.title.empty()) {
        auto layout = pango_cairo_create_layout(c);
        auto font   = pango_font_description_from_string("Noto Sans");
        pango_font_description_set_absolute_size(font, 13 * PANGO_SCALE);
        pango_layout_set_font_description(layout, font);
        pango_layout_set_single_paragraph_mode(layout, TRUE);
        pango_layout_set_ellipsize(layout, PANGO_ELLIPSIZE_END);
        pango_layout_set_text(layout, d.title.c_str(), std::min<size_t>(d.title.size(), 400));
        int tw = 0, th = 0;
        pango_layout_get_pixel_size(layout, &tw, &th);
        if (tw > room) {
            pango_layout_set_width(layout, room * PANGO_SCALE);
            pango_layout_get_pixel_size(layout, &tw, &th);
        }
        cairo_move_to(c, std::min((w - tw) / 2, w - taken - tw), (h - th) / 2);
        cairo_set_source_rgba(c, 0xe8 / 255., 0xe6 / 255., 0xf0 / 255., dim);
        pango_cairo_show_layout(c, layout);
        pango_font_description_free(font);
        g_object_unref(layout);
    }
    cairo_surface_flush(surface);
    auto texture = g_pHyprRenderer->createTexture(surface);
    cairo_destroy(c);
    cairo_surface_destroy(surface);
    return texture;
}

// Whether the desktop draws this window's bar
static bool wanted(const PHLWINDOW& w) {
    if (!w || !w->mapped() || !w->backend().valid())
        return false;
    const std::string app = w->metadata().appID();
    // awl's own apps have their buttons, and the password boxes awl's look (hyprland.lua)
    for (const auto* own : {"awl-", "org.quickshell", "org.kde.ksecretd", "org.kde.kwalletd", "org.kde.secretprompter", "ksecretd", "kwalletd"})
        if (app.starts_with(own))
            return false;
    if (w->backend().isX11()) {
        const auto traits = w->backend().traits();
        return !traits.overrideRedirect && !traits.suggestsNoBorder && app != "steam"; // Steam doesn't say that it draws its own
    }
    if (!PROTO::xdgDecoration)
        return false;
    for (const auto& [toplevel, decoration] : PROTO::xdgDecoration->m_decorations) {
        const auto resource = CXDGToplevelResource::fromResource(toplevel);
        if (resource && resource->m_window == w)
            return decoration->mostRecentlyRequested != ZXDG_TOPLEVEL_DECORATION_V1_MODE_CLIENT_SIDE;
    }
    return false;
}

static void tellBar(const PHLWINDOW& w, bool has) { tell(std::format("if awl_has_bar then awl_has_bar('{}', {}) end", addressOf(w), has ? (int)HEIGHT : 0)); }

// Gives the window a bar, or takes it away. Apps can change their mind (a browser's "use the system's
// title bar"), so it is looked at again now and then.
static void look(const PHLWINDOW& w) {
    if (!w)
        return;
    const auto it   = bars.find((uintptr_t)w.get());
    const bool has  = it != bars.end(), want = wanted(w);
    if (want && !has) {
        const auto traits = w->backend().traits();
        HyprlandAPI::addWindowDecoration(handle, w, makeShared<CBar>(w, w->backend().parent() != nullptr || traits.modal));
        tellBar(w, true);
    } else if (!want && has && w->mapped()) {
        HyprlandAPI::removeWindowDecoration(handle, it->second);
        tellBar(w, false);
    }
}

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE h) {
    handle = h;
    // Built for another Hyprland: refuse, rather than crash it.
    if (std::string{__hyprland_api_get_hash()} != __hyprland_api_get_client_hash())
        throw std::runtime_error("[awl-titlebar] built for a different Hyprland version");

    auto& on = Event::bus()->m_events;
    listeners.push_back(on.window.open.listen([](PHLWINDOW w) { look(w); }));
    listeners.push_back(on.window.class_.listen([](PHLWINDOW w) { look(w); }));
    listeners.push_back(on.window.fullscreen.listen([](PHLWINDOW w) { look(w); }));
    listeners.push_back(on.window.active.listen([](PHLWINDOW w, Desktop::eFocusReason) {
        look(w);
        for (auto& [key, bar] : bars)
            bar->damageEntire(); // the one left is dimmed
    }));
    listeners.push_back(on.window.title.listen([](PHLWINDOW w) {
        look(w);
        if (const auto it = bars.find((uintptr_t)w.get()); it != bars.end())
            it->second->damageEntire();
    }));
    listeners.push_back(on.input.mouse.move.listen([](Vector2D at, Event::SCallbackInfo&) {
        for (auto& [key, bar] : bars)
            if (bar->hovered())
                bar->over(at);
    }));
    listeners.push_back(on.input.mouse.button.listen([](IPointer::SButtonEvent event, Event::SCallbackInfo& info) {
        if (event.button != 0x110 || event.state == WL_POINTER_BUTTON_STATE_PRESSED)
            return;
        for (auto& [key, bar] : bars)
            if (bar->busy()) { // wherever the cursor is by now
                info.cancelled = bar->release(g_pInputManager->getMouseCoordsInternal());
                return;
            }
    }));
    // the config starts afresh when it is read again
    listeners.push_back(on.config.reloaded.listen([]() {
        for (const auto& w : Desktop::windowState()->windows())
            if (bars.contains((uintptr_t)w.get()))
                tellBar(w, true);
    }));
    const auto open = Desktop::windowState()->windows();
    for (const auto& w : open)
        look(w);
    return {"awl-titlebar", "Title bars for apps that don't draw their own", "awl", "1.0"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    listeners.clear();
    const auto had = bars;
    for (const auto& [key, bar] : had)
        HyprlandAPI::removeWindowDecoration(handle, bar);
}
