#pragma once
// The book: pages (workspaces) bound at a spine, leaves (page turns) in flight between them.
// No Hyprland types in here.
//
// pages[0..n], leaves[0..n-1]. Leaf k carries the right half of page k on its front and the left
// half of page k+1 on its back. p = 0: lies on the right (page k shows), p = 1: lies on the left
// (page k+1 shows). Exactly one page is live (the active workspace); leaves before it fall left,
// leaves after it fall right. That is the whole state machine: turning back mid-flight only moves
// `live`, and the leaf swings back from wherever it is with the speed it has.

#include <algorithm>
#include <cmath>
#include <vector>

namespace duo {

struct SSpring {
    double x = 0, v = 0;
    void   step(double target, double omega, double zeta, double dt) {
        v += (omega * omega * (target - x) - 2.0 * zeta * omega * v) * dt;
        x += v * dt;
    }
};

struct STuning {
    double speed = 1.0;  // hyprctl duo speed; 1 = the default pace
    double hold  = 0.22; // slow motion while the workspace key stays down
    double omega = 6.8;  // critically damped, from standstill: eases in, swings through, lands softly
};

template <typename Page>
struct SBook {
    std::vector<Page>    pages;
    std::vector<SSpring> leaves;
    size_t               live = 0;

    static constexpr double LANDING = 0.03; // per second
    static constexpr double LANDED  = 0.1;  // a page this close to the table may be taken away unseen

    // maxLeaves: page turns in the air at once. When they are all taken and the oldest is still up, the
    // new workspace is printed on the newest leaf, which has hardly started, so nothing vanishes mid air.
    void turnTo(Page next, bool forward, size_t maxLeaves, auto&& same) {
        if (forward) {
            // already in the book ahead of us? then the pages just fall back over
            for (size_t i = live + 1; i < pages.size(); ++i) {
                if (same(pages[i], next)) {
                    live = i;
                    return;
                }
            }
            if (live + 1 < pages.size()) { // a leaf is still falling back: reuse it, print the new page on it
                pages.resize(live + 2);
                leaves.resize(live + 1);
                pages[++live] = std::move(next);
                return;
            }
            if (leaves.size() >= maxLeaves && !leaves.empty() && leaves.front().x < 1.0 - LANDED) {
                pages[live] = std::move(next);
                return;
            }
            pages.emplace_back(std::move(next));
            leaves.push_back({0.0, 0.0});
            ++live;
            while (leaves.size() > maxLeaves) {
                pages.erase(pages.begin());
                leaves.erase(leaves.begin());
                --live;
            }
        } else {
            for (size_t i = live; i-- > 0;) {
                if (same(pages[i], next)) {
                    live = i;
                    return;
                }
            }
            if (live > 0) {
                pages.erase(pages.begin(), pages.begin() + (live - 1));
                leaves.erase(leaves.begin(), leaves.begin() + (live - 1));
                live     = 0;
                pages[0] = std::move(next);
                return;
            }
            if (leaves.size() >= maxLeaves && !leaves.empty() && leaves.back().x > LANDED) {
                pages[0] = std::move(next);
                return;
            }
            pages.insert(pages.begin(), std::move(next));
            leaves.insert(leaves.begin(), {1.0, 0.0});
            while (leaves.size() > maxLeaves) {
                pages.pop_back();
                leaves.pop_back();
            }
        }
    }

    // is a page still really in the air, or only settling?
    bool airborne() const {
        for (size_t k = 0; k < leaves.size(); ++k) {
            if (std::abs((k < live ? 1.0 : 0.0) - leaves[k].x) > 0.04)
                return true;
        }
        return false;
    }

    // returns false once everything is flat and still
    bool step(double dt, const STuning& t) {
        dt *= t.speed;
        const int    N = std::clamp((int)std::ceil(dt / 0.002), 1, 64);
        const double h = dt / N;
        for (int i = 0; i < N; ++i) {
            // more pages in the air = quicker hands
            const double OMEGA = t.omega * (1.0 + 0.16 * (leaves.empty() ? 0 : leaves.size() - 1));
            for (size_t k = 0; k < leaves.size(); ++k) {
                auto&        L      = leaves[k];
                const double TARGET = k < live ? 1.0 : 0.0;
                L.step(TARGET, OMEGA, 1.0, h);
                // a spring never quite arrives; close the last hair so the page lands flat instead of snapping
                if (const double D = TARGET - L.x; std::abs(D) < 0.01)
                    L.x += std::copysign(std::min(std::abs(D), LANDING * h), D);
                if (L.x < 0 || L.x > 1) { // it hits the table
                    L.x = std::clamp(L.x, 0.0, 1.0);
                    L.v = 0;
                }
                if (k > 0 && L.x > leaves[k - 1].x) // pages never pass through each other
                    L.x = leaves[k - 1].x;
            }
        }
        prune();
        return !leaves.empty();
    }

    void prune() {
        while (!leaves.empty() && live > 0 && leaves.front().x > 0.9998 && std::abs(leaves.front().v) < 0.03) {
            leaves.erase(leaves.begin());
            pages.erase(pages.begin());
            --live;
        }
        while (!leaves.empty() && live < leaves.size() && leaves.back().x < 0.0002 && std::abs(leaves.back().v) < 0.03) {
            leaves.pop_back();
            pages.pop_back();
        }
    }
};

}
