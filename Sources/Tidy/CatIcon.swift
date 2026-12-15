// Murr — котик для строки меню: сидит, моргает и время от времени облизывает лапку.
// Рисуется кодом (чёрно-белый «шаблон»: macOS сама красит его под светлую/тёмную строку меню).
import AppKit
import SwiftUI

enum CatIcon {
    /// eyes: 0 — открыты, 1 — довольные «^ ^»; paw: 0 — внизу, 1 — у рта; tongue: 0 — нет, 1 — высунут, 2 — лижет лапку.
    static func frame(eyes: Int, paw: CGFloat, tongue: Int) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            NSColor.black.setFill()
            NSColor.black.setStroke()
            // голова и уши
            let head = NSBezierPath(ovalIn: NSRect(x: 2.5, y: 3.2, width: 13, height: 10.4))
            head.fill()
            for (a, b, c) in [(NSPoint(x: 3.0, y: 10.2), NSPoint(x: 3.6, y: 17.0), NSPoint(x: 8.2, y: 12.6)),
                              (NSPoint(x: 15.0, y: 10.2), NSPoint(x: 14.4, y: 17.0), NSPoint(x: 9.8, y: 12.6))] {
                let ear = NSBezierPath()
                ear.move(to: a); ear.line(to: b); ear.line(to: c); ear.close()
                ear.fill()
            }
            // вырезаем глаза, нос и рот (прозрачным)
            ctx.setBlendMode(.clear)
            if eyes == 0 {
                NSBezierPath(ovalIn: NSRect(x: 5.4, y: 8.6, width: 2.3, height: 2.6)).fill()
                NSBezierPath(ovalIn: NSRect(x: 10.3, y: 8.6, width: 2.3, height: 2.6)).fill()
            } else {
                for x in [5.2, 10.1] as [CGFloat] {
                    let e = NSBezierPath()
                    e.move(to: NSPoint(x: x, y: 9.0)); e.line(to: NSPoint(x: x + 1.35, y: 10.4)); e.line(to: NSPoint(x: x + 2.7, y: 9.0))
                    e.lineWidth = 1.1; e.lineCapStyle = .round; e.lineJoinStyle = .round
                    e.stroke()
                }
            }
            let nose = NSBezierPath()
            nose.move(to: NSPoint(x: 8.2, y: 7.6)); nose.line(to: NSPoint(x: 9.8, y: 7.6)); nose.line(to: NSPoint(x: 9.0, y: 6.7)); nose.close()
            nose.fill()
            if tongue > 0 {
                // открытый ротик
                NSBezierPath(ovalIn: NSRect(x: 7.6, y: 4.2, width: 2.8, height: 2.0)).fill()
            }
            // лапка: сначала вырезаем контур, потом рисуем саму лапку
            let py: CGFloat = 0.2 + paw * 3.6, px: CGFloat = 12.6 - paw * 1.6
            let pawRect = NSRect(x: px, y: py, width: 4.4, height: 4.6)
            if paw > 0 {
                NSBezierPath(roundedRect: pawRect.insetBy(dx: -1.0, dy: -1.0), xRadius: 2.8, yRadius: 2.8).fill()
            }
            ctx.setBlendMode(.normal)
            if paw > 0 { NSBezierPath(roundedRect: pawRect, xRadius: 2.2, yRadius: 2.2).fill() }
            // язычок
            if tongue == 1 {
                NSBezierPath(roundedRect: NSRect(x: 8.0, y: 2.0, width: 2.0, height: 3.2), xRadius: 1.0, yRadius: 1.0).fill()
            } else if tongue == 2 {
                let t = NSBezierPath(roundedRect: NSRect(x: 8.4, y: 3.0, width: 3.6, height: 1.8), xRadius: 0.9, yRadius: 0.9)
                t.fill()
            }
            return true
        }
        img.isTemplate = true
        return img
    }

    static let frames: [NSImage] = [
        frame(eyes: 0, paw: 0, tongue: 0),      // 0 сидит
        frame(eyes: 1, paw: 0, tongue: 0),      // 1 моргнул
        frame(eyes: 1, paw: 0.6, tongue: 0),    // 2 поднимает лапку
        frame(eyes: 1, paw: 1, tongue: 1),      // 3 язычок
        frame(eyes: 1, paw: 1, tongue: 2),      // 4 лижет лапку
    ]

    /// Короткие сценки (шаг 0,18 с). Между ними кот сидит неподвижно и процессор не тратит.
    static let blink: [Int] = [1, 0]
    static let lick: [Int] = [1, 2, 3, 4, 3, 4, 3, 4, 3, 2, 1, 0]
}

/// Крутит кадры, только когда котик действительно показан в строке меню.
final class CatAnimator: ObservableObject {
    static let shared = CatAnimator()
    @Published private(set) var frame = 0
    private var queue: [Int] = []
    private var timer: Timer?
    private var episode = 0

    var active = false {
        didSet {
            guard active != oldValue else { return }
            stop()
            if active { schedule(after: 3) } else if frame != 0 { frame = 0 }
        }
    }

    private func stop() { timer?.invalidate(); timer = nil; queue = [] }

    /// Ждём, потом играем сценку: чаще моргает, примерно каждый третий раз облизывает лапку.
    private func schedule(after s: Double) {
        let t = Timer(timeInterval: s, repeats: false) { [weak self] _ in self?.play() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func play() {
        guard active else { return }
        episode += 1
        queue = episode % 3 == 0 ? CatIcon.lick : CatIcon.blink
        let t = Timer(timeInterval: 0.18, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard !queue.isEmpty else {
            stop()
            if active { schedule(after: Double.random(in: 5...9)) }
            return
        }
        let f = queue.removeFirst()
        if f != frame { frame = f }
    }
}
