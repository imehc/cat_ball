import AppKit
import CoreGraphics
import Foundation

// ==============================================================================
// Gomao（戈矛）品牌图标与启动页高精度矢量渲染脚本（基于 macOS CoreGraphics）
//
// 生成资产清单（全部输出至 assets/icon/）：
//   1. icon.png                 1024x1024 默认/浅色主图标（青玉渐变底 + 纯白冰青戈矛）
//   2. icon_dark.png            1024x1024 夜间模式图标（深黑曜炭底 + 发光青玉戈矛，iOS 18 Dark）
//   3. icon_tinted.png          1024x1024 着色图标（深灰底 + 纯白剪影，iOS 18 Tinted）
//   4. icon_foreground.png      1024x1024 Android Adaptive Icon 前景图（58% 安全圆）
//   5. icon_monochrome.png      1024x1024 Android 13+ Monochrome 单色主题图标（透明底纯白剪影）
//   6. splash_logo_light.png    1152x1152 浅色启动页标志（Android 12 768px 安全圆）
//   7. splash_logo_dark.png     1152x1152 深色启动页标志（Android 12 夜间 + iOS 深色启动页）
//   8. splash_branding_light.png 800x200  浅色启动页底部品牌字标（Gomao · 戈矛）
//   9. splash_branding_dark.png  800x200  深色启动页底部品牌字标（Gomao · 戈矛）
// ==============================================================================

func renderPNG(
  width: Int,
  height: Int,
  opaque: Bool,
  outputPath: String,
  draw: (CGContext, CGFloat, CGFloat) -> Void
) {
  let colorSpace = CGColorSpaceCreateDeviceRGB()
  let bitmapInfo = opaque
      ? CGImageAlphaInfo.noneSkipLast.rawValue
      : CGImageAlphaInfo.premultipliedLast.rawValue
  guard let ctx = CGContext(
    data: nil,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: width * 4,
    space: colorSpace,
    bitmapInfo: bitmapInfo
  ) else {
    fatalError("无法创建 CGContext")
  }

  ctx.setAllowsAntialiasing(true)
  ctx.setShouldAntialias(true)
  ctx.interpolationQuality = .high

  let w = CGFloat(width)
  let h = CGFloat(height)
  ctx.translateBy(x: 0, y: h)
  ctx.scaleBy(x: 1, y: -1)

  draw(ctx, w, h)

  guard let cgImage = ctx.makeImage() else {
    fatalError("无法生成 CGImage")
  }
  let rep = NSBitmapImageRep(cgImage: cgImage)
  rep.size = NSSize(width: width, height: height)
  guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fatalError("无法编码 PNG")
  }
  try! pngData.write(to: URL(fileURLWithPath: outputPath))
  print("Generated: \(outputPath) (\(width)x\(height))")
}

func cgColor(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
  let r = CGFloat((hex >> 16) & 0xFF) / 255.0
  let g = CGFloat((hex >> 8) & 0xFF) / 255.0
  let b = CGFloat(hex & 0xFF) / 255.0
  return CGColor(
    colorSpace: CGColorSpaceCreateDeviceRGB(),
    components: [r, g, b, alpha]
  )!
}

func fillLinearGradient(
  _ ctx: CGContext,
  path: CGPath,
  colors: [CGColor],
  locations: [CGFloat],
  start: CGPoint,
  end: CGPoint
) {
  ctx.saveGState()
  ctx.addPath(path)
  ctx.clip()
  let grad = CGGradient(
    colorsSpace: CGColorSpaceCreateDeviceRGB(),
    colors: colors as CFArray,
    locations: locations
  )!
  ctx.drawLinearGradient(
    grad,
    start: start,
    end: end,
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
  )
  ctx.restoreGState()
}

enum EmblemStyle {
  case onBrandTeal
  case onDarkObsidian
  case onLightCanvas
  case monochromeWhite
}

/// 在 512x512 虚拟画布内绘制「戈矛（Gomao）」核心几何标志
func drawGomaoEmblem(_ ctx: CGContext, rect: CGRect, style: EmblemStyle) {
  ctx.saveGState()
  let scale = min(rect.width, rect.height) / 512.0
  let offsetX = rect.origin.x + (rect.width - 512.0 * scale) / 2.0
  let offsetY = rect.origin.y + (rect.height - 512.0 * scale) / 2.0
  ctx.translateBy(x: offsetX, y: offsetY)
  ctx.scaleBy(x: scale, y: scale)

  if style == .onDarkObsidian {
    ctx.saveGState()
    let glowColors = [
      cgColor(0x3CC4B6, alpha: 0.28),
      cgColor(0x0E8A7D, alpha: 0.0),
    ] as CFArray
    let glow = CGGradient(
      colorsSpace: CGColorSpaceCreateDeviceRGB(),
      colors: glowColors,
      locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(
      glow,
      startCenter: CGPoint(x: 256, y: 245),
      startRadius: 0,
      endCenter: CGPoint(x: 256, y: 245),
      endRadius: 215,
      options: []
    )
    ctx.restoreGState()
  }

  let leftSpear = CGMutablePath()
  leftSpear.move(to: CGPoint(x: 256, y: 58))
  leftSpear.addLine(to: CGPoint(x: 174, y: 274))
  leftSpear.addLine(to: CGPoint(x: 256, y: 238))
  leftSpear.closeSubpath()

  // 右立面底缘精确收齐于戈刃上沿，彻底消除斜刃下方露角
  let rightSpear = CGMutablePath()
  rightSpear.move(to: CGPoint(x: 256, y: 58))
  rightSpear.addLine(to: CGPoint(x: 330, y: 248))
  rightSpear.addLine(to: CGPoint(x: 256, y: 238))
  rightSpear.closeSubpath()

  let tailLeft = CGMutablePath()
  tailLeft.move(to: CGPoint(x: 256, y: 286))
  tailLeft.addLine(to: CGPoint(x: 216, y: 346))
  tailLeft.addLine(to: CGPoint(x: 256, y: 452))
  tailLeft.closeSubpath()

  let tailRight = CGMutablePath()
  tailRight.move(to: CGPoint(x: 256, y: 286))
  tailRight.addLine(to: CGPoint(x: 296, y: 346))
  tailRight.addLine(to: CGPoint(x: 256, y: 452))
  tailRight.closeSubpath()

  let geBlade = CGMutablePath()
  geBlade.move(to: CGPoint(x: 84, y: 322))
  geBlade.addLine(to: CGPoint(x: 242, y: 248))
  geBlade.addLine(to: CGPoint(x: 428, y: 184))
  geBlade.addLine(to: CGPoint(x: 362, y: 268))
  geBlade.addLine(to: CGPoint(x: 244, y: 294))
  geBlade.addLine(to: CGPoint(x: 118, y: 358))
  geBlade.closeSubpath()

  let spark = CGMutablePath()
  spark.move(to: CGPoint(x: 256, y: 222))
  spark.addCurve(
    to: CGPoint(x: 286, y: 252),
    control1: CGPoint(x: 258, y: 244),
    control2: CGPoint(x: 264, y: 250)
  )
  spark.addCurve(
    to: CGPoint(x: 256, y: 282),
    control1: CGPoint(x: 264, y: 254),
    control2: CGPoint(x: 258, y: 260)
  )
  spark.addCurve(
    to: CGPoint(x: 226, y: 252),
    control1: CGPoint(x: 254, y: 260),
    control2: CGPoint(x: 248, y: 254)
  )
  spark.addCurve(
    to: CGPoint(x: 256, y: 222),
    control1: CGPoint(x: 248, y: 250),
    control2: CGPoint(x: 254, y: 244)
  )
  spark.closeSubpath()

  switch style {
  case .onBrandTeal:
    fillLinearGradient(
      ctx,
      path: leftSpear,
      colors: [cgColor(0xFFFFFF), cgColor(0xE8FDFB)],
      locations: [0.0, 1.0],
      start: CGPoint(x: 256, y: 64),
      end: CGPoint(x: 185, y: 282)
    )
    fillLinearGradient(
      ctx,
      path: rightSpear,
      colors: [cgColor(0xD3F9F4), cgColor(0x88E5DA)],
      locations: [0.0, 1.0],
      start: CGPoint(x: 256, y: 64),
      end: CGPoint(x: 342, y: 282)
    )
    fillLinearGradient(
      ctx,
      path: tailLeft,
      colors: [cgColor(0xFFFFFF, alpha: 0.96), cgColor(0xBCEFE8, alpha: 0.92)],
      locations: [0.0, 1.0],
      start: CGPoint(x: 256, y: 266),
      end: CGPoint(x: 256, y: 446)
    )
    fillLinearGradient(
      ctx,
      path: tailRight,
      colors: [cgColor(0x9BE9DF, alpha: 0.9), cgColor(0x5BD2C5, alpha: 0.85)],
      locations: [0.0, 1.0],
      start: CGPoint(x: 256, y: 266),
      end: CGPoint(x: 256, y: 446)
    )
    fillLinearGradient(
      ctx,
      path: geBlade,
      colors: [cgColor(0x88E8DC), cgColor(0xE9FFFC), cgColor(0xFFFFFF)],
      locations: [0.0, 0.55, 1.0],
      start: CGPoint(x: 90, y: 335),
      end: CGPoint(x: 422, y: 190)
    )
    ctx.setFillColor(cgColor(0x0A6F65, alpha: 0.92))
    ctx.addPath(spark)
    ctx.fillPath()

  case .onDarkObsidian:
    fillLinearGradient(
      ctx,
      path: leftSpear,
      colors: [cgColor(0xFFFFFF), cgColor(0xD5FAF5), cgColor(0x76E7DB)],
      locations: [0.0, 0.55, 1.0],
      start: CGPoint(x: 256, y: 64),
      end: CGPoint(x: 185, y: 282)
    )
    fillLinearGradient(
      ctx,
      path: rightSpear,
      colors: [cgColor(0x52E8D8), cgColor(0x14A394), cgColor(0x0A665D)],
      locations: [0.0, 0.52, 1.0],
      start: CGPoint(x: 256, y: 64),
      end: CGPoint(x: 342, y: 282)
    )
    fillLinearGradient(
      ctx,
      path: tailLeft,
      colors: [cgColor(0xB8F5EE), cgColor(0x28B8A8)],
      locations: [0.0, 1.0],
      start: CGPoint(x: 256, y: 266),
      end: CGPoint(x: 256, y: 446)
    )
    fillLinearGradient(
      ctx,
      path: tailRight,
      colors: [cgColor(0x14A394), cgColor(0x08574F)],
      locations: [0.0, 1.0],
      start: CGPoint(x: 256, y: 266),
      end: CGPoint(x: 256, y: 446)
    )
    fillLinearGradient(
      ctx,
      path: geBlade,
      colors: [cgColor(0x0E8A7D), cgColor(0x4EE8D8), cgColor(0xF2FFFD)],
      locations: [0.0, 0.5, 1.0],
      start: CGPoint(x: 90, y: 335),
      end: CGPoint(x: 422, y: 190)
    )
    ctx.setFillColor(cgColor(0xFFFFFF, alpha: 0.98))
    ctx.addPath(spark)
    ctx.fillPath()

  case .onLightCanvas:
    fillLinearGradient(
      ctx,
      path: leftSpear,
      colors: [cgColor(0x1BC2B0), cgColor(0x0E8A7D), cgColor(0x09635A)],
      locations: [0.0, 0.55, 1.0],
      start: CGPoint(x: 256, y: 64),
      end: CGPoint(x: 185, y: 282)
    )
    fillLinearGradient(
      ctx,
      path: rightSpear,
      colors: [cgColor(0x0C7469), cgColor(0x084C45), cgColor(0x05332E)],
      locations: [0.0, 0.55, 1.0],
      start: CGPoint(x: 256, y: 64),
      end: CGPoint(x: 342, y: 282)
    )
    fillLinearGradient(
      ctx,
      path: tailLeft,
      colors: [cgColor(0x14A394), cgColor(0x0A655C)],
      locations: [0.0, 1.0],
      start: CGPoint(x: 256, y: 266),
      end: CGPoint(x: 256, y: 446)
    )
    fillLinearGradient(
      ctx,
      path: tailRight,
      colors: [cgColor(0x09534B), cgColor(0x05302C)],
      locations: [0.0, 1.0],
      start: CGPoint(x: 256, y: 266),
      end: CGPoint(x: 256, y: 446)
    )
    fillLinearGradient(
      ctx,
      path: geBlade,
      colors: [cgColor(0x07453F), cgColor(0x0E8A7D), cgColor(0x3CD4C5)],
      locations: [0.0, 0.52, 1.0],
      start: CGPoint(x: 90, y: 335),
      end: CGPoint(x: 422, y: 190)
    )
    ctx.setFillColor(cgColor(0xFFFFFF, alpha: 0.98))
    ctx.addPath(spark)
    ctx.fillPath()

  case .monochromeWhite:
    // 使用实色灰度层级（无半透明叠影），同时在中心镂空星芒提升辨识度
    ctx.setFillColor(cgColor(0xFFFFFF))
    ctx.addPath(leftSpear)
    ctx.fillPath()
    ctx.setFillColor(cgColor(0xC8CDD2))
    ctx.addPath(rightSpear)
    ctx.fillPath()
    ctx.setFillColor(cgColor(0xE8ECEF))
    ctx.addPath(tailLeft)
    ctx.fillPath()
    ctx.setFillColor(cgColor(0xB4BBC2))
    ctx.addPath(tailRight)
    ctx.fillPath()
    ctx.setFillColor(cgColor(0xF5F7F9))
    ctx.addPath(geBlade)
    ctx.fillPath()
  }

  ctx.restoreGState()
}

/// 渲染启动页底部品牌字标（Gomao · 戈矛）
func renderBrandingWordmark(outputPath: String, darkBackground: Bool) {
  let width = 800
  let height = 200
  let image = NSImage(size: NSSize(width: width, height: height))
  image.lockFocus()
  NSColor.clear.setFill()
  NSRect(x: 0, y: 0, width: width, height: height).fill()

  let mainColor = darkBackground
      ? NSColor(calibratedRed: 0.92, green: 0.95, blue: 0.96, alpha: 0.92)
      : NSColor(calibratedRed: 0.08, green: 0.11, blue: 0.13, alpha: 0.88)
  let subColor = darkBackground
      ? NSColor(calibratedRed: 0.24, green: 0.77, blue: 0.71, alpha: 0.90)
      : NSColor(calibratedRed: 0.055, green: 0.541, blue: 0.490, alpha: 0.90)

  let paragraph = NSMutableParagraphStyle()
  paragraph.alignment = .center

  let titleAttr = NSMutableAttributedString(
    string: "Gomao",
    attributes: [
      .font: NSFont.systemFont(ofSize: 56, weight: .semibold),
      .foregroundColor: mainColor,
      .kern: 1.5,
      .paragraphStyle: paragraph,
    ]
  )
  titleAttr.append(
    NSAttributedString(
      string: "  ·  ",
      attributes: [
        .font: NSFont.systemFont(ofSize: 48, weight: .light),
        .foregroundColor: subColor,
        .paragraphStyle: paragraph,
      ]
    )
  )
  titleAttr.append(
    NSAttributedString(
      string: "戈矛",
      attributes: [
        .font: NSFont.systemFont(ofSize: 52, weight: .medium),
        .foregroundColor: mainColor,
        .kern: 4.0,
        .paragraphStyle: paragraph,
      ]
    )
  )

  titleAttr.draw(in: NSRect(x: 0, y: 64, width: CGFloat(width), height: 80))

  let rep = NSBitmapImageRep(
    focusedViewRect: NSRect(x: 0, y: 0, width: width, height: height)
  )!
  image.unlockFocus()
  let data = rep.representation(using: .png, properties: [:])!
  try! data.write(to: URL(fileURLWithPath: outputPath))
  print("Generated: \(outputPath) (\(width)x\(height))")
}

let projectRoot = FileManager.default.currentDirectoryPath
let iconDir = "\(projectRoot)/assets/icon"

// 1. 默认 / 浅色主图标 1024x1024
renderPNG(width: 1024, height: 1024, opaque: true, outputPath: "\(iconDir)/icon.png") { ctx, w, h in
  let bgPath = CGPath(rect: CGRect(x: 0, y: 0, width: w, height: h), transform: nil)
  fillLinearGradient(
    ctx,
    path: bgPath,
    colors: [cgColor(0x1BB5A4), cgColor(0x0E8A7D), cgColor(0x075850)],
    locations: [0.0, 0.55, 1.0],
    start: CGPoint(x: w * 0.25, y: 0),
    end: CGPoint(x: w * 0.75, y: h)
  )
  ctx.saveGState()
  let sheen = CGGradient(
    colorsSpace: CGColorSpaceCreateDeviceRGB(),
    colors: [cgColor(0xFFFFFF, alpha: 0.22), cgColor(0xFFFFFF, alpha: 0.0)] as CFArray,
    locations: [0.0, 1.0]
  )!
  ctx.drawRadialGradient(
    sheen,
    startCenter: CGPoint(x: w * 0.5, y: h * 0.1),
    startRadius: 0,
    endCenter: CGPoint(x: w * 0.5, y: h * 0.22),
    endRadius: w * 0.65,
    options: []
  )
  ctx.restoreGState()
  drawGomaoEmblem(
    ctx,
    rect: CGRect(x: w * 0.11, y: h * 0.11, width: w * 0.78, height: h * 0.78),
    style: .onBrandTeal
  )
}

// 2. 夜间模式应用图标 1024x1024（iOS 18 Dark AppIcon & macOS Dark）
renderPNG(width: 1024, height: 1024, opaque: true, outputPath: "\(iconDir)/icon_dark.png") { ctx, w, h in
  let bgPath = CGPath(rect: CGRect(x: 0, y: 0, width: w, height: h), transform: nil)
  fillLinearGradient(
    ctx,
    path: bgPath,
    colors: [cgColor(0x1B2226), cgColor(0x11161A), cgColor(0x090C0E)],
    locations: [0.0, 0.55, 1.0],
    start: CGPoint(x: w * 0.5, y: 0),
    end: CGPoint(x: w * 0.5, y: h)
  )
  ctx.saveGState()
  let topGlow = CGGradient(
    colorsSpace: CGColorSpaceCreateDeviceRGB(),
    colors: [cgColor(0x3CC4B6, alpha: 0.18), cgColor(0x3CC4B6, alpha: 0.0)] as CFArray,
    locations: [0.0, 1.0]
  )!
  ctx.drawRadialGradient(
    topGlow,
    startCenter: CGPoint(x: w * 0.5, y: h * 0.14),
    startRadius: 0,
    endCenter: CGPoint(x: w * 0.5, y: h * 0.28),
    endRadius: w * 0.62,
    options: []
  )
  ctx.restoreGState()
  drawGomaoEmblem(
    ctx,
    rect: CGRect(x: w * 0.11, y: h * 0.11, width: w * 0.78, height: h * 0.78),
    style: .onDarkObsidian
  )
}

// 2b. iOS 18 夜间透明前景图 1024x1024（供 flutter_launcher_icons image_path_ios_dark_transparent 使用）
renderPNG(width: 1024, height: 1024, opaque: false, outputPath: "\(iconDir)/icon_dark_transparent.png") { ctx, w, h in
  drawGomaoEmblem(
    ctx,
    rect: CGRect(x: w * 0.11, y: h * 0.11, width: w * 0.78, height: h * 0.78),
    style: .onDarkObsidian
  )
}

// 3. iOS 18 Tinted 着色图标 1024x1024
renderPNG(width: 1024, height: 1024, opaque: true, outputPath: "\(iconDir)/icon_tinted.png") { ctx, w, h in
  let bgPath = CGPath(rect: CGRect(x: 0, y: 0, width: w, height: h), transform: nil)
  fillLinearGradient(
    ctx,
    path: bgPath,
    colors: [cgColor(0x2A2D30), cgColor(0x141618)],
    locations: [0.0, 1.0],
    start: CGPoint(x: w * 0.5, y: 0),
    end: CGPoint(x: w * 0.5, y: h)
  )
  drawGomaoEmblem(
    ctx,
    rect: CGRect(x: w * 0.11, y: h * 0.11, width: w * 0.78, height: h * 0.78),
    style: .monochromeWhite
  )
}

// 4. Android Adaptive Icon 前景图 1024x1024（安全圆内居中）
renderPNG(width: 1024, height: 1024, opaque: false, outputPath: "\(iconDir)/icon_foreground.png") { ctx, w, h in
  drawGomaoEmblem(
    ctx,
    rect: CGRect(x: w * 0.21, y: h * 0.21, width: w * 0.58, height: h * 0.58),
    style: .onBrandTeal
  )
}

// 5. Android 13+ Monochrome 单色主题图标 1024x1024
renderPNG(width: 1024, height: 1024, opaque: false, outputPath: "\(iconDir)/icon_monochrome.png") { ctx, w, h in
  drawGomaoEmblem(
    ctx,
    rect: CGRect(x: w * 0.22, y: h * 0.22, width: w * 0.56, height: h * 0.56),
    style: .monochromeWhite
  )
}

// 6. 浅色启动页中央图标 1152x1152
renderPNG(width: 1152, height: 1152, opaque: false, outputPath: "\(iconDir)/splash_logo_light.png") { ctx, w, h in
  drawGomaoEmblem(
    ctx,
    rect: CGRect(x: w * 0.24, y: h * 0.24, width: w * 0.52, height: h * 0.52),
    style: .onLightCanvas
  )
}

// 7. 深色启动页中央图标 1152x1152
renderPNG(width: 1152, height: 1152, opaque: false, outputPath: "\(iconDir)/splash_logo_dark.png") { ctx, w, h in
  drawGomaoEmblem(
    ctx,
    rect: CGRect(x: w * 0.24, y: h * 0.24, width: w * 0.52, height: h * 0.52),
    style: .onDarkObsidian
  )
}

// 8. 启动页底部品牌字标（浅色 / 夜间）
renderBrandingWordmark(outputPath: "\(iconDir)/splash_branding_light.png", darkBackground: false)
renderBrandingWordmark(outputPath: "\(iconDir)/splash_branding_dark.png", darkBackground: true)
