// Draws the app's icon: the speaker selector of an old amplifier, its lamp in the panel's purple.
// Writes AppIcon.icns and the Chrome extension's icon.png to their places in Resources, or both to the folder given.
// The graphics chip follows light through the scene, which takes a few seconds. Run with: swift scripts/draw_icon.swift
import AppKit
import Metal
import SwiftUI

let shader = #"""
#include <metal_stdlib>
using namespace metal;
// One unit is 100 points of the 1024 point icon. The middle is 0, y points up and z at the viewer.
struct Setup { int size, start, count, small; };
struct Surface { float3 color; float rough; bool metal; float3 glow; float brushed; float3 along; };

constant float2 knob = float2(0, -.46);
constant int places = 5, chosen = 3;
static float angle(int place) { return -1.08 + .54 * float(place); }
static float2 lamp(int place) { return knob + 3.18 * float2(sin(angle(place)), cos(angle(place))); }
// At 16 and 32 pixels the dots, the lamp and the line are drawn larger, or they would be lost.
static float lampRadius(int place, bool small) { return !small ? .155 : place == chosen ? .46 : .27; }
static float2 lineSize(bool small) { return small ? float2(.19, .62) : float2(.075, .46); }

static uint next(thread uint &s) { uint x = s; s = s * 747796405u + 2891336453u; uint w = ((x >> ((x >> 28) + 4)) ^ x) * 277803737u; return (w >> 22) ^ w; }
static float random(thread uint &s) { return float(next(s) >> 8) * 5.9604645e-8; }
static float2 random2(thread uint &s) { float a = random(s); return float2(a, random(s)); }
static float hash(float2 p) { float3 q = fract(float3(p.xyx) * .1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
static float noise(float2 p) { float2 i = floor(p), f = p - i; f = f * f * (3 - 2 * f); return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + 1), f.x), f.y); }
static float3 rgb(uint h) { return pow(float3((h >> 16) & 255, (h >> 8) & 255, h & 255) / 255, 2.2); }
static float2 turn(float2 p, float a) { float c = cos(a), s = sin(a); return float2(c * p.x - s * p.y, s * p.x + c * p.y); }

// Distances to shapes.
static float roundedBox(float2 p, float2 b, float r) { float2 q = abs(p) - b + r; return length(max(q, 0.)) + min(max(q.x, q.y), 0.) - r; }
static float raised(float outline, float z, float low, float high, float r) { float2 q = float2(outline, abs(z - (low + high) / 2) - (high - low) / 2) + r; return min(max(q.x, q.y), 0.) + length(max(q, 0.)) - r; }
static float plate(float2 p) { float2 q = max(abs(p) - 2.1, 0.); return max(pow(pow(q.x, 2.35) + pow(q.y, 2.35), 1 / 2.35) - 2.06, max(abs(p.x), abs(p.y)) - 4.16); }
static float line(float2 fromKnob, bool small) { return roundedBox(turn(fromKnob, angle(chosen)) - float2(0, 1.68 - lineSize(small).y), lineSize(small), lineSize(small).x - .005); }

static float scene(float3 p, bool small) {
    float2 q = p.xy - knob; float r = length(q), a = atan2(q.x, q.y), face = p.z;
    for (int i = 0; i < places; i++) {
        float size = lampRadius(i, small), away = length(p.xy - lamp(i));
        face = max(face, -raised(away - size, p.z, -.10, .4, .02));
        if (i == chosen) { float ball = size * 1.9; face = min(face, length(p - float3(lamp(i), .05 - ball)) - ball); }
    }
    float skirt = raised(r - 2.42, p.z, -.1, .16, .05);
    float flutes = .045 * smoothstep(.2, .3, p.z) * smoothstep(1.42, 1.25, p.z) * (.5 + .5 * cos(a * 64));
    float2 side = float2((r - (2.20 - .16 * (p.z - .1)) + flutes) * .8, abs(p.z - .72) - .78) + .10;
    float body = min(max(side.x, side.y), 0.) + length(max(side, 0.)) - .10;
    body = max(body, -raised(r - 1.78, p.z, 1.455, 3., .03));
    body = max(body, -raised(line(q, small), p.z, 1.38, 3., .01));
    return min(max(face, plate(p.xy) * .7), min(skirt, body) * .8);
}
static Surface surface(float3 p, float3 n, bool small) {
    float2 q = p.xy - knob; float r = length(q); float3 around = normalize(float3(-q.y, q.x, 0));
    if (r < 2.44) {
        if (r > 2.21 && p.z < .2) return { float3(.84, .77, .66), .16, true, 0, .2, around };
        if (p.z > 1.3 && line(q, small) < .004) return { rgb(0xF2EBDC), .6, false, 0, 0, 0 };
        if (r > 1.8 && p.z > .2) return { rgb(0x1C1C1D), .36, false, 0, 0, 0 };
        return { float3(.115, .112, .11), .20, true, 0, .34, around };
    }
    for (int i = 0; i < places; i++) if (length(p.xy - lamp(i)) < lampRadius(i, small) + .01) {
        // The light of the lamp comes out of the exposure below as the panel's accent, 8873F5.
        if (i == chosen) return { float3(.01), .16, false, float3(.165, .11, 2.5) * (1 + .35 * n.y), 0, 0 };
        return { rgb(0x0E0E0E), .5, false, 0, 0, 0 };
    }
    return { float3(.86, .765, .63) * (.94 + .12 * noise(float2(p.x * .7, p.y * 95))), .20, true, 0, .34, float3(1, 0, 0) };
}

// The room: a large soft light above, a narrow one on the left, a weak one below.
static float3 room(float3 o, float3 d) {
    float3 c = mix(float3(.16, .155, .15), float3(.50, .50, .51), smoothstep(-.7, .9, d.y)) * (d.z > 0 ? 1. : .3);
    if (d.z > .02) {
        float2 q = o.xy + d.xy / d.z * (13 - o.z);
        c += (1 - smoothstep(-2.6, 2.6, roundedBox(q - float2(-2, 11.4), float2(12, 7.6), 1))) * float3(3.3, 3.2, 3.06);
        c += (1 - smoothstep(-.8, .8, roundedBox(q - float2(-15, -3), float2(2.2, 9), 1))) * float3(1.5, 1.55, 1.65);
        c += (1 - smoothstep(-2., 2., roundedBox(q - float2(9, -15), float2(8, 2.5), 1))) * float3(.55, .52, .48);
    }
    return c;
}
static bool hit(thread float3 &p, float3 d, bool small) {
    float t = 0;
    for (int i = 0; i < 170; i++) {
        float h = scene(p + d * t, small); if (h < .0012) { p += d * t; return true; }
        t += h; if (t > 14 || (p.z + d.z * t > 2.7 && d.z > 0)) break;
    }
    return false;
}
static float3 normal(float3 p, bool small) {
    const float e = .0035; const float2 k = float2(1, -1);
    return normalize(k.xyy * scene(p + k.xyy * e, small) + k.yyx * scene(p + k.yyx * e, small) + k.yxy * scene(p + k.yxy * e, small) + k.xxx * scene(p + k.xxx * e, small));
}
static float3 scatter(float3 n, float2 u) { float a = 2 * M_PI_F * u.x, z = 1 - 2 * u.y, r = sqrt(max(0., 1 - z * z)); return normalize(n + .9999 * float3(r * cos(a), r * sin(a), z)); }
static float3 facet(float3 n, float rough, float2 u) {
    float a = rough * rough, c = sqrt((1 - u.y) / (1 + (a * a - 1) * u.y)), s = sqrt(max(0., 1 - c * c)), f = 2 * M_PI_F * u.x;
    float3 x = normalize(cross(abs(n.z) < .9 ? float3(0, 0, 1) : float3(1, 0, 0), n)), y = cross(n, x); return normalize(x * s * cos(f) + y * s * sin(f) + n * c);
}

kernel void trace(texture2d<float, access::read_write> sum [[texture(0)]], constant Setup &u [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {
    float3 total = 0; bool small = u.small != 0;
    for (int k = 0; k < u.count; k++) {
        uint s = g.x * 1973u + g.y * 9277u * 131u + uint(u.start + k) * 26699u + 1u; next(s); next(s);
        float2 at = (float2(g) + random2(s)) / float(u.size) * 10.24 - 5.12;
        float3 o = float3(at.x, -at.y, 2.75), d = float3(0, 0, -1), carry = 1, light = 0;
        for (int bounce = 0; bounce < 5; bounce++) {
            float3 p = o; if (!hit(p, d, small)) { light += carry * (bounce == 0 ? float3(.2) : min(room(o, d), 4.)); break; }
            float3 n = normal(p, small); Surface m = surface(p, n, small); light += carry * m.glow;
            if (dot(n, d) > 0) n = -n;
            if (m.brushed > 0) { float2 w = random2(s); n = normalize(n + normalize(cross(m.along, n)) * sqrt(-2 * log(max(w.x, 1e-5))) * cos(2 * M_PI_F * w.y) * m.brushed * .5); }
            float3 h = facet(n, m.rough, random2(s)); float f = pow(1 - max(dot(-d, h), 0.), 5);
            if (m.metal) { d = reflect(d, h); if (dot(d, n) <= 0) d = scatter(n, random2(s)); carry *= m.color + (1 - m.color) * f; }
            else { // follow the shine or the color, whichever matters more here, and make up for the choice
                float shine = .04 + .96 * f * (1 - m.rough * .7), body = (1 - shine) * dot(m.color, float3(.3, .5, .2)), pick = clamp(shine / (shine + body), .06, .9);
                if (random(s) < pick) { d = reflect(d, h); if (dot(d, n) <= 0) break; carry *= shine / pick; }
                else { d = scatter(n, random2(s)); carry *= m.color * (1 - shine) / (1 - pick); }
            }
            o = p + n * .006;
            if (bounce > 2) { float q = max(carry.x, max(carry.y, carry.z)); if (random(s) > q) break; carry /= q; }
        }
        if (all(isfinite(light))) total += min(light, 12.);
    }
    sum.write(sum.read(g) + float4(total, float(u.count)), g);
}
"""#

struct Setup { var size, start, count, small: Int32 }
let device = MTLCreateSystemDefaultDevice()!, queue = device.makeCommandQueue()!
let trace = try! device.makeComputePipelineState(function: device.makeLibrary(source: shader, options: nil).makeFunction(name: "trace")!)
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func context(_ size: Int) -> CGContext {
    CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func draw(_ size: Int, samples: Int, small: Bool) -> CGImage {
    let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: size, height: size, mipmapped: false)
    form.usage = [.shaderRead, .shaderWrite]
    form.storageMode = .shared
    let sum = device.makeTexture(descriptor: form)!, all = MTLRegionMake2D(0, 0, size, size)
    var light = [SIMD4<Float>](repeating: .zero, count: size * size)
    sum.replace(region: all, mipmapLevel: 0, withBytes: light, bytesPerRow: size * 16)
    for start in stride(from: 0, to: samples, by: 4) {
        var setup = Setup(size: Int32(size), start: Int32(start), count: 4, small: small ? 1 : 0)
        let commands = queue.makeCommandBuffer()!, encoder = commands.makeComputeCommandEncoder()!
        encoder.setComputePipelineState(trace)
        encoder.setTexture(sum, index: 0)
        encoder.setBytes(&setup, length: MemoryLayout<Setup>.size, index: 0)
        encoder.dispatchThreads(MTLSize(width: size, height: size, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { fatalError("\(error)") }
    }
    sum.getBytes(&light, bytesPerRow: size * 16, from: all, mipmapLevel: 0)
    var pixels = [UInt8](repeating: 255, count: size * size * 4)
    for (i, value) in light.enumerated() {
        for k in 0 ..< 3 { // The exposure of a photograph, so that bright metal does not burn out.
            let x = value[k] / value[3] * 0.8, y = x * (2.51 * x + 0.03) / (x * (2.43 * x + 0.59) + 0.14)
            pixels[i * 4 + k] = UInt8(max(0, min(255, pow(y, 1 / 2.2) * 255 + 0.5)))
        }
    }
    let picture = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4, space: sRGB,
                          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: CGDataProvider(data: Data(pixels) as CFData)!,
                          decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    let shape = context(size)
    shape.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    shape.addPath(Path(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerRadius: 200, style: .continuous).cgPath)
    shape.clip()
    shape.draw(picture, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    return shape.makeImage()!
}

let large = draw(1024, samples: 384, small: false), small = draw(512, samples: 384, small: true)
func png(_ size: Int) -> Data {
    let picture = context(size)
    picture.interpolationQuality = .high
    picture.draw(size <= 32 ? small : large, in: CGRect(x: 0, y: 0, width: size, height: size))
    return NSBitmapImageRep(cgImage: picture.makeImage()!).representation(using: .png, properties: [:])!
}

let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : nil
let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Router.iconset")
try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try! png(size).write(to: folder.appendingPathComponent("icon_\(size)x\(size).png"))
    try! png(size * 2).write(to: folder.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let convert = Process()
convert.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
convert.arguments = ["-c", "icns", folder.path, "-o", (output ?? "Resources") + "/AppIcon.icns"]
try! convert.run()
convert.waitUntilExit()
try! png(128).write(to: URL(fileURLWithPath: (output ?? "Resources/Chrome Extension") + "/icon.png"))
