import Foundation

// MARK: - Заполнитель: любой сохраняемый тип — со всеми полями сразу
// Прежний формат — не то, что мы о нём помним, а всё, что умел писать код той сборки. Заполнитель притворяется файлом, в котором есть
// каждое поле: числа и слова разные, у перечислений по очереди все случаи. Одинаковое `seed` — одинаковый образец.

final class FillState {
    var n: Int
    /// Значения перечислений, у которых нет `allCases`: «Remark.Status» → [open, sent, …].
    var cases: [String: [String]]
    var used: [String: Int] = [:]
    /// Свои значения по имени поля: «projectPhotos.filename» → …
    var given: [String: (Int) -> Any]
    init(seed: Int, cases: [String: [String]], given: [String: (Int) -> Any]) { n = seed; self.cases = cases; self.given = given }
    func next() -> Int { n += 1; return n }
    func turn(_ name: String) -> Int { defer { used[name, default: 0] += 1 }; return used[name, default: 0] }
}

struct FillKey: CodingKey {
    var stringValue: String
    var intValue: Int?
    init(stringValue: String) { self.stringValue = stringValue }
    init(intValue: Int) { stringValue = "\(intValue)"; self.intValue = intValue }
}

struct Fill: Decoder {
    let state: FillState
    var codingPath: [CodingKey] = []
    var type = ""
    var userInfo: [CodingUserInfoKey: Any] { [:] }

    static func make<T: Decodable>(_ type: T.Type, seed: Int = 0, cases: [String: [String]] = [:], given: [String: (Int) -> Any] = [:]) throws -> T {
        try Fill(state: FillState(seed: seed, cases: cases, given: given)).value(type, FillKey(stringValue: "\(type)"))
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> { KeyedDecodingContainer(Fields<Key>(decoder: self)) }
    func unkeyedContainer() throws -> UnkeyedDecodingContainer { Items(decoder: self) }
    func singleValueContainer() throws -> SingleValueDecodingContainer { One(decoder: self) }

    static func name(_ type: Any.Type) -> String { String(reflecting: type).split(separator: ".").dropFirst().joined(separator: ".") }

    func value<T: Decodable>(_ type: T.Type, _ key: CodingKey) throws -> T {
        let n = state.next(), path = (codingPath + [key]).map(\.stringValue).filter { Int($0) == nil }
        for length in 1...max(1, path.count) {
            if let make = state.given[path.suffix(length).joined(separator: ".")], let given = make(n) as? T { return given }
        }
        switch type {
        case is UUID.Type: return UUID(uuidString: String(format: "%08X-0000-4000-8000-%012X", n, n)) as! T
        case is Date.Type: return Date(timeIntervalSinceReferenceDate: 818_000_000 + Double(n) * 3600) as! T
        case is Data.Type: return Data("картинка \(n)".utf8) as! T
        case is String.Type: return "\(key.stringValue) \(n)" as! T
        case is Bool.Type: return true as! T
        case is Double.Type: return Double(n) + 0.5 as! T
        case is Float.Type: return Float(n) + 0.5 as! T
        case is Int.Type: return n as! T
        case let whole as any FixedWidthInteger.Type: return Self.whole(whole, n) as! T
        case is SIMD2<Float>.Type: return SIMD2<Float>(Float(n), 2) as! T
        case is SIMD3<Float>.Type: return SIMD3<Float>(Float(n), 2, 3) as! T
        case is SIMD4<Float>.Type: return SIMD4<Float>(Float(n), 2, 3, 4) as! T
        case is URL.Type: return URL(string: "https://example.com/\(n)") as! T
        default: break
        }
        if let list = type as? any CaseIterable.Type, let all = Self.all(list) as? [T], !all.isEmpty { return all[state.turn("\(type)") % all.count] }
        return try T(from: Fill(state: state, codingPath: codingPath + [key], type: Self.name(type)))
    }

    private static func whole<I: FixedWidthInteger>(_ type: I.Type, _ n: Int) -> Any { I(n % 100) }
    private static func all<C: CaseIterable>(_ type: C.Type) -> Any { Array(type.allCases) }

    struct Fields<Key: CodingKey>: KeyedDecodingContainerProtocol {
        let decoder: Fill
        var codingPath: [CodingKey] { decoder.codingPath }
        /// Словарь спрашивает ключи — даём два; тип с полями просит их сам по имени.
        var allKeys: [Key] { [Key(stringValue: "1"), Key(stringValue: "2")].compactMap { $0 } }
        func contains(_ key: Key) -> Bool { true }
        func decodeNil(forKey key: Key) throws -> Bool { false }
        func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T { try decoder.value(type, key) }
        func nestedContainer<N: CodingKey>(keyedBy type: N.Type, forKey key: Key) throws -> KeyedDecodingContainer<N> { try inside(key).container(keyedBy: type) }
        func nestedUnkeyedContainer(forKey key: Key) throws -> UnkeyedDecodingContainer { try inside(key).unkeyedContainer() }
        func superDecoder() throws -> Decoder { decoder }
        func superDecoder(forKey key: Key) throws -> Decoder { inside(key) }
        private func inside(_ key: Key) -> Fill { Fill(state: decoder.state, codingPath: decoder.codingPath + [key]) }
    }

    struct Items: UnkeyedDecodingContainer {
        let decoder: Fill
        var codingPath: [CodingKey] { decoder.codingPath }
        /// По две записи в списке; глубже — по одной, чтобы образец не разрастался.
        var count: Int? { decoder.codingPath.count > 7 ? 1 : 2 }
        var currentIndex = 0
        var isAtEnd: Bool { currentIndex >= count! }
        init(decoder: Fill) { self.decoder = decoder }
        mutating func decodeNil() throws -> Bool { false }
        mutating func decode<T: Decodable>(_ type: T.Type) throws -> T { defer { currentIndex += 1 }; return try decoder.value(type, FillKey(intValue: currentIndex)) }
        mutating func nestedContainer<N: CodingKey>(keyedBy type: N.Type) throws -> KeyedDecodingContainer<N> { currentIndex += 1; return try decoder.container(keyedBy: type) }
        mutating func nestedUnkeyedContainer() throws -> UnkeyedDecodingContainer { currentIndex += 1; return try decoder.unkeyedContainer() }
        mutating func superDecoder() throws -> Decoder { decoder }
    }

    struct One: SingleValueDecodingContainer {
        let decoder: Fill
        var codingPath: [CodingKey] { decoder.codingPath }
        func decodeNil() -> Bool { false }
        func decode<T: Decodable>(_ type: T.Type) throws -> T {
            if let list = decoder.state.cases[decoder.type], !list.isEmpty {
                let raw = list[decoder.state.turn(decoder.type) % list.count]
                if let text = raw as? T { return text }
                if let number = Int(raw) as? T { return number }
            }
            return try decoder.value(type, decoder.codingPath.last ?? FillKey(stringValue: "значение"))
        }
    }
}

// MARK: - Что пропало между двумя записями

/// Каждое поле первой записи есть во второй с тем же значением? Возвращает пути, которых нет или которые изменились.
func lost(_ before: Any, _ after: Any?, _ path: String = "") -> [String] {
    if let map = before as? [String: Any] {
        guard let other = after as? [String: Any] else { return [path + ": нет"] }
        return map.keys.sorted().flatMap { lost(map[$0]!, other[$0], path + (path.isEmpty ? "" : ".") + $0) }
    }
    if let list = before as? [Any] {
        guard let other = after as? [Any] else { return [path + ": нет"] }
        if list.count != other.count { return ["\(path): было \(list.count), стало \(other.count)"] }
        // Множества пишутся в любом порядке.
        if let a = list as? [String], let b = other as? [String] { return a.sorted() == b.sorted() ? [] : ["\(path): \(a.sorted()) → \(b.sorted())"] }
        if let a = list as? [Double], let b = other as? [Double], a.sorted() == b.sorted() { return [] }
        return zip(list, other).enumerated().flatMap { lost($1.0, $1.1, path + "[\($0)]") }
    }
    guard let after else { return [path + ": нет"] }
    if let a = before as? NSNumber, let b = after as? NSNumber { return abs(a.doubleValue - b.doubleValue) <= 1e-6 * max(1, abs(a.doubleValue)) ? [] : ["\(path): \(a) → \(b)"] }
    if let a = before as? String, let b = after as? String { return a == b ? [] : ["\(path): «\(a.prefix(60))» → «\(b.prefix(60))»"] }
    return "\(before)" == "\(after)" ? [] : ["\(path): \(before) → \(after)"]
}

func tree(_ data: Data) -> Any { (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) ?? NSNull() }
