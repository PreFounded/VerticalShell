// Duo: changing workspace turns the monitor like a foldable phone. Optional Hyprland plugin of VerticalShell.
//
//   hyprctl duo status | on | off | toggle
//   hyprctl duo radius [0 - 200]            corner radius of a turning page (VerticalShell's frameRadius)
//   hyprctl duo pages [1 | 2]               page turns in the air at once; buffers kept = pages + 1
//   hyprctl duo speed [0.05 - 3]
//   hyprctl duo hold [0.05 - 1]             slow motion while the workspace key is held (1 = none)
//   hyprctl duo bend [0 - 2]                the page curves at the spine instead of a sharp fold (0 = sharp)
//   hyprctl duo scrub <0..1> | release      hold every page turn at a position (for looking at it)
//
// How it works
//   1. a workspace change arrives: Hyprland's own slide is cancelled and the workspace being left
//      is rendered once into a snapshot, bars and screen frame included
//   2. every frame, once everything is drawn, the finished screen (the new workspace, live) is
//      grabbed and the turning half is ray cast over it from those two pictures
//   3. the whole screen is the device: the shell's frame is its bezel and folds with it. What does not
//      turn never moves. The mouse pointer is drawn last, on top, unfolded
// Focus and input switch at once; only the picture folds.

#include <algorithm>
#include <any>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <filesystem>
#include <format>
#include <fstream>
#include <functional>
#include <list>
#include <map>
#include <memory>
#include <optional>
#include <sstream>
#include <stack>
#include <stdexcept>
#include <string>
#include <tuple>
#include <unordered_map>
#include <unordered_set>
#include <variant>
#include <vector>

#include <GLES3/gl32.h>

// renderWorkspaceWindows & co. are not public; access specifiers don't change the ABI
#define private   public
#define protected public
#include <hyprland/src/render/Renderer.hpp>
#include <hyprland/src/managers/input/trackpad/TrackpadGestures.hpp>
#undef private
#undef protected

#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/ipc/s1/S1.hpp>
#include <hyprland/src/pointer/PointerManager.hpp>
#include <hyprland/src/config/ConfigValue.hpp>
#include <hyprland/src/workspace/HLWorkspace.hpp>
#include <hyprland/src/workspace/query/Query.hpp>
#include <hyprland/src/desktop/state/FocusState.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowPresentation.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/managers/SessionLockManager.hpp>
#include <hyprland/src/managers/eventLoop/EventLoopManager.hpp>
#include <hyprland/src/managers/fullscreen/FullscreenController.hpp>
#include <hyprland/src/managers/input/trackpad/gestures/WorkspaceSwipeGesture.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/render/Framebuffer.hpp>
#include <hyprland/src/render/OpenGL.hpp>
#include <hyprland/src/render/Shader.hpp>
#include <hyprland/src/render/gl/GLFramebuffer.hpp>
#include <hyprland/src/render/pass/PassElement.hpp>
#include <hyprland/src/render/pass/PreBlurElement.hpp>
#include <hyprland/src/state/MonitorState.hpp>
#include <hyprland/src/state/WorkspaceState.hpp>

#include "book.hpp"
#include "shaders.hpp"

using Clock = std::chrono::steady_clock;
using Render::IFramebuffer;
using Render::GL::g_pHyprOpenGL;

inline HANDLE                PHANDLE     = nullptr;
static constexpr const char* DUO_VERSION = "2.2";

// ---------------------------------------------------------------- state ----
struct SPage {
    std::string       ws;
    SP<IFramebuffer> shot; // empty for the live page
};

struct SFold {
    PHLMONITORREF     monitor;
    duo::SBook<SPage> book;
    SP<IFramebuffer>  live; // this frame's screen, grabbed under the bars
    Clock::time_point last;
    bool              ending = false;
    UP<SEventLoopDoLaterLock> endLater;
    uint32_t          key  = 0; // the key that asked for this turn, 0 = none (mouse, script)
    Clock::time_point keyAt;    // when it went down
    double            slow = 1; // eases between 1 and the hold factor
    bool              pointerHeld = false, pointerHidden = false;
    bool              swiping = false; // driven 1:1 by trackpad gesture; spring stays paused
};

// Hold the workspace key and the page turns in slow motion; let go and it picks up again.
static constexpr uint32_t          MODIFIERS[] = {29, 97, 42, 54, 56, 100, 125, 126}; // ctrl shift alt super
static constexpr double            TAP         = 0.14; // seconds: shorter is a tap
static constexpr double            KEY_RECENT  = 0.4;  // Super+N goes through a script, so it arrives a little late
static constexpr double            SLOW_EASE   = 0.07;
static std::unordered_set<uint32_t> g_down;
static uint32_t                    g_lastKey = 0;
static Clock::time_point           g_lastKeyAt;

static double since(Clock::time_point t) {
    return std::chrono::duration<double>(Clock::now() - t).count();
}

static void onKey(const IKeyboard::SKeyEvent& e) {
    if (std::ranges::contains(MODIFIERS, e.keycode))
        return;
    if (e.state == WL_KEYBOARD_KEY_STATE_PRESSED) {
        g_down.insert(e.keycode);
        g_lastKey   = e.keycode;
        g_lastKeyAt = Clock::now();
    } else
        g_down.erase(e.keycode);
}

struct SProgram {
    SP<CShader>                            shader;
    std::unordered_map<std::string, GLint> loc;
    GLint                                  at(const char* n) {
        const auto IT = loc.find(n);
        return IT != loc.end() ? IT->second : (loc[n] = glGetUniformLocation(shader->program(), n));
    }
};

static std::map<MONITORID, SP<SFold>>       g_folds;
static std::map<MONITORID, PHLWORKSPACEREF> g_shown; // what each monitor showed in its last frame
static duo::STuning                         g_tuning;
static bool                                 g_enabled  = true;
static bool                                 g_broken   = false; // shader failed: stay out of the way
static bool                                 g_inShoot  = false; // recursion guard for shoot()
static bool                                 g_suppressWsHook = false; // set while gesture commit changes ws
static double                               g_radius   = 14;    // Theme.frameRadius; verticalshell-duo-load passes the configured one
static size_t                               g_pages    = 2;     // page turns in the air at once
static double                               g_scrub    = -1;
static double                               g_bend     = 1;     // size of the curve at the spine, 0 = sharp fold (the cheaper one)
static constexpr double                     BEND_SIZE  = 0.17;  // half the bend, in half widths of the screen
static uint64_t                             g_turns    = 0;
static SProgram                             g_base, g_leaf, g_curve;
static SP<IPC::Socket1::SCommand>                  g_cmd;
static std::vector<CHyprSignalListener>     g_listeners;

static std::string offFile() {
    const char* home = std::getenv("HOME");
    return home ? std::string(home) + "/.local/state/verticalshell/duo-off" : "";
}

static bool animationsOn() {
    static auto PANIM = CConfigValue<Config::INTEGER>("animations:enabled");
    return *PANIM;
}

static GLuint fbId(const SP<IFramebuffer>& fb) {
    auto* gl = dynamic_cast<Render::GL::CGLFramebuffer*>(fb.get());
    return gl ? gl->getFBID() : 0;
}

static void mipmaps(const SP<IFramebuffer>& fb) {
    const auto TEX = fb ? fb->getTexture() : nullptr;
    if (!TEX || !TEX->m_texID)
        return;
    glBindTexture(GL_TEXTURE_2D, TEX->m_texID);
    glGenerateMipmap(GL_TEXTURE_2D);
    TEX->setTexParameter(GL_TEXTURE_MIN_FILTER, GL_LINEAR_MIPMAP_LINEAR);
    TEX->setTexParameter(GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    TEX->setTexParameter(GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    TEX->setTexParameter(GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glBindTexture(GL_TEXTURE_2D, 0);
}

// A full-screen texture costs extra the first time its mipmaps are built (10 to 15 ms measured on NVIDIA),
// right when the key goes down. So each monitor keeps a few warm between folds. With g_pages turns in the air
// there are at most g_pages snapshots plus one more: the live grab, or the snapshot being taken. So
// g_pages + 1 buffers are enough and nothing is allocated mid turn. With mipmaps one is about 6 MB at
// 768p and 11 MB at 1080p: about 50 MB for both screens at 2 pages, 33 MB at 1.
static std::map<MONITORID, std::vector<SP<IFramebuffer>>> g_pool;

static size_t poolKeep() {
    return g_pages + 1;
}

static SP<IFramebuffer> borrowFB(PHLMONITOR mon) {
    auto& P = g_pool[mon->m_id];
    std::erase_if(P, [&](const auto& fb) { return fb->m_size != mon->m_pixelSize; });
    for (const auto& fb : P) {
        if (fb.strongRef() == 1)
            return fb;
    }
    auto fb = g_pHyprRenderer->createFB("duo page");
    if (!fb)
        return nullptr;
    fb->alloc(mon->m_pixelSize.x, mon->m_pixelSize.y, DRM_FORMAT_ABGR8888);
    if (!fb->isAllocated() || !fb->getTexture())
        return nullptr;
    P.push_back(fb);
    return fb;
}

static void trimPool(MONITORID id, size_t keep) {
    const auto IT = g_pool.find(id);
    if (IT == g_pool.end())
        return;
    auto& P = IT->second;
    for (size_t i = P.size(); i-- > 0 && P.size() > keep;) {
        if (P[i].strongRef() == 1)
            P.erase(P.begin() + i);
    }
}

static bool buildPrograms() {
    if (g_base.shader && g_leaf.shader && g_curve.shader)
        return true;
    if (g_broken)
        return false;
    auto base = makeShared<CShader>(), leaf = makeShared<CShader>(), curve = makeShared<CShader>();
    if (!base->createProgram(duo::VERT, duo::FRAG_BASE, true, true) || !leaf->createProgram(duo::VERT, duo::FRAG_LEAF, true, true) ||
        !curve->createProgram(duo::VERT, duo::FRAG_BEND, true, true)) {
        g_broken = true;
        HyprlandAPI::addNotification(PHANDLE, "[duo] shader failed to compile, workspace fold is off (see hyprland.log)", CHyprColor{1.0, 0.35, 0.35, 1.0}, 6000);
        return false;
    }
    g_base = {base, {}};
    g_leaf = {leaf, {}};
    g_curve = {curve, {}};
    return true;
}

// -------------------------------------------------------------- snapshot ----
// The screen as it looked with the workspace being left: wallpaper, windows, scratchpads, bars.
static SP<IFramebuffer> shoot(PHLMONITOR mon, PHLWORKSPACE ws, PHLWORKSPACE incoming) {
    auto* R = g_pHyprRenderer.get();
    if (!mon->m_output || mon->m_pixelSize.x < 1 || mon->m_pixelSize.y < 1)
        return nullptr;

    g_pHyprOpenGL->makeEGLCurrent();
    const auto FB = borrowFB(mon);
    if (!FB)
        return nullptr;
    FB->setImageDescription(mon->workBufferImageDescription());

    // for this one render the target workspace is the visible one, un-offset
    const bool     INVIS = incoming && incoming->visible(), WASVIS = ws && ws->visible(), WASFORCED = ws && ws->m_forceRendering;
    const Vector2D WSOFF = ws ? ws->m_renderOffset->value() : Vector2D{0, 0};
    const float    WSALP = ws ? ws->m_alpha->value() : 1.F;
    if (incoming)
        incoming->setVisible(false);
    if (ws) {
        ws->setVisible(true);
        ws->m_forceRendering = true;
        ws->m_renderOffset->setValueAndWarp(Vector2D{0, 0});
        ws->m_alpha->setValueAndWarp(1.F);
    }

    const auto NOW = Time::steadyNow();
    CRegion    all{0, 0, mon->m_transformedSize.x, mon->m_transformedSize.y};
    // Avoid beginFullFakeRender's simple=true and keep m_renderingSnapshot clear so Hyprland runs pre-blur & window blur.
    const bool WAS_SHOOT = std::exchange(g_inShoot, true);
    const bool OK        = R->beginRender(mon, all, Render::RENDER_MODE_FULL_FAKE, {}, FB, false);
    if (OK) {
        auto& ctx = R->context();
        R->draw(ctx, CClearPassElement::SClearData{CHyprColor(0, 0, 0, 1)});
        R->startRenderPass(ctx);

        const auto LAYERS = [&](size_t level) { // layer-shell: background, bottom, top, overlay
            for (const auto& ls : mon->m_layerSurfaceLayers[level]) {
                if (const auto LS = ls.lock(); LS)
                    R->renderLayer(ctx, LS, mon, NOW);
            }
        };
        R->renderBackground(ctx, mon);
        LAYERS(0);
        LAYERS(1);
        Render::IHyprRenderer::addPassElement(ctx, makeUnique<CPreBlurElement>());

        const auto WINDOWS = [&](PHLWORKSPACE w) {
            if (Fullscreen::controller()->hasFullscreen(w))
                R->renderWorkspaceWindowsFullscreen(ctx, mon, w, NOW);
            else
                R->renderWorkspaceWindows(ctx, mon, w, NOW);
        };
        if (ws)
            WINDOWS(ws);
        if (mon->m_activeSpecialWorkspace)
            WINDOWS(mon->m_activeSpecialWorkspace);
        for (const auto& w : Desktop::windowState()->windows()) {
            if (w && w->mapped() && !w->isHidden() && (w->m_state & Desktop::View::WINDOW_STATE_PINNED) && w->isFloating() && R->shouldRenderWindow(w, mon))
                R->renderWindow(ctx, w, mon, w->presentation().renderPresentation(), NOW, true, Render::RENDER_PASS_ALL);
        }
        LAYERS(2);
        LAYERS(3);

        R->endRender();
    }
    g_inShoot = WAS_SHOOT;

    if (incoming)
        incoming->setVisible(INVIS);
    if (ws) {
        ws->setVisible(WASVIS);
        ws->m_forceRendering = WASFORCED;
        ws->m_renderOffset->setValueAndWarp(WSOFF);
        ws->m_alpha->setValueAndWarp(WSALP);
    }

    if (!OK) // never show what an earlier turn left in the buffer
        return nullptr;
    g_pHyprOpenGL->makeEGLCurrent();
    mipmaps(FB);
    return FB;
}

// --------------------------------------------------------- render element ----
static std::array<float, 9> columns(std::array<double, 9> rows) {
    std::array<float, 9> m;
    for (int r = 0; r < 3; ++r)
        for (int c = 0; c < 3; ++c)
            m[c * 3 + r] = sc<float>(rows[r * 3 + c]);
    return m;
}

#ifdef DUO_PACE // make CXXFLAGS="-O2 -DDUO_PACE": missed frames while folding, in `duo profile`
static int    g_nPace = 0, g_nLate = 0;
static double g_paceMax = 0, g_paceShot = 0;
#endif
#ifdef DUO_PROFILE // make CXXFLAGS="-O2 -DDUO_PROFILE": blocking GPU timings in `duo status`
static double g_msFold = 0, g_msFoldMax = 0, g_msShot = 0;
static int    g_nFold = 0;
static void   profile(double ms) {
    g_msFold += ms;
    g_msFoldMax = std::max(g_msFoldMax, ms);
    ++g_nFold;
}
#endif

class CFoldElement : public IPassElement {
  public:
    CFoldElement(SP<SFold> fold) : m_fold(fold) {}
    virtual ~CFoldElement() = default;

    virtual std::vector<UP<IPassElement>> draw(Render::CRenderContext& ctx) override {
#ifdef DUO_PROFILE
        glFinish();
        const auto   T0 = Clock::now();
        render(ctx);
        glFinish();
        profile(std::chrono::duration<double, std::milli>(Clock::now() - T0).count());
#else
        render(ctx);
#endif
        return {};
    }
    virtual bool needsLiveBlur(Render::CRenderContext&) override {
        return false;
    }
    virtual bool needsPrecomputeBlur(Render::CRenderContext&) override {
        return false;
    }
    virtual const char* passName() override {
        return "CDuoFoldElement";
    }
    virtual ePassElementType type() override {
        return EK_CUSTOM;
    }
    virtual bool undiscardable(Render::CRenderContext&) override {
        return true;
    }
    // the fold moves pixels that sit under opaque bars into view, so nothing below may be culled
    virtual bool disableSimplification(Render::CRenderContext&) override {
        return true;
    }

  private:
    SP<SFold> m_fold;

    void      render(Render::CRenderContext& ctx);
};


void CFoldElement::render(Render::CRenderContext& ctx) {
    const auto MON = m_fold->monitor.lock();
    auto&      B   = m_fold->book;
    const auto CUR = ctx.m_data.currentFB;
    if (!MON || !CUR || !fbId(CUR) || B.pages.empty() || B.live >= B.pages.size() || !buildPrograms())
        return;

    const int  FW = sc<int>(MON->m_pixelSize.x), FH = sc<int>(MON->m_pixelSize.y);
    const auto T = MON->m_transformedSize;

    g_pHyprOpenGL->setCapStatus(GL_SCISSOR_TEST, false);
    glDisable(GL_SCISSOR_TEST);
    glDisable(GL_STENCIL_TEST);

    // ---- geometry. n = framebuffer pixel, l = layout pixel (rotated screens differ), b = book space
    const auto TR    = Math::wlTransformToHyprutils(Math::invertTransform(MON->m_transform));
    const auto NATIVE = [&](double x, double y) {
        CBox p{x, y, 0, 0};
        p.transform(TR, T.x, T.y);
        return Vector2D{p.x, p.y};
    };
    const auto O = NATIVE(0, 0), EX = (NATIVE(T.x, 0) - O) / T.x, EY = (NATIVE(0, T.y) - O) / T.y;
    const bool TALL = T.y > T.x; // portrait: the spine lies across, like a flip phone
    const auto BX = TALL ? EY : EX, BY = TALL ? EX : EY;
    const double HW = (TALL ? T.y : T.x) / 2.0, HH = (TALL ? T.x : T.y) / 2.0;
    const auto   C = O + EX * (T.x / 2.0) + EY * (T.y / 2.0);

    // axes are unit and orthogonal, so the inverse is the transpose
    const auto TOBOOK = columns({BX.x, BX.y, -(BX.x * C.x + BX.y * C.y), BY.x, BY.y, -(BY.x * C.x + BY.y * C.y), 0, 0, 1});
    const auto TOUV   = columns({BX.x / FW, BY.x / FW, C.x / FW, BX.y / FH, BY.y / FH, C.y / FH, 0, 0, 1});

    constexpr double DIST = 4.0, THICK = 0.018; // eye to screen, slab thickness at the free edge, in half widths
    const auto       SMOOTH = [](double a, double b, double x) {
        x = std::clamp((x - a) / (b - a), 0.0, 1.0);
        return x * x * (3 - 2 * x);
    };

    // a rectangle in book space, as framebuffer pixels: x0 y0 x1 y1
    const auto RECT = [&](double x0, double x1) {
        const auto P0 = C + BX * x0 - BY * HH, P1 = C + BX * x1 + BY * HH;
        return std::array<double, 4>{std::min(P0.x, P1.x), std::min(P0.y, P1.y), std::max(P0.x, P1.x), std::max(P0.y, P1.y)};
    };

    // ---- the leaves
    struct SLeaf {
        float  theta = 0;
        double wedge = 0;
        int    side  = 0; // the face that looks at us
        size_t page  = 0; // and the page on it
    };
    const size_t         N = std::min<size_t>(B.leaves.size(), 8); // never above g_pages, 8 is the shader's array
    std::array<SLeaf, 8> leaves;
    float                thetas[8]{};
    bool                 liveOnBend = false, liveOnLeft = false, liveOnRight = false; // halves of the live page that are up in the air
    for (size_t k = 0; k < N; ++k) {
        auto& L = leaves[k];
        L.theta = thetas[k] = sc<float>(M_PI * B.leaves[k].x);
        L.wedge             = 0.5 * THICK * SMOOTH(0.0, 0.35, std::sin(L.theta));
        const double CS = std::cos(L.theta), SN = std::sin(L.theta) * L.wedge;
        L.side = CS > SN ? 1 : (CS < -SN ? -1 : 0);
        L.page = L.side < 0 ? k + 1 : k;
        if (L.side && L.page == B.live)
            (L.side > 0 ? liveOnRight : liveOnLeft) = true;
    }

    // ---- the bends: every page is one sheet with two wings. The page the eye looks into (LEFT = leaves on the left
    // pile) is in front of everything at the spine; another one only peeks out past a leaf that almost stands.
    const double BEND = BEND_SIZE * g_bend;
    size_t       LEFT = 0;
    while (LEFT < N && thetas[LEFT] >= M_PI / 2)
        ++LEFT;
    struct SBend {
        double left = M_PI, right = 0, x0 = 0, x1 = 0;
        bool   shown = false;
    };
    std::array<SBend, 9> bends;
    const auto           ONSCREEN = [&](double r, double th) { return r * HW * std::cos(th) / (1 - r * std::sin(th) / DIST); };
    for (size_t i = 0; BEND > 0 && N > 0 && i <= N; ++i) {
        auto& P = bends[i];
        P.left  = i > 0 ? leaves[i - 1].theta - std::atan(leaves[i - 1].wedge) : M_PI;
        P.right = i < N ? leaves[i].theta + std::atan(leaves[i].wedge) : 0;
        if (P.left - P.right < 0.02)
            continue;
        const double A = ONSCREEN(BEND, P.left), Z = ONSCREEN(BEND, P.right);
        P.x0 = std::min({A, Z, 0.0}) - 2;
        P.x1 = std::max({A, Z, 0.0}) + 2;
        // behind a leaf: does it reach past that leaf's free edge?
        P.shown = i == LEFT || (i > LEFT ? Z > ONSCREEN(1, leaves[i - 1].theta) - 4 : A < ONSCREEN(1, leaves[i].theta) + 4);
        if (P.shown && i == B.live)
            liveOnBend = true;
    }

    // ---- grab the live page. Blit the full frame so mipmaps never pull stale data from earlier turns.
    auto& LIVE = m_fold->live;
    if (liveOnLeft || liveOnRight || liveOnBend) {
        if (!LIVE || LIVE->m_size != MON->m_pixelSize) {
            LIVE = borrowFB(MON);
            if (!LIVE)
                return;
        }
        glBindFramebuffer(GL_READ_FRAMEBUFFER, fbId(CUR));
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, fbId(LIVE));
        glBlitFramebuffer(0, 0, FW, FH, 0, 0, FW, FH, GL_COLOR_BUFFER_BIT, GL_NEAREST);
        glActiveTexture(GL_TEXTURE0);
        mipmaps(LIVE);
    }
    glBindFramebuffer(GL_FRAMEBUFFER, fbId(CUR));
    g_pHyprOpenGL->setViewport(0, 0, FW, FH);

    const auto BIND = [&](SProgram& P, size_t i) {
        const auto& FB = i == B.live || !B.pages[i].shot ? LIVE : B.pages[i].shot;
        glActiveTexture(GL_TEXTURE0);
        glBindTexture(GL_TEXTURE_2D, FB ? FB->getTexture()->m_texID : 0);
        glUniform1i(P.at("uPage"), 0);
    };
    const auto USE = [&](SProgram& P) {
        g_pHyprOpenGL->useShader(P.shader);
        glUniformMatrix3fv(P.at("uToBook"), 1, GL_FALSE, TOBOOK.data());
        glUniformMatrix3fv(P.at("uToUV"), 1, GL_FALSE, TOUV.data());
        glUniform2f(P.at("uHalf"), HW, HH);
        glUniform1f(P.at("uDist"), HW * DIST);
        glBindVertexArray(P.shader->getUniformLocation(SHADER_SHADER_VAO));
    };
    const auto DRAW = [&](SProgram& P, double x0, double x1) {
        const auto R = RECT(x0, x1);
        glUniform4f(P.at("uRect"), R[0] / FW * 2 - 1, R[1] / FH * 2 - 1, R[2] / FW * 2 - 1, R[3] / FH * 2 - 1);
        glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    };

    // ---- what the front curve and the leaves cover for certain, on both sides of the spine: not drawn below them.
    // A quarter less work on a small GPU for the same picture. SAFE keeps clear of soft edges.
    const auto       RADIUS = [&](const SLeaf& L) { return g_radius * MON->m_scale * std::clamp(std::sin(L.theta) / 0.2, 0.0, 1.0); }; // the screen frame's corner
    constexpr double SAFE   = 4;
    const auto&      FRONT  = bends[LEFT];
    const double     CURVEL = FRONT.shown ? std::min(ONSCREEN(BEND, FRONT.left) + SAFE, 0.0) : 0;
    const double     CURVER = FRONT.shown ? std::max(ONSCREEN(BEND, FRONT.right) - SAFE, 0.0) : 0;
    double           coverL = CURVEL, coverR = CURVER;
    for (size_t k = 0; k < N; ++k) {
        const auto& L = leaves[k];
        if (!L.side)
            continue;
        const double E = ONSCREEN(std::max(0.0, 1 - RADIUS(L) / HW), L.theta + L.side * std::atan(L.wedge));
        if (L.side > 0)
            coverR = std::max(coverR, E - SAFE);
        else
            coverL = std::min(coverL, E + SAFE);
    }

    // ---- the open pages
    USE(g_base);
    glUniform1fv(g_base.at("uThetas[0]"), 8, thetas);
    glUniform1i(g_base.at("uLeaves"), sc<GLint>(N));
    for (const bool RIGHT : {false, true}) {
        const size_t PAGE = RIGHT ? B.pages.size() - 1 : 0;
        const bool   LIT  = PAGE == B.live;
        double       from = 0; // the live page needs only the shadow, and that starts under the leaf's free edge
        if (LIT) {
            from = 1;
            for (size_t k = 0; k < N; ++k)
                from = std::min(from, std::cos(RIGHT ? thetas[k] : M_PI - thetas[k]));
            from = std::max(from, 0.0);
            if (from >= 1)
                continue;
        } else
            BIND(g_base, PAGE);
        g_pHyprRenderer->blend(LIT);
        glUniform1f(g_base.at("uShadowOnly"), LIT ? 1.F : 0.F);
        const double X0 = RIGHT ? std::max(from * HW, coverR) : -HW, X1 = RIGHT ? HW : std::min(-from * HW, coverL);
        if (X1 > X0)
            DRAW(g_base, X0, X1);
    }

    // ---- the leaves: right pile from the bottom up, then the left pile from the bottom up
    g_pHyprRenderer->blend(true);
    const auto LEAF = [&](size_t k) {
        const auto& L = leaves[k];
        USE(g_leaf);
        BIND(g_leaf, L.page);
        glUniform1f(g_leaf.at("uBend"), BEND);
        glUniform1f(g_leaf.at("uSide"), L.side);
        glUniform1f(g_leaf.at("uTheta"), L.theta);
        glUniform1f(g_leaf.at("uWedge"), L.wedge);
        glUniform1f(g_leaf.at("uRadius"), RADIUS(L));
        // the flap covers a band from the spine to its free edge; draw no more than that
        const double X = HW * std::cos(L.theta), Z = HW * std::sin(L.theta), TH = HW * THICK;
        const double EDGE = X * DIST * HW / (DIST * HW - Z - TH), PAD = TH * 1.5 + 3;
        // while a face shows, the spine is a hard border on a whole pixel: nothing is drawn across it
        const double IN = L.side > 0 && k == LEFT ? CURVER : (L.side < 0 && k + 1 == LEFT ? CURVEL : 0); // under the front curve
        DRAW(g_leaf, L.side > 0 ? IN : std::min(EDGE, 0.0) - PAD, L.side < 0 ? IN : std::max(EDGE, 0.0) + PAD);
    };
    const auto CURVE = [&](size_t i) {
        const auto& P = bends[i];
        if (!P.shown)
            return;
        USE(g_curve);
        BIND(g_curve, i);
        glUniform1f(g_curve.at("uBend"), BEND);
        glUniform2f(g_curve.at("uWings"), P.left, P.right);
        DRAW(g_curve, P.x0, P.x1);
    };
    for (size_t k = N; k-- > LEFT;) {
        CURVE(k + 1);
        LEAF(k);
    }
    for (size_t k = 0; k < LEFT; ++k) {
        CURVE(k);
        LEAF(k);
    }
    CURVE(LEFT);

    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, 0);
    glBindVertexArray(0);
    CUR->bind();
}

// ------------------------------------------------------------- lifecycle ----
static void endFold(MONITORID id) {
    const auto IT = g_folds.find(id);
    if (IT == g_folds.end())
        return;
    const auto MON = IT->second->monitor.lock();
    if (IT->second->pointerHeld)
        g_pHyprRenderer->m_cursorHidden = IT->second->pointerHidden;
    g_pHyprOpenGL->makeEGLCurrent();
    g_folds.erase(IT);
    trimPool(id, poolKeep());
    if (MON)
        g_pHyprRenderer->damageMonitor(MON);
}

// shaders compiled and buffers in place before the first key press
static void warmUp(PHLMONITOR mon) {
    if (!g_enabled || !animationsOn() || !mon || mon->isMirror() || mon->m_pixelSize.x < 1 || mon->m_pixelSize.y < 1)
        return;
    g_pHyprOpenGL->makeEGLCurrent();
    buildPrograms();
    std::vector<SP<IFramebuffer>> held;
    for (size_t i = 0; i < poolKeep(); ++i) {
        held.push_back(borrowFB(mon));
        if (held.back())
            mipmaps(held.back());
    }
}

// locks: dropped on unload, so no callback can fire into code that is gone
static UP<SEventLoopDoLaterLock> g_warmLater;

// no fold wanted (off, or animations disabled): give the memory back
static void coolDown() {
    while (!g_folds.empty())
        endFold(g_folds.begin()->first);
    if (!g_pool.empty()) {
        g_pHyprOpenGL->makeEGLCurrent();
        g_pool.clear();
    }
}

static void warmUpSoon() {
    g_warmLater = g_pEventLoopManager->doLaterLock([] {
        if (!g_enabled || !animationsOn())
            return coolDown();
        g_pHyprOpenGL->makeEGLCurrent();
        for (const auto& [id, p] : g_pool)
            trimPool(id, poolKeep());
        for (const auto& m : State::monitorState()->monitors())
            warmUp(m);
    });
}

static void onWorkspace(PHLWORKSPACE ws) {
    if (g_suppressWsHook)
        return;
    if (!ws || (ws->type() == Workspace::eWorkspaceType::SPECIAL))
        return;
    const auto MON = ws->m_monitor.lock();
    if (!MON || MON->m_activeWorkspace != ws)
        return;

    const auto IT    = g_shown.find(MON->m_id);
    const auto OLD   = IT != g_shown.end() ? IT->second.lock() : nullptr;
    g_shown[MON->m_id] = ws;

    if (OLD == ws)
        return;
    if (!g_enabled || !animationsOn()) {
        coolDown();
        return;
    }
    if (g_broken || !OLD || OLD->m_monitor != MON || MON->isMirror() || !MON->m_dpmsStatus || g_pSessionLockManager->isSessionLocked()) {
        endFold(MON->m_id); // a fold still in the air would show the wrong page now
        return;
    }

    // Hyprland has just set up its slide; the side it comes from is the direction (wrap-around included)
    const auto FROM = ws->m_renderOffset->value();
    const auto ID = ws->numberedID(), OLD_ID = OLD->numberedID();
    const auto SELECTOR = Workspace::selector(*ws), OLD_SELECTOR = Workspace::selector(*OLD);
    bool forward = ID != OLD_ID ? ID > OLD_ID : SELECTOR > OLD_SELECTOR;
    if (std::abs(FROM.x) + std::abs(FROM.y) > 1)
        forward = FROM.x + FROM.y > 0;

    ws->m_renderOffset->setValueAndWarp(Vector2D{0, 0});
    ws->m_alpha->setValueAndWarp(1.F);
    OLD->m_renderOffset->setValueAndWarp(Vector2D{0, 0});
    OLD->m_alpha->setValueAndWarp(1.F);

#ifdef DUO_PROFILE
    const auto T0 = Clock::now();
#endif
#ifdef DUO_PACE
    const auto P0 = Clock::now();
#endif
    // the live grab is redone every frame: hand its buffer back so the snapshot needs no extra one
    if (const auto I = g_folds.find(MON->m_id); I != g_folds.end())
        I->second->live.reset();
    const auto SHOT = shoot(MON, OLD, ws);
#ifdef DUO_PACE
    g_paceShot = std::max(g_paceShot, since(P0) * 1000);
#endif
#ifdef DUO_PROFILE
    glFinish();
    g_msShot = std::chrono::duration<double, std::milli>(Clock::now() - T0).count();
#endif
    if (!SHOT) {
        endFold(MON->m_id);
        return;
    }

    auto& F = g_folds[MON->m_id];
    if (!F) {
        F          = makeShared<SFold>();
        F->monitor = MON;
        F->last    = Clock::now();
        F->book.pages.push_back({OLD_SELECTOR, nullptr});
    }
    F->ending                        = false;
    F->key                           = since(g_lastKeyAt) < KEY_RECENT ? g_lastKey : 0;
    F->keyAt                         = g_lastKeyAt;
    auto& B                          = F->book;
    B.pages[B.live].ws               = OLD_SELECTOR;
    B.pages[B.live].shot             = SHOT;
    B.turnTo(SPage{SELECTOR, nullptr}, forward, g_pages, [](const SPage& a, const SPage& b) { return a.ws == b.ws; });
    B.pages[B.live].shot.reset(); // the live page is drawn from the screen; a page come back to still held its old picture
    ++g_turns;

    g_pHyprRenderer->damageMonitor(MON);
}

static void onStage(const Event::SRenderStageEvent& event) {
    const auto stage = event.stage;
    if ((stage != RENDER_POST_WINDOWS && stage != RENDER_LAST_MOMENT) || !event.context || !event.monitor)
        return;
    auto& ctx = event.context->get();
    if (g_inShoot || ctx.m_renderingSnapshot || ctx.m_mode != Render::RENDER_MODE_NORMAL)
        return;
    const auto& MON = event.monitor;

    const auto IT = g_folds.find(MON->m_id);
    if (IT == g_folds.end())
        return;
    const auto F = IT->second;

    // a software pointer must not end up in the page: hold it back, draw it ourselves at the end
    if (stage == RENDER_POST_WINDOWS) {
        F->pointerHidden                  = g_pHyprRenderer->m_cursorHidden;
        F->pointerHeld                    = true;
        g_pHyprRenderer->m_cursorHidden = true;
        return;
    }
    if (F->pointerHeld)
        g_pHyprRenderer->m_cursorHidden = F->pointerHidden;

    const auto   NOW = Clock::now();
    const double DT  = std::chrono::duration<double>(NOW - F->last).count();
    F->last          = NOW;
#ifdef DUO_PACE
    ++g_nPace;
    g_nLate += DT > 1.5 / MON->m_refreshRate;
    g_paceMax = std::max(g_paceMax, DT * 1000);
#endif

    bool going = true;
    if (g_scrub >= 0) {
        for (auto& l : F->book.leaves)
            l = {g_scrub, 0};
    } else if (F->swiping) {
        going = true; // leaf position is driven 1:1 by CDuoSwipeGesture
    } else {
        const bool HELD = F->key && g_down.contains(F->key) && since(F->keyAt) > TAP && F->book.airborne();
        const double D  = std::min(DT, 0.05);
        F->slow += ((HELD ? g_tuning.hold : 1.0) - F->slow) * (1.0 - std::exp(-D / SLOW_EASE));
        going = DT < 0.6 && F->book.step(D * F->slow, g_tuning); // no frames for a while: the moment is gone
    }

    if (going)
        Render::IHyprRenderer::addPassElement(ctx, makeUnique<CFoldElement>(F));
    else if (!F->ending) {
        F->ending = true;
        F->endLater = g_pEventLoopManager->doLaterLock([id = MON->m_id, w = WP<SFold>(F)] {
            const auto X = w.lock();
            if (const auto I = g_folds.find(id); X && X->ending && I != g_folds.end() && I->second == X)
                endFold(id);
        });
    }
    if (std::exchange(F->pointerHeld, false) && g_pHyprRenderer->shouldRenderCursor())
        Pointer::mgr()->renderSoftwareCursorsFor(ctx, MON, Time::steadyNow(), ctx.m_data.damage);
    g_pHyprRenderer->damageMonitor(MON); // keep frames coming
}

// --------------------------------------------------------- trackpad swipe ----
// Replaces Hyprland's native CWorkspaceSwipeGesture while Duo is on so the fold follows the
// user's fingers 1:1 instead of running a horizontal slide until release.
static PHLWORKSPACE resolveNeighbor(PHLMONITOR mon, PHLWORKSPACE cur, bool forward, Workspace::WorkspaceIDContainer& outNewId) {
    outNewId = 0;
    if (!mon || !cur || cur->type() == Workspace::eWorkspaceType::SPECIAL)
        return nullptr;
    const auto CURID = cur->numberedID();
    if (!CURID)
        return nullptr;
    const auto ID = *CURID;
    static auto PCREATE = CConfigValue<Config::INTEGER>("gestures:workspace_swipe_create_new");
    static auto PUSER   = CConfigValue<Config::INTEGER>("gestures:workspace_swipe_use_r");

    // First look for the closest existing numbered workspace on this monitor in the swipe direction.
    PHLWORKSPACE                        best   = nullptr;
    Workspace::WorkspaceIDContainer     bestId = 0;
    for (const auto& wp : State::workspaceState()->workspaces()) {
        const auto w = wp.lock();
        if (!w || w == cur || w->type() == Workspace::eWorkspaceType::SPECIAL)
            continue;
        if (w->m_monitor.lock() != mon)
            continue;
        const auto WID = w->numberedID();
        if (!WID)
            continue;
        if (forward ? (*WID > ID && (!best || *WID < bestId)) : (*WID < ID && (!best || *WID > bestId))) {
            best   = w;
            bestId = *WID;
        }
    }

    if (*PUSER) {
        const auto WANTED = forward ? ID + 1 : (ID > 1 ? ID - 1 : 0);
        if (WANTED >= 1) {
            if (best && bestId == WANTED)
                return best;
            for (const auto& wp : State::workspaceState()->workspaces()) {
                const auto w = wp.lock();
                if (w && w->type() != Workspace::eWorkspaceType::SPECIAL && w->numberedID() == WANTED && w->m_monitor.lock() == mon)
                    return w;
            }
            // No workspace with that exact ID on this monitor: allow creating if empty slot or configured.
            bool taken = false;
            for (const auto& wp : State::workspaceState()->workspaces()) {
                const auto w = wp.lock();
                if (w && w->type() != Workspace::eWorkspaceType::SPECIAL && w->numberedID() == WANTED) {
                    taken = true;
                    break;
                }
            }
            if (!taken && *PCREATE) {
                outNewId = WANTED;
                return nullptr;
            }
        }
        return nullptr;
    }

    if (best)
        return best;
    if (forward && *PCREATE) {
        // Pick the lowest unused positive ID above ID.
        auto candidate = ID + 1;
        while (true) {
            bool taken = false;
            for (const auto& wp : State::workspaceState()->workspaces()) {
                const auto w = wp.lock();
                if (w && w->type() != Workspace::eWorkspaceType::SPECIAL && w->numberedID() == candidate) {
                    taken = true;
                    break;
                }
            }
            if (!taken)
                break;
            ++candidate;
        }
        outNewId = candidate;
    }
    return nullptr;
}

class CDuoSwipeGesture : public ITrackpadGesture {
  public:
    explicit CDuoSwipeGesture(UP<ITrackpadGesture> orig) : m_orig(std::move(orig)) {}

    UP<ITrackpadGesture> takeOriginal() {
        return std::move(m_orig);
    }

    bool isDirectionSensitive() override {
        return m_orig ? m_orig->isDirectionSensitive() : true;
    }

    void begin(const STrackpadGestureBegin& e) override {
        m_usingOrig = false;
        m_active    = false;
        m_total     = 0;
        m_vel       = 0;
        m_hasTarget = false;
        m_newId     = 0;
        m_mon.reset();
        m_startWs.reset();
        m_targetWs.reset();

        if (!e.swipe || !g_enabled || g_broken || !animationsOn() || g_pSessionLockManager->isSessionLocked()) {
            m_usingOrig = true;
            if (m_orig)
                m_orig->begin(e);
            return;
        }

        const auto MON = Desktop::focusState()->monitor();
        const auto WS  = MON ? MON->m_activeWorkspace : nullptr;
        if (!MON || !WS || WS->type() == Workspace::eWorkspaceType::SPECIAL || MON->isMirror() || !MON->m_dpmsStatus) {
            m_usingOrig = true;
            if (m_orig)
                m_orig->begin(e);
            return;
        }

        m_mon     = MON;
        m_startWs = WS;
        m_active  = true;
        m_lastAt  = Clock::now();
        applyDelta(e.swipe->delta.x * e.scale);
    }

    void update(const STrackpadGestureUpdate& e) override {
        if (m_usingOrig) {
            if (m_orig)
                m_orig->update(e);
            return;
        }
        if (!m_active || !e.swipe)
            return;
        applyDelta(e.swipe->delta.x * e.scale);
    }

    void end(const STrackpadGestureEnd& e) override {
        if (m_usingOrig) {
            m_usingOrig = false;
            if (m_orig)
                m_orig->end(e);
            return;
        }
        if (!m_active)
            return;
        m_active = false;

        const auto MON = m_mon.lock();
        const auto OLD = m_startWs.lock();
        if (!MON || !OLD)
            return;

        const auto IT = g_folds.find(MON->m_id);
        if (IT == g_folds.end())
            return;
        auto F = IT->second;
        if (!F)
            return;

        const double DIST     = swipeDist();
        const double PROG     = std::clamp(std::abs(m_total) / DIST, 0.0, 1.0);
        static auto  PCANCEL  = CConfigValue<Config::FLOAT>("gestures:workspace_swipe_cancel_ratio");
        const double RATIO    = std::clamp(sc<double>(*PCANCEL), 0.05, 0.95);
        const bool   CANCEL   = e.swipe && e.swipe->cancelled;
        const bool   COMMIT   = !CANCEL && m_hasTarget && (PROG >= RATIO || (PROG > 0.12 && m_vel > 0.8));

        F->swiping = false;
        F->last    = Clock::now();
        F->ending  = false;
        F->key     = 0;

        if (!COMMIT || F->book.pages.size() < 2 || F->book.leaves.empty()) {
            // Spring back to OLD with current finger velocity.
            if (!F->book.leaves.empty())
                F->book.leaves[0].v = m_forward ? -std::max(0.0, -m_vel) : std::max(0.0, -m_vel);
            g_pHyprRenderer->damageMonitor(MON);
            return;
        }

        PHLWORKSPACE TARGET = m_targetWs.lock();
        if (!TARGET && m_newId >= 1)
            TARGET = State::workspaceState()->createNumbered(Workspace::SWorkspaceNumberedID{m_newId}, MON);
        if (!TARGET || TARGET == OLD) {
            g_pHyprRenderer->damageMonitor(MON);
            return;
        }

        // Snapshot OLD while it is still active and blurred, then swap live to TARGET without a second fold.
        const auto OLD_SHOT = shoot(MON, OLD, TARGET);
        const bool WAS_SUP  = std::exchange(g_suppressWsHook, true);
        MON->changeWorkspace(TARGET);
        g_suppressWsHook = WAS_SUP;

        TARGET->m_renderOffset->setValueAndWarp(Vector2D{0, 0});
        TARGET->m_alpha->setValueAndWarp(1.F);
        OLD->m_renderOffset->setValueAndWarp(Vector2D{0, 0});
        OLD->m_alpha->setValueAndWarp(1.F);
        g_shown[MON->m_id] = TARGET;

        if (!OLD_SHOT) {
            endFold(MON->m_id);
            return;
        }

        const size_t OLD_IDX = m_forward ? 0 : 1;
        const size_t NEW_IDX = m_forward ? 1 : 0;
        F->book.pages[OLD_IDX].ws   = Workspace::selector(*OLD);
        F->book.pages[OLD_IDX].shot = OLD_SHOT;
        F->book.pages[NEW_IDX].ws   = Workspace::selector(*TARGET);
        F->book.pages[NEW_IDX].shot.reset();
        F->book.live                = NEW_IDX;
        F->book.leaves[0].v         = m_forward ? std::max(0.0, m_vel) : -std::max(0.0, m_vel);
        ++g_turns;

        g_pHyprRenderer->damageMonitor(MON);
    }

  private:
    static double swipeDist() {
        static auto PDIST = CConfigValue<Config::INTEGER>("gestures:workspace_swipe_distance");
        return std::max(50.0, sc<double>(*PDIST));
    }

    void applyDelta(double rawDx) {
        static auto PINVERT = CConfigValue<Config::INTEGER>("gestures:workspace_swipe_invert");
        const double DX     = (*PINVERT ? -rawDx : rawDx);
        const auto   NOW    = Clock::now();
        const double DT     = std::clamp(std::chrono::duration<double>(NOW - m_lastAt).count(), 0.001, 0.2);
        m_lastAt            = NOW;

        const double PREV_TOTAL = m_total;
        m_total += DX;
        const double DIST = swipeDist();
        const double INST = (std::abs(m_total) - std::abs(PREV_TOTAL)) / (DIST * DT);
        m_vel             = m_vel * 0.6 + INST * 0.4;

        const auto MON = m_mon.lock();
        const auto OLD = m_startWs.lock();
        if (!MON || !OLD)
            return;

        if (std::abs(m_total) < 1.0)
            return;

        const bool WANT_FORWARD = m_total > 0;
        if (!m_hasTarget || WANT_FORWARD != m_forward) {
            m_forward = WANT_FORWARD;
            m_newId   = 0;
            m_targetWs = resolveNeighbor(MON, OLD, m_forward, m_newId);
            auto TARGET = m_targetWs.lock();
            if (!TARGET && m_newId < 1) {
                m_hasTarget = false;
                endFold(MON->m_id);
                return;
            }
            const auto SHOT = shoot(MON, TARGET, OLD);
            if (!SHOT) {
                m_hasTarget = false;
                endFold(MON->m_id);
                return;
            }
            const auto OLD_SEL = Workspace::selector(*OLD);
            const auto NEW_SEL = TARGET ? Workspace::selector(*TARGET) : std::to_string(m_newId);

            auto& F = g_folds[MON->m_id];
            if (!F) {
                F          = makeShared<SFold>();
                F->monitor = MON;
            }
            F->swiping = true;
            F->ending  = false;
            F->last    = NOW;
            F->key     = 0;
            F->live.reset();
            F->book.pages.clear();
            F->book.leaves.clear();
            if (m_forward) {
                F->book.pages.push_back({OLD_SEL, nullptr});
                F->book.pages.push_back({NEW_SEL, SHOT});
                F->book.live = 0;
                F->book.leaves.push_back({0.0, 0.0});
            } else {
                F->book.pages.push_back({NEW_SEL, SHOT});
                F->book.pages.push_back({OLD_SEL, nullptr});
                F->book.live = 1;
                F->book.leaves.push_back({1.0, 0.0});
            }
            m_hasTarget = true;
        }

        const double PROG = std::clamp(std::abs(m_total) / DIST, 0.0, 0.995);
        if (const auto IT = g_folds.find(MON->m_id); IT != g_folds.end() && IT->second && !IT->second->book.leaves.empty()) {
            IT->second->book.leaves[0].x = m_forward ? PROG : (1.0 - PROG);
            IT->second->book.leaves[0].v = 0.0;
            IT->second->swiping          = true;
            IT->second->last             = NOW;
            g_pHyprRenderer->damageMonitor(MON);
        }
    }

    UP<ITrackpadGesture>            m_orig;
    bool                            m_usingOrig = false;
    bool                            m_active    = false;
    bool                            m_hasTarget = false;
    bool                            m_forward   = true;
    double                          m_total     = 0;
    double                          m_vel       = 0;
    Clock::time_point               m_lastAt;
    PHLMONITORREF                   m_mon;
    PHLWORKSPACEREF                 m_startWs;
    PHLWORKSPACEREF                 m_targetWs;
    Workspace::WorkspaceIDContainer m_newId = 0;
};

static std::vector<WP<CTrackpadGestures::SGestureData>> g_wrappedGestures;

static void wrapSwipeGestures() {
    std::erase_if(g_wrappedGestures, [](const auto& w) { return w.expired(); });
    if (!g_pTrackpadGestures)
        return;
    for (const auto& g : g_pTrackpadGestures->m_gestures) {
        if (!g || !g->gesture)
            continue;
        if (dynamic_cast<CDuoSwipeGesture*>(g->gesture.get()))
            continue;
        if (dynamic_cast<CWorkspaceSwipeGesture*>(g->gesture.get())) {
            g->gesture = makeUnique<CDuoSwipeGesture>(std::move(g->gesture));
            g_wrappedGestures.push_back(g);
        }
    }
}

static void unwrapSwipeGestures() {
    for (const auto& w : g_wrappedGestures) {
        const auto G = w.lock();
        if (!G || !G->gesture)
            continue;
        if (auto* duo = dynamic_cast<CDuoSwipeGesture*>(G->gesture.get())) {
            if (auto orig = duo->takeOriginal())
                G->gesture = std::move(orig);
        }
    }
    g_wrappedGestures.clear();
}

// -------------------------------------------------------------- hyprctl ----
static std::string onCommand(const IPC::Socket1::SRequest& request) {
    std::istringstream in(request.command);
    std::string        word, verb, arg;
    in >> word >> verb >> arg;

    const auto SET = [](bool on) {
        g_enabled = on;
        std::error_code ec;
        warmUpSoon(); // on: warm the buffers; off: free them
        if (on)
            std::filesystem::remove(offFile(), ec);
        else {
            std::filesystem::create_directories(std::filesystem::path(offFile()).parent_path(), ec);
            std::ofstream(offFile()) << "hyprctl duo on\n";
        }
        return std::string("ok ") + (on ? "on" : "off");
    };
    const auto NUM = [&]() -> std::optional<double> {
        try {
            return std::stod(arg);
        } catch (...) { return std::nullopt; }
    };

    if (verb == "on" || verb == "off")
        return SET(verb == "on");
    if (verb == "toggle")
        return SET(!g_enabled);
#ifdef DUO_PROFILE
    if (verb == "profile") {
        const auto S = std::format("ok fold avg {:.2f} ms, max {:.2f} ms over {} frames, last snapshot {:.2f} ms", g_nFold ? g_msFold / g_nFold : 0, g_msFoldMax, g_nFold, g_msShot);
        g_msFold = g_msFoldMax = g_nFold = 0;
        return S;
    }
#endif
#ifdef DUO_PACE
    if (verb == "profile") {
        const auto S = std::format("ok {} frames, {} late, longest gap {:.1f} ms, longest snapshot (cpu) {:.2f} ms", g_nPace, g_nLate, g_paceMax, g_paceShot);
        g_nPace = g_nLate = g_paceMax = g_paceShot = 0;
        return S;
    }
#endif
    if (verb == "status" || verb == "ping")
    {
        size_t buffers = 0;
        for (const auto& [id, p] : g_pool)
            buffers += p.size();
        return std::format("ok duo {}: {}{}, speed {:.2f}, radius {:.0f}, bend {:.2f}, pages {}, {} buffers, {} folding, {} turns so far", DUO_VERSION, g_enabled ? "on" : "off",
                           g_broken ? " (shader broken)" : "", g_tuning.speed, g_radius, g_bend, g_pages, buffers, g_folds.size(), g_turns);
    }
    if (verb == "speed") {
        if (arg.empty())
            return std::format("ok {:.2f}", g_tuning.speed);
        const auto V = NUM();
        if (!V || !std::isfinite(*V))
            return "error: speed needs a number";
        g_tuning.speed = std::clamp(*V, 0.05, 3.0);
        return std::format("ok speed {:.2f}", g_tuning.speed);
    }
    if (verb == "hold") {
        if (arg.empty())
            return std::format("ok {:.2f}", g_tuning.hold);
        const auto V = NUM();
        if (!V || !std::isfinite(*V))
            return "error: hold needs a number";
        g_tuning.hold = std::clamp(*V, 0.05, 1.0);
        return std::format("ok hold {:.2f}", g_tuning.hold);
    }
    if (verb == "radius") {
        if (arg.empty())
            return std::format("ok {:.0f}", g_radius);
        const auto V = NUM();
        if (!V || !std::isfinite(*V))
            return "error: radius needs a number";
        g_radius = std::clamp(*V, 0.0, 200.0);
        return std::format("ok radius {:.0f}", g_radius);
    }
    if (verb == "pages") {
        if (arg.empty())
            return std::format("ok {}", g_pages);
        if (arg != "1" && arg != "2")
            return "error: pages is 1 or 2";
        coolDown();
        g_pages = arg == "1" ? 1 : 2;
        warmUpSoon();
        return std::format("ok pages {}", g_pages);
    }
    if (verb == "bend") {
        if (arg.empty())
            return std::format("ok {:.2f}", g_bend);
        const auto V = NUM();
        if (!V || !std::isfinite(*V))
            return "error: bend needs a number, 0 = sharp fold";
        g_bend = std::clamp(*V, 0.0, 2.0);
        return std::format("ok bend {:.2f}", g_bend);
    }
    if (verb == "scrub") {
        const auto V = NUM();
        if (!V || !std::isfinite(*V))
            return "error: scrub needs 0..1";
        g_scrub = std::clamp(*V, 0.0, 1.0);
        return "ok";
    }
    if (verb == "release") {
        g_scrub = -1;
        return "ok";
    }
    return "usage: hyprctl duo status | on | off | toggle | speed [x] | hold [x] | bend [x] | radius [px] | pages [1|2] | scrub <0..1> | release";
}

// ---------------------------------------------------------------- entry ----
APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    PHANDLE = handle;

    // refuse to run if built against a different Hyprland (a mismatch can crash it)
    const std::string HASH = __hyprland_api_get_hash();
    if (HASH != __hyprland_api_get_client_hash()) {
        HyprlandAPI::addNotification(PHANDLE, "[duo] built for another Hyprland version: rebuild with hypr/duo/install.sh in your VerticalShell folder", CHyprColor{1.0, 0.35, 0.35, 1.0}, 8000);
        throw std::runtime_error("[duo] version mismatch");
    }

    std::error_code ec;
    g_enabled = !std::filesystem::exists(offFile(), ec);

    auto& E = Event::bus()->m_events;
    g_listeners.emplace_back(E.workspace.active.listen([](PHLWORKSPACE ws) { onWorkspace(ws); }));
    g_listeners.emplace_back(E.render.stage.listen(onStage));
    g_listeners.emplace_back(E.input.keyboard.key.listen([](IKeyboard::SKeyEvent e, Event::SCallbackInfo&) { onKey(e); }));
    // silent changes (monitor moves, startup) never fire `active`: remember what is really on screen
    g_listeners.emplace_back(E.render.preChecks.listen([](PHLMONITOR m) {
        if (!m)
            return;
        g_shown[m->m_id] = m->m_activeWorkspace;
        if (g_folds.contains(m->m_id))
            m->m_solitaryClient.reset(); // a fullscreen game would skip compositing, and the fold with it
    }));
    g_listeners.emplace_back(E.monitor.preRemoved.listen([](PHLMONITOR m) {
        if (!m)
            return;
        endFold(m->m_id);
        g_shown.erase(m->m_id);
        g_pHyprOpenGL->makeEGLCurrent();
        g_pool.erase(m->m_id);
    }));
    g_listeners.emplace_back(E.monitor.added.listen([](PHLMONITOR) { warmUpSoon(); }));
    g_listeners.emplace_back(E.config.reloaded.listen([] {
        wrapSwipeGestures();
        warmUpSoon();
    })); // animations may have been switched

    wrapSwipeGestures();

    for (const auto& m : State::monitorState()->monitors()) {
        if (m)
            g_shown[m->m_id] = m->m_activeWorkspace;
    }

    for (const auto& m : State::monitorState()->monitors())
        warmUp(m);

    g_cmd = HyprlandAPI::registerHyprCtlCommand(PHANDLE, IPC::Socket1::SCommand{
        .name = "duo",
        .match = IPC::Socket1::COMMAND_MATCH_PREFIX,
        .handler = onCommand,
    });
    return {"duo", "Workspace changes fold like a foldable phone", "VerticalShell", DUO_VERSION};
}

APICALL EXPORT void PLUGIN_EXIT() {
    unwrapSwipeGestures();
    g_listeners.clear();
    g_warmLater.reset();
    if (g_cmd)
        HyprlandAPI::unregisterHyprCtlCommand(PHANDLE, g_cmd);
    g_cmd.reset();
    g_pHyprRenderer->context().m_pass.removeAllOfType("CDuoFoldElement");
    if (g_pHyprOpenGL)
        g_pHyprOpenGL->makeEGLCurrent();
    for (const auto& [id, f] : g_folds) {
        if (f->pointerHeld)
            g_pHyprRenderer->m_cursorHidden = f->pointerHidden;
    }
    for (const auto& [id, f] : g_folds) {
        if (const auto M = f->monitor.lock(); M)
            g_pHyprRenderer->damageMonitor(M);
    }
    g_folds.clear();
    g_pool.clear();
    g_shown.clear();
    g_base = {};
    g_leaf = {};
    g_curve = {};
}
