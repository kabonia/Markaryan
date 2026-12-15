import Foundation

// MARK: - Сжатие zlib/Deflate (RFC 1950/1951) для потоков PDF — только Foundation, работает и на Linux.
// LZ77 с хеш‑цепочками и фиксированные коды Хаффмана: для векторных листов это в 4–6 раз меньше несжатого.

enum DrawingDeflate {
    private struct Bits {
        var out: [UInt8] = []
        var acc: UInt32 = 0
        var count: UInt32 = 0
        mutating func put(_ value: UInt32, _ n: UInt32) {
            acc |= value << count
            count += n
            while count >= 8 { out.append(UInt8(acc & 0xFF)); acc >>= 8; count -= 8 }
        }
        /// Код Хаффмана пишется старшим битом вперёд.
        mutating func putCode(_ code: UInt32, _ n: UInt32) {
            var r: UInt32 = 0
            for i in 0..<n where code & (1 << i) != 0 { r |= 1 << (n - 1 - i) }
            put(r, n)
        }
        mutating func flush() { if count > 0 { out.append(UInt8(acc & 0xFF)); acc = 0; count = 0 } }
    }

    private static let lengthBase: [Int] = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra: [UInt32] = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distBase: [Int] = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let distExtra: [UInt32] = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]

    private static func literal(_ bits: inout Bits, _ v: Int) {
        switch v {
        case 0...143: bits.putCode(UInt32(0x30 + v), 8)
        case 144...255: bits.putCode(UInt32(0x190 + v - 144), 9)
        case 256...279: bits.putCode(UInt32(v - 256), 7)
        default: bits.putCode(UInt32(0xC0 + v - 280), 8)
        }
    }

    /// Поток zlib (заголовок, один блок с фиксированными кодами, Adler‑32).
    static func zlib(_ data: [UInt8]) -> [UInt8] {
        var bits = Bits()
        bits.out = [0x78, 0x01]
        bits.put(1, 1)          // BFINAL
        bits.put(1, 2)          // BTYPE = 01 (фиксированные коды)
        let n = data.count
        let window = 32768, hashSize = 1 << 15, maxChain = 48
        var head = [Int](repeating: -1, count: hashSize)
        var prev = [Int](repeating: -1, count: window)
        func hash(_ i: Int) -> Int { (Int(data[i]) << 10 ^ Int(data[i + 1]) << 5 ^ Int(data[i + 2])) & (hashSize - 1) }
        func insert(_ i: Int) {
            guard i + 2 < n else { return }
            let h = hash(i)
            prev[i & (window - 1)] = head[h]
            head[h] = i
        }
        var i = 0
        while i < n {
            var bestLen = 0, bestDist = 0
            if i + 2 < n {
                var cand = head[hash(i)]
                var chain = 0
                while cand >= 0 && i - cand <= window - 1 && chain < maxChain {
                    var l = 0
                    let maxL = min(258, n - i)
                    while l < maxL && data[cand + l] == data[i + l] { l += 1 }
                    if l > bestLen { bestLen = l; bestDist = i - cand; if l == maxL { break } }
                    let next = prev[cand & (window - 1)]
                    if next >= cand { break }
                    cand = next
                    chain += 1
                }
            }
            if bestLen >= 3 {
                var code = 0
                while code + 1 < lengthBase.count && lengthBase[code + 1] <= bestLen { code += 1 }
                literal(&bits, 257 + code)
                bits.put(UInt32(bestLen - lengthBase[code]), lengthExtra[code])
                var dc = 0
                while dc + 1 < distBase.count && distBase[dc + 1] <= bestDist { dc += 1 }
                bits.putCode(UInt32(dc), 5)
                bits.put(UInt32(bestDist - distBase[dc]), distExtra[dc])
                for k in 0..<bestLen { insert(i + k) }
                i += bestLen
            } else {
                literal(&bits, Int(data[i]))
                insert(i)
                i += 1
            }
        }
        literal(&bits, 256)
        bits.flush()
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in data { a = (a + UInt32(byte)) % 65521; b = (b + a) % 65521 }
        let adler = (b << 16) | a
        bits.out += [UInt8(adler >> 24), UInt8((adler >> 16) & 0xFF), UInt8((adler >> 8) & 0xFF), UInt8(adler & 0xFF)]
        return bits.out
    }
}
