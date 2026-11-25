// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
// App icon (variant "A-strong"): coral gradient, white cuff with depth, "OPEN" corner ribbon.
// Our own drawing (SF Symbols may not be used in app icons). Regenerate:
//   swift ios/App/Icon/MakeIcon.swift ios/App/Sources/Assets.xcassets/AppIcon.appiconset
// Writes AppIcon.png (light), AppIcon-dark.png, AppIcon-tinted.png: 1024×1024, opaque (no alpha).
// Needs macOS 14+ and Xcode (SwiftUI ImageRenderer). Not part of the app target (outside Sources/).
import SwiftUI
import AppKit

let coral = [Color(red: 1.00, green: 0.55, blue: 0.42), Color(red: 0.86, green: 0.16, blue: 0.43)]
let ribbonText = Color(red: 0.90, green: 0.27, blue: 0.42)
/// Cuff shading: white and pink only (no gray).
let shade = Color(red: 1.0, green: 0.78, blue: 0.80)
/// The icon is drawn on a 1024 × 1024 canvas.
let canvas: CGFloat = 1024

/// Cuff with depth, white and pink only (no gray): body shaded left→right, the top opening tinted coral
/// (you look into the cuff), soft shadow. Our own drawing, not an SF Symbol.
struct DepthCuff: View {
    var body: some View {
        GeometryReader { g in
            let s = g.size.width
            ZStack {
                // Tube and bulb.
                Path { p in
                    p.move(to: CGPoint(x: 0.50 * s, y: 0.70 * s))
                    p.addCurve(to: CGPoint(x: 0.26 * s, y: 0.82 * s),
                               control1: CGPoint(x: 0.50 * s, y: 0.90 * s), control2: CGPoint(x: 0.34 * s, y: 0.92 * s))
                }
                .stroke(LinearGradient(colors: [.white, shade], startPoint: .top, endPoint: .bottom),
                        style: StrokeStyle(lineWidth: 0.05 * s, lineCap: .round))
                Ellipse()
                    .fill(RadialGradient(colors: [.white, shade], center: UnitPoint(x: 0.35, y: 0.3),
                                         startRadius: 0, endRadius: 0.13 * s))
                    .frame(width: 0.17 * s, height: 0.21 * s)
                    .rotationEffect(.degrees(-35))
                    .position(x: 0.21 * s, y: 0.84 * s)
                // Cuff body (cylinder): lit from the left.
                CylinderBody()
                    .fill(LinearGradient(colors: [.white, .white, shade], startPoint: .leading, endPoint: .trailing))
                    .frame(width: 0.58 * s, height: 0.50 * s)
                    .position(x: 0.50 * s, y: 0.44 * s)
                    .shadow(color: .black.opacity(0.22), radius: 0.03 * s, y: 0.02 * s)
                // Opening: coral, like the background seen through the cuff.
                Ellipse()
                    .fill(LinearGradient(colors: [coral[0], coral[1]], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Ellipse().stroke(.white, lineWidth: 0.012 * s))
                    .frame(width: 0.50 * s, height: 0.11 * s)
                    .position(x: 0.50 * s, y: 0.245 * s)
                // Strap edge: a thin pink line, not a gray cut.
                Capsule().fill(shade)
                    .frame(width: 0.03 * s, height: 0.32 * s)
                    .position(x: 0.60 * s, y: 0.49 * s)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Cylinder seen slightly from above: flat sides, curved bottom edge, top edge = the opening ellipse.
struct CylinderBody: Shape {
    func path(in r: CGRect) -> Path {
        let ry = 0.11 * r.height
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY + ry))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - ry))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY - ry), control: CGPoint(x: r.midX, y: r.maxY + ry))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + ry))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY + ry), control: CGPoint(x: r.midX, y: r.minY - ry))
        p.closeSubpath()
        return p
    }
}

/// Top-right corner.
struct CornerRibbon: View {
    var body: some View {
        Text("OPEN")
            .font(.system(size: 124, weight: .black, design: .rounded))
            .kerning(4)
            .foregroundStyle(ribbonText)
            .frame(width: 900, height: 172)
            .background(Color.white)
            .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
            .rotationEffect(.degrees(45))
            .position(x: canvas - 250, y: 250)
    }
}

enum Look { case light, dark, tinted }

struct Icon: View {
    var look: Look
    var body: some View {
        ZStack {
            switch look {
            case .light: LinearGradient(colors: coral, startPoint: .topLeading, endPoint: .bottomTrailing)
            case .dark: LinearGradient(colors: [Color(red: 0.42, green: 0.12, blue: 0.20), Color(red: 0.16, green: 0.04, blue: 0.09)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
            case .tinted: Color.black
            }
            DepthCuff().frame(width: 720, height: 720)
                .offset(x: -90, y: 70)
            CornerRibbon()
        }
        .frame(width: canvas, height: canvas)
        .clipped()
    }
}

/// Renders opaque (no alpha channel), as the App Store requires for the 1024 icon.
@MainActor func opaquePNG(_ v: some View, _ url: URL, grayscale: Bool = false) {
    let r = ImageRenderer(content: v.frame(width: canvas, height: canvas))
    guard let cg = r.cgImage else { fatalError("render failed") }
    let space = grayscale ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
    let info = grayscale ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
    let ctx = CGContext(data: nil, width: Int(canvas), height: Int(canvas), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)!
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: canvas, height: canvas))
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

MainActor.assumeIsolated {
    var isDir: ObjCBool = false
    guard CommandLine.arguments.count == 2, FileManager.default.fileExists(atPath: CommandLine.arguments[1], isDirectory: &isDir),
          isDir.boolValue else {
        print("usage: swift MakeIcon.swift <existing AppIcon.appiconset folder>")
        exit(1)
    }
    let dir = URL(fileURLWithPath: CommandLine.arguments[1])
    opaquePNG(Icon(look: .light), dir.appendingPathComponent("AppIcon.png"))
    opaquePNG(Icon(look: .dark), dir.appendingPathComponent("AppIcon-dark.png"))
    opaquePNG(Icon(look: .tinted), dir.appendingPathComponent("AppIcon-tinted.png"), grayscale: true)
}
