import Foundation

/// Where the mouse goes when the KVM takes the trigger away from this Mac:
/// current Easy-Switch channel -> target channel (both 1-based). A missing entry means "stay".
struct SwitchRules: Equatable, CustomStringConvertible {
    static let channels = 1...3
    static let `default` = SwitchRules(targets: [1: 2, 2: 1])

    private(set) var targets: [Int: Int]

    init(targets: [Int: Int]) {
        self.targets = targets.filter { Self.channels.contains($0.key) && Self.channels.contains($0.value) && $0.key != $0.value }
    }

    /// Parses "1>2,2>1".
    init?(string: String) {
        var targets: [Int: Int] = [:]
        for pair in string.split(separator: ",") {
            let parts = pair.split(separator: ">").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 2 else { return nil }
            targets[parts[0]] = parts[1]
        }
        self.init(targets: targets)
    }

    var stringValue: String {
        targets.sorted { $0.key < $1.key }.map { "\($0.key)>\($0.value)" }.joined(separator: ",")
    }

    var description: String {
        targets.isEmpty ? "none" : targets.sorted { $0.key < $1.key }.map { "\($0.key)->\($0.value)" }.joined(separator: ", ")
    }

    var isEmpty: Bool { targets.isEmpty }

    func target(from channel: Int) -> Int? { targets[channel] }

    mutating func setTarget(_ target: Int?, from channel: Int) {
        if let target, target != channel, Self.channels.contains(target) {
            targets[channel] = target
        } else {
            targets[channel] = nil
        }
    }
}
