import Foundation

/// I calcoli della sezione «Foto» che non hanno bisogno della libreria (così si possono provare da soli).
enum PhotoMath {
    /// Sotto questa nitidezza una foto è segnalata come sfocata. Tarato su foto vere sfocate di proposito:
    /// prudente, perché è peggio segnalare una foto buona che lasciarne passare una mossa.
    static let blurLimit = 45.0
    /// Lato minimo della miniatura per giudicare la nitidezza: su quelle più piccole sembra tutto nitido.
    static let minSideForSharpness = 400

    /// Nitidezza di un'immagine in grigi (varianza del laplaciano). Si guardano 16 riquadri e contano i 3 più nitidi:
    /// un ritratto con lo sfondo sfocato non è una foto sfocata. nil = immagine piatta o troppo piccola.
    static func sharpness(_ p: [UInt8], width w: Int, height h: Int) -> Double? {
        guard w >= 16, h >= 16, p.count >= w * h else { return nil }
        var sum = 0.0, sq = 0.0
        for i in 0..<(w * h) { let v = Double(p[i]); sum += v; sq += v * v }
        let n = Double(w * h), mean = sum / n
        // Muro, cielo, foto nera: senza contrasto non si può dire se è a fuoco.
        guard (sq / n - mean * mean).squareRoot() >= 12 else { return nil }

        let side = 4
        var scores: [Double] = []
        for ty in 0..<side {
            for tx in 0..<side {
                let x0 = max(1, tx * w / side), x1 = min(w - 1, (tx + 1) * w / side)
                let y0 = max(1, ty * h / side), y1 = min(h - 1, (ty + 1) * h / side)
                guard x1 > x0, y1 > y0 else { continue }
                var s = 0, s2 = 0, c = 0
                for y in y0..<y1 {
                    let row = y * w
                    for x in x0..<x1 {
                        let i = row + x
                        let l = Int(p[i - 1]) + Int(p[i + 1]) + Int(p[i - w]) + Int(p[i + w]) - 4 * Int(p[i])
                        s += l; s2 += l * l; c += 1
                    }
                }
                let m = Double(s) / Double(c)
                scores.append(Double(s2) / Double(c) - m * m)
            }
        }
        let top = scores.sorted(by: >).prefix(3)
        return top.isEmpty ? nil : top.reduce(0, +) / Double(top.count)
    }

    /// Raggruppa gli scatti quasi uguali. Le date devono essere in ordine. Una foto entra in un gruppo solo se somiglia
    /// alla PRIMA del gruppo ed è stata scattata entro `window` secondi dall'ultima: così i gruppi non «scivolano»
    /// da una scena all'altra.
    static func similarGroups(dates: [Date], limit: Double, window: TimeInterval,
                              distance: (Int, Int) -> Double?) -> [[Int]] {
        var open: [[Int]] = []
        var done: [[Int]] = []
        for i in dates.indices {
            let expired = open.filter { dates[i].timeIntervalSince(dates[$0[$0.count - 1]]) > window }
            done += expired.filter { $0.count > 1 }
            open.removeAll { dates[i].timeIntervalSince(dates[$0[$0.count - 1]]) > window }
            var best: (group: Int, d: Double)?
            for g in open.indices {
                guard let d = distance(open[g][0], i), d <= limit else { continue }
                if d < (best?.d ?? .infinity) { best = (g, d) }
            }
            if let best { open[best.group].append(i) } else { open.append([i]) }
        }
        return (done + open.filter { $0.count > 1 }).sorted { $0[0] < $1[0] }
    }
}
