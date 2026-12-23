// Draws the picture behind the disk image window: a wall of loudspeakers printed in dots, with the two icons mounted
// in it. Finder writes the names "Router" and "Applications" in near black, so they get two pieces of studio tape.
// Writes DiskImageBackground.png and DiskImageBackground@2x.png to Packaging, or to the folder given.
// The graphics chip lights the wall, which takes about 15 seconds. Run with: swift scripts/draw_disk_image_background.swift
import AppKit
import Metal

// Everything is in points from the top left, and z points at the viewer. Finder centers the 128 point icons at
// (176, 190) and (464, 190) and the names at y 273. It counts its title bar in the window's 400 points, so only the
// top 368 show, or 332 where Finder also shows its tab bar.
let shader = #"""
#include <metal_stdlib>
using namespace metal;
struct Setup { int density, start, count, scale; };
struct Part { float z, paint, shine; };          // The wall: how far out, how pale, how glossy.
struct Over { float top, under, paint, shine; }; // What hangs in front of it with air behind: wires and the cable.

static float hash(float2 p) { p = fract(p * float2(.1031, .1030)); p += dot(p, p.yx + 33.33); return fract((p.x + p.y) * p.x * 7.13); }
static float noise(float2 p) {
    float2 i = floor(p), f = p - i, u = f * f * (3 - 2 * f);
    return mix(mix(hash(i), hash(i + float2(1, 0)), u.x), mix(hash(i + float2(0, 1)), hash(i + 1), u.x), u.y);
}
static float cloud(float2 p) { return .5 * noise(p) + .28 * noise(p * 2.1 + 7) + .22 * noise(p * 4.3 + 19); }
static float box(float2 p, float2 half_, float r) { float2 q = abs(p) - half_ + r; return length(max(q, 0)) + min(max(q.x, q.y), 0.) - r; }
static float segment(float2 p, float2 a, float2 b) { float2 d = b - a; return length(p - a - d * saturate(dot(p - a, d) / dot(d, d))); }
static float2 turn(float2 p, float a) { return float2(p.x * cos(a) + p.y * sin(a), p.y * cos(a) - p.x * sin(a)); }
static float dome(float x) { return sqrt(max(0., 1 - x * x)); }

// On a normal display, one point is one pixel. There the smallest parts are drawn larger, simpler, or not at all.

/// A round head with a cross cut in it, turned however the last hand left it.
static void screw(float2 q, float r, float base, thread Part& w) {
    float l = length(q);
    if (l > r * 1.35) return;
    if (l > r) { w.z = base - .35; w.paint *= .6; return; }
    float2 c = turn(q, hash(float2(base * 91, r * 17)) * 3);
    w = { base + .9 * dome(l / r * .9), .72, .6 };
    if (min(abs(c.x), abs(c.y)) < .2 * r && l < .74 * r) { w.z -= .8; w.paint = .2; }
}
static void screwAt(float2 p, float2 c, float r, float base, bool small, thread Part& w) {
    float2 q = p - c;
    if (small && r < 1.3) return; // On a normal display these would only be dirt.
    if (length(q) < r * 1.4) screw(turn(q, hash(c) * 3), r, base, w);
}

// A loudspeaker's edge is a rubber roll or pleated cloth, its cone paper, plastic or woven, and its middle a dome,
// a dish, a bullet, a second small cone, or a horn.
enum { rubber, pleated }; enum { paper, ribbed, plastic, woven }; enum { domed, dished, bullet, whizzer, horned };
struct Driver { float2 at; float r; int edge, cone, cap; };
static void driver(float2 p, Driver d, float base, bool small, thread Part& w) {
    float2 q = p - d.at; float l = length(q), t = l / d.r, a = atan2(q.y, q.x), seed = d.at.x * .37 + d.at.y * .11;
    if (t >= 1.02) return;
    if (t > 1) { w.z = base - .5; w.paint *= .5; return; } // The groove around the frame.
    float cap = d.cap == whizzer ? .40 : d.cap == horned ? .30 : d.cap == bullet ? .20 : .27, deep = .36 * d.r;
    if (t > .875) { // The metal frame and its screws.
        w = { base + 2 * smoothstep(1., .975, t) * smoothstep(.87, .895, t), .60 + .12 * noise(float2(l * 5, a * 2 + seed)), .45 };
        float n = d.r > 44 ? 8 : d.r > 25 ? 6 : 4, step = 2 * M_PI_F / n, k = (floor(a / step + hash(d.at)) + .5 - hash(d.at)) * step, r = clamp(.03 * d.r, .95, 1.9);
        screwAt(p, d.at + .938 * d.r * float2(cos(k), sin(k)), r, w.z, small, w);
        return;
    }
    if (t > .85) { w = { base + .9, .07, .1 }; return; } // The gasket.
    if (t > .69) {
        float x = (t - .77) / .08;
        if (d.edge == rubber) w = { base - .6 + .062 * d.r * dome(x), .13, .55 };
        else w = { base - .4 + .022 * d.r * (1 + cos(x * 5 * M_PI_F)), .42 + .1 * noise(q * 1.2 + seed), .05 };
        return;
    }
    if (t > cap) {
        float s = (t - cap) / (.69 - cap), dust = .10 * (cloud(q / 5 + seed) - .5);
        w = { base - .8 - deep * (1 - pow(s, .82)), .74 + dust + .05 * (noise(float2(a * 26, l / 4)) - .5), .04 };
        if (d.cone == ribbed) w.z += .32 * d.r / 40 * smoothstep(.2, .8, .5 + .5 * cos(s * 7 * 2 * M_PI_F)) * smoothstep(1, .86, s);
        if (d.cone == plastic) { w.paint = .17 + dust * .5; w.shine = .30; }
        if (d.cone == woven) { float2 c = turn(q, .785) / 3.1; float2 i = floor(c), f = fract(c) - .5; bool over = fmod(i.x + i.y + 400, 2) < 1;
            w.z += .35 * cos((over ? f.x : f.y) * M_PI_F); w.paint = (over ? .62 : .40) + dust; w.shine = .12; }
        if (s < .10) { w.paint *= .55; w.z += .3; } // Glue.
        if (d.cone != plastic && d.cone != woven && d.r > 30) // The two thin leads that carry the sound to the middle.
            for (int k = -1; k <= 1; k += 2) { float b = 1.15 + seed + k * .17; float2 u = float2(cos(b), sin(b));
                float x = segment(q, u * cap * d.r, u * .69 * d.r), eye = length(q - u * (cap + .13) * d.r);
                if (x < .55 && s > .3) { w.z += 1.5 * dome(x / .55); w.paint = .25; w.shine = .5; } if (eye < 1.7) { w.z += .9 * dome(eye / 1.7); w.paint = .8; w.shine = .6; } }
        return;
    }
    float s = t / cap, floor_ = base - .8 - deep;
    if (d.cap == domed) w = { floor_ + .2 * d.r * dome(s * .96), .78 + .08 * (cloud(q / 3 + seed) - .5), d.cone == plastic ? .5 : .12 };
    if (d.cap == domed && d.cone == plastic) w.paint = .24;
    if (d.cap == dished) w = { floor_ + .05 * d.r + .11 * d.r * s * s, .70 + .08 * (cloud(q / 3 + seed) - .5), .1 };
    if (d.cap == bullet) { w = { floor_ - 3, .06, 0 }; if (s < .82) w = { floor_ + .40 * d.r * pow(1 - s / .82, .55), .85, 1 }; }
    if (d.cap == whizzer) {
        if (s > .36) w = { floor_ + .06 * d.r + .25 * d.r * pow((s - .36) / .64, .9), .82 + .06 * (noise(float2(a * 20, l)) - .5), .04 };
        else w = { floor_ + .04 * d.r + .12 * d.r * dome(s / .36 * .95), .8, .1 };
    }
    if (d.cap == horned) { // A small horn with nine mouths.
        w = { floor_ + .30 * d.r, .55, .5 };
        float2 c = q / (cap * d.r * .60) * 1.5 + 1.5, f = abs(fract(c) - .5) * 2; float m = max(f.x, f.y);
        if (all(c > 0) && all(c < 3) && m < .86) w = { floor_ + .30 * d.r - 5 * pow(1 - m / .86, .7), .6, .2 };
    }
}

// What each cabinet holds and what it is covered in.
enum { place, bass, twin, cells, monitor, amplifier, caged, lens, coaxial, combo, carry, badge, plain };
enum { leather, carpet, wood, painted };
struct Cabinet { float x, y, w, h; int holds, skin; float out; };
constant Cabinet cabinets[] = {
    { 92, 104, 168, 200, place, leather, 5 }, { 380, 104, 168, 200, place, leather, 5 },
    { 260, 0, 120, 74, cells, painted, 2 }, { 260, 74, 120, 176, monitor, wood, 0 }, { 260, 250, 120, 54, amplifier, painted, 3 },
    { -46, -34, 138, 138, bass, carpet, 0 }, { 92, 0, 168, 104, twin, painted, 1.5 },
    { 380, -50, 154, 154, caged, carpet, 3 }, { 534, 0, 130, 104, lens, wood, 0 },
    { -28, 104, 120, 176, coaxial, wood, 2 }, { 548, 104, 120, 134, combo, leather, 1 },
    { -90, 280, 182, 160, bass, painted, 4 }, { 548, 238, 160, 180, bass, carpet, 4 },
    { 92, 304, 184, 60, carry, carpet, 1 }, { 276, 304, 118, 118, bass, wood, 2 }, { 394, 304, 154, 66, badge, painted, 0 },
    { 92, 364, 184, 60, plain, painted, 2 }, { 394, 370, 154, 60, plain, wood, 2 } };
constant float2 plugs[] = { float2(236, 277), float2(397, 277) };

/// Which piece of tape this is on, if any: 1 is Router's, 2 is Applications'.
static int tape(float2 p, thread float2& q, thread float& edge) {
    for (int k = 0; k < 2; k++) {
        q = turn(p - float2(k ? 464 : 176, 273.2), k ? -.013 : .02);
        float side = q.x > 0 ? 3 : 8, torn = (k ? 54 : 40) + 3.4 * (noise(float2(q.y * .5, side)) - .5) + 1.9 * (noise(float2(q.y * 1.9, side + 5)) - .5) + .8 * (noise(float2(q.y * 6, side + 9)) - .5);
        edge = max(abs(q.x) - torn, abs(q.y + .12 * sin(q.x * .3)) - 12.2);
        if (edge < 0) return k + 1;
    }
    return 0;
}

/// A metal plate with the app icon's own five dots on it, one of them lit. No words.
static void plate(float2 q, float base, bool small, thread Part& w) {
    float d = box(q, float2(12, 7.5), 1.6);
    if (d > 0) return;
    w = { base + .9 * smoothstep(0, -.8, d), .60 + .10 * noise(float2(q.x * .3, q.y * 7)), .5 };
    if (!small && d < -1 && d > -1.7) w.paint = .15;
    for (int k = 0; k < 5; k++) { // Five dots at this size, three where there is no room for five.
        if (small && k % 2) continue;
        float a = -1.08 + .54 * k; if (length(q - float2(0, 3) - (small ? 7 : 6.6) * float2(sin(a), -cos(a))) < (small ? 1.2 : .85)) { w.paint = .05; w.z -= .4; }
    }
    if (length(q - float2(0, 3)) < 2.2) { w.paint = .06; w.z += .6; }
}

static void wall(float2 p, bool small, thread Part& w, thread Over& o) {
    w = { -18, .05, 0 }; o = { -99, -99, 0, 0 };
    for (int index = 0; index < 18; index++) {
        Cabinet c = cabinets[index];
        float2 half_ = float2(c.w, c.h) / 2, at = float2(c.x, c.y) + half_, q = p - at; float edge = box(q, half_ - .9, 3.5), seed = index * 31.7;
        if (edge > 0) continue;
        // The box: its rounded edges, its covering, and the paint worn off its corners.
        float base = c.out + 1.6 * dome(saturate(1 + edge / 2.2)), worn = smoothstep(-3.2, 0, edge) * smoothstep(.5, .72, cloud(p / 7 + seed));
        w = { base, .11, .12 };
        if (c.skin == leather) { float x = noise(p * .95 + seed), y = noise(p * 1.9 + seed); w.z += .55 * abs(x - .5) + .3 * y; w.paint = .095; w.shine = .09; }
        if (c.skin == carpet) { w.z += .9 * noise(p * 1.5 + seed); w.paint = .08 + .10 * noise(p * float2(2.6, 1.1) + seed); w.shine = 0; }
        if (c.skin == wood) { float2 g = c.w > c.h ? p.yx : p; float x = cloud(float2(g.x * .32 + 2.2 * cloud(float2(g.x * .05, g.y * .012) + seed), g.y * .012) * 2.4 + seed);
            w.paint = .08 + .16 * smoothstep(.35, .75, x) + .05 * noise(float2(g.x * 3, g.y * .08)); w.z += .15 * x; w.shine = .15; }
        if (c.skin == painted) { w.paint = .10 + .05 * cloud(p / 4 + seed); w.z += .2 * noise(p * .8 + seed);
            float2 s = turn(p, .5 + sin(seed)); float x = noise(float2(s.x * .05, s.y * 1.3) + seed) * smoothstep(.62, .8, noise(s * float2(.03, .05) + seed)); if (x > .72) { w.paint = .32; w.z -= .2; } }
        w.paint = mix(w.paint, .42, worn);
        float inner = min(half_.x - abs(q.x), half_.y - abs(q.y));

        if (c.holds == place) {
            float2 h = float2(q.x, p.y - 190); float hole = box(h, float2(70, 62), 24), bead = abs(box(q, half_ - 5.2, 6));
            if (bead < 1.1) { w.z += 1.2 * dome(bead / 1.1); w.paint = .5; w.shine = .2; } // Piping, as on an old guitar amplifier.
            if (hole < 0) { // The place for an icon, lined with foam.
                float2 f = abs(fract(turn(h, .785) / 9 + .5) - .5) * 2; float depth = smoothstep(0, -3, hole);
                w = { base - 34 * depth + 7 * (1 - max(f.x, f.y)) * depth, .11, 0 };
            } else if (hole < 6.4) {
                w = { base + 2.2 * smoothstep(6.4, 5.4, hole) * smoothstep(0, 1.2, hole), .62 + .10 * noise(float2(hole * 4, atan2(h.y, h.x) * 5)), .5 };
                for (int k = 0; k < 8; k++) { float2 s = float2(k & 1 ? 1 : -1, k & 2 ? 1 : -1); screwAt(h, k < 4 ? s * float2(66.3, 58.3) : float2(k & 2 ? s.x * 73.2 : 0, k & 2 ? 0 : s.x * 65.2), 1.35, w.z, small, w); }
            }
        }
        if (c.holds == bass) {
            Driver d = index == 5 ? Driver{ at, 62, pleated, ribbed, domed } : index == 11 ? Driver{ at, 73, pleated, paper, dished }
                     : index == 12 ? Driver{ at, 73, rubber, ribbed, domed } : Driver{ at, 53, rubber, paper, domed };
            driver(p, d, base, small, w);
        }
        if (c.holds == twin) {
            for (int k = -1; k <= 1; k += 2) {
                driver(p, { at + float2(42 * k, 0), 37.5, rubber, woven, bullet }, base, small, w);
                float l = length(q - float2(0, 37 * k)); // Two openings that let the air out.
                if (l < 8) w = { l < 6 ? base - 30 * smoothstep(6.4, 4.2, l) : base + 1.1 * dome((l - 7) / 1.1), l < 6 ? .12 : .5, .3 };
            }
        }
        if (c.holds == cells) { // A horn with ten mouths, its walls pinched toward the throat.
            float2 h = half_ - float2(9, 9); float d = box(q, h, 2);
            if (d < 2.4) w = { base + 1.8 * smoothstep(2.4, 1.6, d), .60, .45 };
            if (d < 0) { float2 n = float2(5, 2), u = (q / h + 1) / 2 * n, f = (fract(u) - .5) * 2; float2 to = (floor(u) + .5 - n / 2) / n; f += to * .5 * (1 - abs(f)); float m = max(abs(f.x), abs(f.y));
                if (m < .90) w = { base - 26 * pow(1 - m / .90, .62), .60 + .06 * noise(q), .12 }; }
            for (int k = 0; k < 6; k++) screwAt(q, float2((k % 3 - 1) * (half_.x - 5), (k < 3 ? -1 : 1) * (half_.y - 4.2)), 1.35, base, small, w);
        }
        if (c.holds == monitor) {
            float2 h = p - float2(320, 104); float l = length(h);
            if (l < 24) { // A small dome at the back of a shallow, smooth dish.
                w = { l > 21.5 ? base + 1.2 * smoothstep(24, 23, l) : base + 1.2 - 7 * pow(1 - l / 21.5, .75), .20, .45 };
                if (l < 9) w = { base - 3.2 + 1.2 * dome((l - 8) / 1.), .10, .3 }; if (l < 7) w = { base - 3.4 + 5.2 * dome(l / 7 * .97), .82, .8 };
                for (int k = 0; k < 4; k++) screwAt(h, 22.2 * float2(cos(k * 1.5708 + .7854), sin(k * 1.5708 + .7854)), .9, base + 1, small, w);
                float arm = 9, ring = min(abs(l - 9.5), abs(l - 15.5)); for (int k = 0; k < 3; k++) { float a = M_PI_F / 2 + k * 2 * M_PI_F / 3; arm = min(arm, segment(h, 9.5 * float2(cos(a), sin(a)), 21 * float2(cos(a), sin(a)))); }
                if (min(arm, ring) < .65) o = { base + 4.6, base + 3.4, .55, .5 }; // The guard over it.
            }
            driver(p, { float2(320, 178), 49, rubber, plastic, domed }, base, small, w);
            float slot = box(p - float2(320, 238.5), float2(35, 4.2), 4.2);
            if (slot < 2.2) w = { base - 24 * smoothstep(1.2, -2.6, slot), .16, .3 };
        }
        if (c.holds == amplifier) {
            float face = box(q, float2(55.5, 22.5), 2.5);
            if (face < 0) {
                w = { base + 1.4 * smoothstep(0, -.9, face), .115 + .05 * noise(float2(q.x * .12, q.y * 6)), .35 };
                if (abs(face + 2.6) < .4) w.paint = .55;
                for (int k = 0; k < 4; k++) screwAt(q, float2(k & 1 ? 51 : -51, k & 2 ? 18 : -18), 1.3, base + 1.4, small, w);
                for (int k = 0; k < 3; k++) { // Three knobs, like the one on the app's icon.
                    float2 h = q - float2(-35 + 23.5 * k, 0); float l = length(h), a = atan2(h.x, -h.y), set = k == 0 ? -.9 : k == 1 ? .54 : 1.6;
                    float gap = small ? .94 : .47, mark = abs(a) < 2.45 ? abs(fract(a / gap + .5) - .5) * gap * l : 9;
                    if (l > 9.4 && l < 11.2 && mark < (small ? .5 : .38)) w.paint = .85;
                    if (l < 7.6 + .3 * cos(a * 20)) { w = { base + 7, .10, .5 }; if (l > 6.4) w.z -= 1.6 * (l - 6.4);
                        if (l < 5.2) w = { base + 7.8 + .3 * dome(l / 5.2), .58 + .2 * noise(float2(a * 9, k)), .8 };
                        if (abs(a - set) * l < .6 && l > 1.6 && l < 7.2 && cos(a - set) > 0) w = { base + 8.1, l < 5.2 ? .05 : .95, 0 }; } }
                float2 h = q - float2(33, 0); float l = length(h);
                if (l < 4.6) w = { base + 2.8 * dome((l - 3.9) / .75), .7, .8 }; if (l < 3.3) w = { base + 2 + 2.4 * dome(l / 3.3), .5, .9 }; // The lamp.
                h = q - float2(45, 0); l = length(h); // The switch, thrown up.
                if (l < 3.4) w = { base + 1.6 + 1.2 * dome(l / 3.6), .6, .7 };
                float2 lever = h - float2(0, -3.4); if (box(lever, float2((small ? 1.5 : 1.2) - .1 * lever.y, 4.4), 1) < 0) w = { base + 7 - .5 * lever.y, 1, .9 };
            }
        }
        if (c.holds == caged) { // A deep bass behind a round steel cage.
            driver(p, { at, 70, rubber, plastic, domed }, base, small, w);
            float l = length(q), a = atan2(q.y, q.x), ring = l < 63 ? abs(fract(l / 7) - .5) * 7 : 9, arm = abs(fract(a / (M_PI_F / 3) + .25) - .5) * (M_PI_F / 3) * l;
            float bow = base + 8 * dome(l / 72);
            if (l < 65 && l > 6 && arm < 1.15) o = { bow + 1.4 * dome(arm / 1.15), bow - .8, .85, .5 };
            else if (l < 65 && ring < .85) o = { bow + .8 * dome(ring / .85), bow - .8, .80, .5 };
            if (l < 7.4) o = { bow + 1.5 * dome(l / 7.4), bow - .5, .85, .6 };
        }
        if (c.holds == lens) { // Slanted plates that spread the high notes.
            float2 h = half_ - 9; float d = box(q, h, 2);
            if (d < 2.2) w = { base + 1.8 * smoothstep(2.2, 1.4, d), .55, .45 };
            if (d < 0) { float v = (q.y + .30 * abs(q.x)) / 7.6, f = fract(v); w = { f > .86 ? base + 1 : base - 13 + 12 * f, f > .86 ? .72 : .50, f > .86 ? .4 : .1 };
                if (abs(q.x) < 1.5) w = { base + 1.8, .6, .5 }; }
        }
        if (c.holds == coaxial) {
            for (int k = -1; k <= 1; k += 2) { // Two bullets for the highest notes.
                float2 h = p - float2(32 + 22 * k, 130); float l = length(h);
                if (l < 19) { w = { base + 1.8 * smoothstep(19, 18, l), .60 + .1 * noise(float2(l * 4, 1)), .5 }; if (l < 14.5) w = { base + 1.5 - 13 * pow(1 - l / 14.5, .7), .50, .5 };
                    if (l < 5.4) w = { base - 9 + 13 * pow(1 - l / 5.4, .5), .85, 1 }; for (int j = 0; j < 4; j++) screwAt(h, 16.7 * float2(cos(j * 1.5708), sin(j * 1.5708)), 1, base + 1.7, small, w); }
            }
            driver(p, { float2(32, 217), 54, pleated, ribbed, horned }, base, small, w);
        }
        if (c.holds == combo) { // A guitar speaker behind woven cloth.
            float cloth = box(q, half_ - 9, 3);
            if (cloth < 1.6) { w.z = base + .9 * dome(cloth / 1.6); w.paint = .6; w.shine = .2; }
            if (cloth < 0) { float l = length(q - float2(-3, 0)), behind = smoothstep(47, 44, l) * (.55 + .45 * smoothstep(9, 40, l)) + .5 * smoothstep(12, 9, l);
                float2 i = floor(p / 3), f = fract(p / 3) - .5; bool over = fmod(i.x + i.y + 400, 2) < 1;
                w = { base - 2.6 + .8 * cos((over ? f.y : f.x) * M_PI_F), (over ? .30 : .13) + .26 * behind + .06 * noise(p * 1.3), .02 };
                if (fmod(i.y + 400, 6) < 1 && over) w.paint += .28; }
            plate(p - float2(577, 219), base - 1.5, small, w);
        }
        if (c.holds == carry) { // Two mid speakers with the handle between them.
            for (int k = -1; k <= 1; k += 2) driver(p, { at + float2(62 * k, 0), 25.5, pleated, paper, whizzer }, base, small, w);
            float d = box(q, float2(31, 18), 5);
            if (d < 0) w = { d > -4 ? base + 1.3 * smoothstep(0, -.8, d) : base - 13 * smoothstep(-4, -8, d), .20, .4 };
            for (int k = 0; k < 4; k++) screwAt(q, float2(k & 1 ? 27.6 : -27.6, k & 2 ? 14.6 : -14.6), 1.2, base + 1.2, small, w);
            float grip = box(q + float2(0, 1), float2(22, 3.6), 3.4); if (grip < 0) { w = { base + 5 + 2.6 * dome((q.y + 1) / 3.7), .24, .35 }; if (abs(q.x) < 15 && abs(fract(q.x / 2.6) - .5) < .16) w.z -= .9; }
        }
        if (c.holds == badge) {
            for (int k = -1; k <= 1; k += 2) driver(p, { at + float2(44 * k, 0), 27, rubber, paper, domed }, base, small, w);
            plate(q, base, small, w);
        }
        if (c.holds != amplifier && c.holds != plain && c.holds != cells && (c.holds != combo) && (c.holds != place))
            for (int k = 0; k < 4; k++) screwAt(q, (half_ - 6.6) * float2(k & 1 ? 1 : -1, k & 2 ? 1 : -1), 1.7, base, small, w);
        // Steel guards on the corners of the boxes that travel.
        if (c.skin == carpet && c.holds != carry) { float2 e = half_ - abs(q); float x = e.x + e.y - 15 + 2 * dome(saturate(abs(e.x - e.y) / 15));
            if (x < 0) { w = { base + 1.2 * smoothstep(0, -1, x), .50 + .1 * noise(p * .7), .5 }; float r = length(e - 4.4); if (r < 1.5) w = { base + 1.2 + .9 * dome(r / 1.5), .65, .6 }; } }
        break;
    }
    // The cable from one place to the other: a plug in each, and a cloth cord hanging between.
    for (int k = 0; k < 2; k++) {
        float2 q = p - plugs[k]; float l = length(q), hex = max(abs(q.x), abs(q.x) * .5 + abs(q.y) * .866);
        if (hex < 6.6) w = { 8 - .4 * hex, .66, .7 }; if (l < 4.7) w = { 12 + dome(l / 4.7), .74, .9 };
        float neck = abs(q.x) / (q.y < 9 ? 3.5 : 3.5 - .12 * (q.y - 9)); if (q.y > 0 && q.y < 17 && neck < 1) { w = { 9 + 3.4 * dome(neck), q.y < 9 ? .74 : .40, q.y < 9 ? .9 : .2 }; if (q.y > 9 && fract(q.y / 2) < .3) w.z -= 1; if (q.y > 7.4 && q.y < 9) w.paint = .3; }
    }
    float2 q = p - float2((plugs[0].x + plugs[1].x) / 2, 292), h = float2((plugs[1].x - plugs[0].x) / 2, 32), u = q / h; float n = length(u), d = (n - 1) * n / max(length(u / h), 1e-4);
    if (q.y > 0 && abs(d) < 2.9) {
        float2 on = (q - d * normalize(u / h)) / h; float x = d / 2.9, end = atan2(on.y, on.x), s = 0; // s is the length of cord up to here.
        for (int k = 0; k < 24; k++) { float a = end * (k + .5) / 24; s += length(h * float2(sin(a), cos(a))) * end / 24; }
        float strand = fract((s + 3 * asin(x)) / 2.6); o = { 9.7 + 2.9 * dome(x) - .5 * abs(strand - .5), 9.7 - 2.9 * dome(x), fract((s + 3 * asin(x)) / 7.8) < .34 ? .10 : .92, .05 };
    }
    // The tape, which bends over whatever is under it.
    float2 t; float edge; if (tape(p, t, edge)) w = { 8 + .2 * noise(t * .7), .9, 0 };
}

kernel void build(texture2d<float, access::write> base [[texture(0)]], texture2d<float, access::write> front [[texture(1)]], constant Setup& setup [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    Part w; Over o; wall((float2(id) + .5) / setup.density, setup.scale == 1, w, o);
    base.write(float4(w.z, w.paint, w.shine, 0), id); front.write(float4(o.top, o.under, o.paint, o.shine), id);
}

static uint mixed(uint x) { x ^= x >> 16; x *= 0x7feb352d; x ^= x >> 15; x *= 0x846ca68b; return x ^ x >> 16; }
static float next(thread uint& seed) { seed = mixed(seed + 0x9e3779b9); return float(seed >> 8) / 16777216.; }
constexpr sampler near(coord::pixel, address::clamp_to_edge, filter::nearest);
static bool blocked(float3 at, float3 way, texture2d<float> base, texture2d<float> front, float density, float jump) {
    float t = .25 + .35 * jump, step = .35;
    for (int k = 0; k < 90; k++) {
        float3 q = at + way * t; if (q.z > 16) return false;
        float2 c = q.xy * density; if (q.z < base.sample(near, c).x) return true;
        float2 o = front.sample(near, c).xy; if (q.z < o.x && q.z > o.y) return true;
        t += step; step *= 1.045;
    }
    return false;
}
/// How much light each point sends to the viewer: one lamp above the wall, and a dim room.
kernel void shine(texture2d<float> base [[texture(0)]], texture2d<float> front [[texture(1)]], texture2d<float, access::read_write> sum [[texture(2)]], constant Setup& setup [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    float2 c = float2(id) + .5; float density = setup.density; float4 b = base.sample(near, c), o = front.sample(near, c); bool over = o.x > -50;
    float3 at = float3(c / density, over ? o.x : b.x); float paint = over ? o.z : b.y, gloss = over ? o.w : b.z;
    float around[4]; float2 ways[] = { float2(-1, 0), float2(1, 0), float2(0, -1), float2(0, 1) };
    for (int k = 0; k < 4; k++) { float4 f = front.sample(near, c + ways[k]); around[k] = over ? (f.x > -50 ? f.x : at.z - .7) : base.sample(near, c + ways[k]).x; }
    float3 n = normalize(float3(clamp(float2(around[0] - around[1], around[2] - around[3]) * density / 2, -5, 5), 1));
    uint seed = mixed(id.x + id.y * 65537 + setup.start * 7919); float total = 0;
    for (int k = 0; k < setup.count; k++) {
        float a = next(seed) * 2 * M_PI_F, r = 46 * sqrt(next(seed));
        float3 lamp = float3(262 + r * cos(a), -150, 285 + r * sin(a)) - at; float far = length(lamp); lamp /= far;
        float facing = dot(n, lamp), power = pow(430 / far, 1.5);
        if (facing > 0 && !blocked(at, lamp, base, front, density, next(seed))) {
            float3 h = normalize(lamp + float3(0, 0, 1)); total += power * (1.55 * paint * facing + gloss * .9 * pow(max(dot(n, h), 0.), 46)); }
        float z = sqrt(next(seed)), s = sqrt(1 - z * z); a = next(seed) * 2 * M_PI_F;
        float3 up = normalize(cross(n, float3(.31, .9, .2))), side = cross(n, up), way = normalize(n * z + s * (up * cos(a) + side * sin(a)));
        total += power * paint * (blocked(at, way, base, front, density, next(seed)) ? .07 : .22 + .16 * saturate(-way.y));
    }
    sum.write((setup.start ? sum.read(id) : 0) + float4(total, setup.count, 0, 0), id);
}

static float3 color(uint hex) { return float3(hex >> 16 & 255, hex >> 8 & 255, hex & 255) / 255.; }
/// Prints the wall in round dots that sit on this picture's own pixels, then lays the tape and the lamp on top.
kernel void print(texture2d<float> sum [[texture(0)]], constant Setup& setup [[buffer(0)]], constant float* limits [[buffer(1)]], device uchar4* out [[buffer(2)]], uint2 id [[thread_position_in_grid]]) {
    int scale = setup.scale, cell = setup.density / scale; float fine = 0, wide = 0, whole = 0;
    int reach = setup.density * 3 / 2; int2 corner = int2(id) * cell, size = int2(sum.get_width(), sum.get_height());
    for (int y = -reach; y < cell + reach; y++) for (int x = -reach; x < cell + reach; x++) {
        int2 at = corner + int2(x, y); if (any(at < 0) || any(at >= size)) continue;
        float2 s = sum.read(uint2(at)).xy; float v = s.x / s.y; wide += v; whole += 1; if (x >= 0 && x < cell && y >= 0 && y < cell) fine += v / (cell * cell); }
    wide /= whole;
    float2 middle = (float2(id) + .5) / scale; float tone = max(0., fine + .55 * (fine - wide)); // A little sharper, as printers do.
    tone *= mix(1., .62, smoothstep(.55, 1.25, length((middle - float2(320, 170)) / float2(400, 290))));
    tone = 1 - exp(-1.7 * tone); tone = mix(tone, smoothstep(0., .92, tone), .6); tone = saturate((tone - .012) * 1.02);
    float ink = 0, pitch = 4; float2 shift = .5;
    float limit = limits[int(clamp(tone, 0., 1.) * 1023)];
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) { // Both rows of dots run at 45 degrees and repeat on whole pixels.
        float2 c = (float2(id) + (float2(x, y) + .5) / 4 - shift) * 2 * M_PI_F / pitch;
        ink += smoothstep(-.12, .12, cos(c.x) * cos(c.y) - limit) / 16; }
    float3 paint = mix(color(0x131814), color(0xD8CEBB), ink);
    float3 flat_ = 0; float cover = 0;
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) {
        float2 p = (float2(id) + (float2(x, y) + .5) / 4) / scale, t; float edge;
        if (int which = tape(p, t, edge)) { // Smooth where the name is, creased toward the ends.
            float quiet = smoothstep(which == 1 ? 22 : 37, which == 1 ? 34 : 48, abs(t.x)), v = .975 + .02 * (noise(t * float2(.8, .1)) - .5);
            v += quiet * (.16 * (noise(float2(t.x * .55 + .1 * t.y, t.y * .05)) - .5) + .05 * (noise(t * 2.5) - .5)); v -= .10 * smoothstep(-1.2, 0, edge) + .03 * smoothstep(4, 12, t.y);
            flat_ += color(0xF2EADA) * v; cover += 1; }
        float2 q = p - float2(353, 277); float l = length(q); if (l < 3.2) { flat_ += mix(color(0x8873F5), color(0xD9D0FF), smoothstep(1.7, .5, length(q + float2(.9, 1.1)))) * mix(1., .72, smoothstep(1.8, 3.2, l)); cover += 1; }
    }
    paint = (paint * (16 - cover) + flat_) / 16;
    out[id.y * 640 * scale + id.x] = uchar4(uchar3(saturate(paint) * 255 + .5), 255);
}
"""#

struct Setup { var density, start, count, scale: Int32 }
let device = MTLCreateSystemDefaultDevice()!, queue = device.makeCommandQueue()!
let library = try! device.makeLibrary(source: shader, options: nil)
let width = 640, height = 400, samples = 64

func texture(_ density: Int) -> MTLTexture {
    let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: width * density, height: height * density, mipmapped: false)
    form.usage = [.shaderRead, .shaderWrite]
    form.storageMode = .private
    return device.makeTexture(descriptor: form)!
}
func run(_ name: String, _ textures: [MTLTexture], _ buffers: [MTLBuffer] = [], _ setup: Setup, _ size: (Int, Int)) {
    let state = try! device.makeComputePipelineState(function: library.makeFunction(name: name)!)
    let commands = queue.makeCommandBuffer()!, encoder = commands.makeComputeCommandEncoder()!
    var setup = setup
    encoder.setComputePipelineState(state)
    encoder.setTextures(textures, range: 0 ..< textures.count)
    encoder.setBytes(&setup, length: MemoryLayout<Setup>.size, index: 0)
    for (index, buffer) in buffers.enumerated() { encoder.setBuffer(buffer, offset: 0, index: index + 1) }
    encoder.dispatchThreads(MTLSize(width: size.0, height: size.1, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
    encoder.endEncoding()
    commands.commit()
    commands.waitUntilCompleted()
    if let error = commands.error { fatalError("\(error)") }
}

// How far a dot has grown when it covers a given share of its place, so that every tone prints as pale as it should.
var spots: [Float] = []
for y in 0 ..< 128 { for x in 0 ..< 128 {
    let a = Float(x) / 128 * 2 * .pi, b = Float(y) / 128 * 2 * .pi
    spots.append((cos(a) + cos(b)) / 2)
} }
spots.sort(by: >)
let limits = (0 ..< 1024).map { $0 == 0 ? Float(1.5) : $0 == 1023 ? -1.5 : spots[$0 * (spots.count - 1) / 1023] }

let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Packaging"
for scale in [1, 2] {
    let density = 4 * scale, fine = (width * density, height * density), size = (width * scale, height * scale)
    func setup(_ start: Int = 0) -> Setup { Setup(density: Int32(density), start: Int32(start), count: 4, scale: Int32(scale)) }
    let base = texture(density), front = texture(density), sum = texture(density), pixels = device.makeBuffer(length: size.0 * size.1 * 4, options: .storageModeShared)!
    run("build", [base, front], [], setup(), fine)
    for start in stride(from: 0, to: samples, by: 4) { run("shine", [base, front, sum], [], setup(start), fine) }
    run("print", [sum], [device.makeBuffer(bytes: limits, length: limits.count * 4)!, pixels], setup(), size)
    let image = CGImage(width: size.0, height: size.1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size.0 * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: CGDataProvider(data: Data(bytes: pixels.contents(), count: pixels.length) as CFData)!,
                        decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let picture = NSBitmapImageRep(cgImage: image)
    picture.size = NSSize(width: width, height: height) // Marks the large picture as 2x, for tiffutil and Finder.
    try! picture.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output + "/DiskImageBackground" + (scale == 2 ? "@2x" : "") + ".png"))
}
