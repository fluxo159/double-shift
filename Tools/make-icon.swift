// Рисует иконку приложения: оранжевая плитка и две клавиши Shift.
// Запуск: swift Tools/make-icon.swift Assets/AppIcon.png
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()

// Плитка по сетке иконок macOS: 824 × 824, скругление 185, лёгкая тень
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
shadow.shadowBlurRadius = 28
shadow.shadowOffset = NSSize(width: 0, height: -12)
NSGraphicsContext.saveGraphicsState()
shadow.set()
let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
NSGradient(starting: NSColor(srgbRed: 1.0, green: 0.44, blue: 0.20, alpha: 1),
           ending: NSColor(srgbRed: 0.90, green: 0.30, blue: 0.07, alpha: 1))!.draw(in: tilePath, angle: -90)
NSGraphicsContext.restoreGraphicsState()

// Две клавиши: белые, с «толщиной» снизу и стрелкой ⇧
func key(_ x: CGFloat, pressed: Bool) {
    let w: CGFloat = 300, h: CGFloat = 300, depth: CGFloat = pressed ? 10 : 30
    let y: CGFloat = 340 - (pressed ? 0 : 0)
    let base = NSRect(x: x, y: y - depth, width: w, height: h)
    NSColor(srgbRed: 0.80, green: 0.80, blue: 0.83, alpha: 1).setFill()
    NSBezierPath(roundedRect: base, xRadius: 56, yRadius: 56).fill()
    let top = NSRect(x: x, y: y, width: w, height: h)
    NSColor.white.setFill()
    NSBezierPath(roundedRect: top, xRadius: 56, yRadius: 56).fill()
    // Стрелка Shift: контур
    let cx = x + w / 2, cy = y + h / 2 + 6
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: cx, y: cy + 92))
    arrow.line(to: NSPoint(x: cx + 92, y: cy - 4))
    arrow.line(to: NSPoint(x: cx + 42, y: cy - 4))
    arrow.line(to: NSPoint(x: cx + 42, y: cy - 82))
    arrow.line(to: NSPoint(x: cx - 42, y: cy - 82))
    arrow.line(to: NSPoint(x: cx - 42, y: cy - 4))
    arrow.line(to: NSPoint(x: cx - 92, y: cy - 4))
    arrow.close()
    arrow.lineJoinStyle = .round
    arrow.lineWidth = 22
    NSColor(srgbRed: 0.90, green: 0.30, blue: 0.07, alpha: 1).setStroke()
    arrow.stroke()
}
key(176, pressed: false)
key(548, pressed: false)

image.unlockFocus()
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("icon:", out)
