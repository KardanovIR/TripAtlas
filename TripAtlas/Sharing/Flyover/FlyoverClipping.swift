import CoreGraphics

/// Обрезка линии маршрута по кадру.
///
/// Когда камера стоит над городом, дуга перелёта тянется на десятки тысяч точек за экран.
/// Пунктир при этом считается по всей длине, и кадр рисуется в разы дольше. Поэтому рисуем
/// только видимые куски, а сдвиг пунктира (`offset`) сохраняет его на тех же местах.
enum FlyoverClipping {
    struct Run: Equatable {
        var points: [CGPoint]
        /// Расстояние по линии от её начала до начала куска.
        let offset: CGFloat
    }

    static func visibleRuns(_ points: [CGPoint], in rect: CGRect) -> [Run] {
        var runs: [Run] = []
        var travelled: CGFloat = 0
        var isOpen = false   // предыдущий отрезок дошёл до конца, не выходя за кадр
        for (a, b) in zip(points, points.dropFirst()) {
            let length = hypot(b.x - a.x, b.y - a.y)
            defer { travelled += length }
            guard length > 0 else { continue }
            guard let (t0, t1) = clip(a, b, to: rect) else { isOpen = false; continue }
            let end = CGPoint(x: a.x + (b.x - a.x) * t1, y: a.y + (b.y - a.y) * t1)
            if isOpen && t0 == 0 {
                runs[runs.count - 1].points.append(end)
            } else {
                let start = CGPoint(x: a.x + (b.x - a.x) * t0, y: a.y + (b.y - a.y) * t0)
                runs.append(Run(points: [start, end], offset: travelled + length * t0))
            }
            isOpen = t1 == 1
        }
        return runs
    }

    /// Видимая часть отрезка в долях 0…1 (алгоритм Лианга — Барски).
    static func clip(_ a: CGPoint, _ b: CGPoint, to rect: CGRect) -> (CGFloat, CGFloat)? {
        let dx = b.x - a.x, dy = b.y - a.y
        var t0: CGFloat = 0, t1: CGFloat = 1
        let edges: [(CGFloat, CGFloat)] = [
            (-dx, a.x - rect.minX), (dx, rect.maxX - a.x),
            (-dy, a.y - rect.minY), (dy, rect.maxY - a.y),
        ]
        for (p, q) in edges {
            if p == 0 {
                if q < 0 { return nil }
            } else if p < 0 {
                t0 = max(t0, q / p)
            } else {
                t1 = min(t1, q / p)
            }
            if t0 > t1 { return nil }
        }
        return (t0, t1)
    }
}
