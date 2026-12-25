// Tells the shell which programs are taking the screen from the compositor.
//
// Hyprland says on its event socket that the screen began or stopped being
// taken, and which part of it, but not by whom: the client is kept on the
// capture session and nowhere else. A program taking the screen through the
// portal is named by PipeWire, but one taking it straight from the compositor,
// a screen recorder or a screenshot tool, is named nowhere.
//
// So whenever a capture starts or stops, every program taking the screen at
// that moment is reported on the event socket, as one list:
//
//     capturers>>[{"pid":1234,"name":"wf-recorder","type":"monitor","target":"eDP-1"}]
//
// The whole list each time rather than what started and what stopped, so a
// shell that missed one hears the truth with the next. The shell asks for it
// again as it starts with hl.plugin.capture_report.announce().
//
// Hyprland calls a capture over once half a second went by without a frame, and
// a recorder is given a frame only as the screen changes. So on a screen that
// stands still a recorder was taken off the list, still waiting for the next
// frame and given it with the next change. A program with a frame asked for and
// not given yet is on the list as well. Nothing says when it stops waiting, so
// while there is one the list is looked at again every second. It is reported
// when it differs from the one before.

#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/ipc/s2/S2.hpp>
#include <hyprland/src/managers/eventLoop/EventLoopManager.hpp>
#include <hyprland/src/managers/eventLoop/EventLoopTimer.hpp>
#include <hyprland/src/protocols/types/Buffer.hpp>
#include <hyprland/src/render/Framebuffer.hpp>
#include <hyprland/src/render/Renderer.hpp>

#include <wayland-server-core.h>
#include <lua.hpp>

#include <algorithm>
#include <chrono>
#include <format>
#include <fstream>
#include <string>

// The session keeps its client, its kind and its target to itself. Opened up
// here only, after every header it needs has been read without it.
#define private public
#include <hyprland/src/managers/screenshare/ScreenshareManager.hpp>
#undef private

namespace {
    HANDLE              handle = nullptr;
    CHyprSignalListener stateListener;
    // The report waiting for the next turn of the loop, by its number there,
    // so it can be taken back as the plugin is unloaded: its code goes with
    // the plugin. Several changes in one turn need one report.
    uint64_t            announceLater = 0;
    // The list last reported, so it is reported again only once it changes.
    std::string         reported = "[]";
    // Looks at the list again while a program on it waits for a frame.
    SP<CEventLoopTimer> lookAgain;
    constexpr auto      LOOK_AGAIN = std::chrono::seconds(1);

    std::string processName(pid_t pid) {
        std::ifstream file(std::format("/proc/{}/comm", pid));
        std::string   name;
        std::getline(file, name);
        return name;
    }

    std::string jsonString(const std::string& text) {
        std::string out = "\"";
        for (const unsigned char c : text) {
            if (c == '"' || c == '\\')
                out += std::format("\\{}", static_cast<char>(c));
            else if (c < 0x20)
                out += std::format("\\u{:04x}", c);
            else
                out += static_cast<char>(c);
        }
        return out + "\"";
    }

    // Whether the program is still there. Hyprland keeps the session of one
    // that took the screen through wlr-screencopy after it has gone, with a
    // pointer to a client no longer there.
    bool connected(const wl_client* client) {
        wl_client* other = nullptr;
        wl_client_for_each(other, wl_display_get_client_list(g_pCompositor->m_wlDisplay)) {
            if (other == client)
                return true;
        }
        return false;
    }

    // Whether a frame was asked for and is not given yet.
    bool waits(const Screenshare::CScreenshareSession* session) {
        return std::ranges::any_of(Screenshare::mgr()->m_pendingFrames, [session](const auto& frame) {
            return frame.valid() && frame->m_shared && frame->m_session.get() == session && !frame->done();
        });
    }

    struct SCapturers {
        std::string list;
        // One of them is on it only for the frame it waits for.
        bool        waiting = false;
    };

    SCapturers capturers() {
        std::string out     = "[";
        bool        first   = true;
        bool        waiting = false;
        const auto& manager = Screenshare::mgr();
        if (manager) {
            for (const auto& weak : manager->m_sessions) {
                // Owned by unique pointers, so read through the weak one as it
                // is: locking a weak pointer over a unique one is refused, and
                // the refusal ends the compositor.
                if (!weak.valid())
                    continue;
                const auto* session = weak.get();
                if (!session || session->m_stopped || !session->m_client || !(session->m_sharing || waits(session)) || !connected(session->m_client))
                    continue;
                waiting = waiting || !session->m_sharing;
                pid_t pid = 0;
                uid_t uid = 0;
                gid_t gid = 0;
                wl_client_get_credentials(session->m_client, &pid, &uid, &gid);
                out += std::format("{}{{\"pid\":{},\"name\":{},\"type\":\"{}\",\"target\":{}}}", first ? "" : ",", pid,
                                   jsonString(processName(pid)), session->m_type, jsonString(session->m_name));
                first = false;
            }
        }
        return {out + "]", waiting};
    }

    void report() {
        const auto now = capturers();
        if (lookAgain)
            lookAgain->updateTimeout(now.waiting ? std::optional<Time::steady_dur>(LOOK_AGAIN) : std::nullopt);
        if (now.list == reported || !IPC::Socket2::sock())
            return;
        reported = now.list;
        IPC::Socket2::sock()->postEvent({.event = "capturers", .data = now.list});
    }

    // On the next turn of the loop, once the session that started or stopped
    // has settled whether it is sharing.
    void reportSoon() {
        if (!g_pEventLoopManager || announceLater != 0)
            return;
        announceLater = g_pEventLoopManager->doLater([] {
            announceLater = 0;
            report();
        });
    }

    // Whoever asks has not heard the list, so it is told whatever it is.
    int announce(lua_State*) {
        reported.clear();
        reportSoon();
        return 0;
    }
}

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE h) {
    handle = h;

    const std::string serverHash = __hyprland_api_get_hash();
    const std::string clientHash = __hyprland_api_get_client_hash();
    if (serverHash != clientHash) {
        HyprlandAPI::addNotification(handle, "[capture-report] built against another Hyprland, not loaded", CHyprColor{1.0, 0.2, 0.2, 1.0}, 5000);
        throw std::runtime_error("[capture-report] version mismatch");
    }

    lookAgain = makeShared<CEventLoopTimer>(std::nullopt, [](SP<CEventLoopTimer>, void*) { report(); }, nullptr);
    if (g_pEventLoopManager)
        g_pEventLoopManager->addTimer(lookAgain);
    stateListener = Event::bus()->m_events.screenshare.state.listen([](bool, uint8_t, const std::string&) { reportSoon(); });
    HyprlandAPI::addLuaFunction(handle, "capture_report", "announce", announce);

    return {"capture-report", "Reports on the event socket which programs are taking the screen", "yuki", "1.1"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    stateListener.reset();
    if (g_pEventLoopManager && announceLater != 0)
        g_pEventLoopManager->removeDoLater(announceLater);
    if (g_pEventLoopManager && lookAgain)
        g_pEventLoopManager->removeTimer(lookAgain);
    lookAgain.reset();
}
