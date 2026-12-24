import Foundation
import NewSide
import OldState

let scale = CommandLine.arguments.dropFirst().first.flatMap(Double.init) ?? 1
let suites: [(String, Int, Int, (UInt64, Int) -> [String], (UInt64, Int) -> [String])] = [
    ("secret store of mini apps", 300, 200, { storageStepsOld(seed: $0, count: $1) }, { storageStepsNew(seed: $0, count: $1) }),
    ("tab list of the browser", 1000, 200, { tabStepsOld(seed: $0, count: $1) }, { tabStepsNew(seed: $0, count: $1) }),
    ("equality of tabs and page states", 100, 5000, { equalStepsOld(seed: $0, count: $1) }, { equalStepsNew(seed: $0, count: $1) }),
    ("recent apps and the menu", 300, 100, { recentStepsOld(seed: $0, count: $1) }, { recentStepsNew(seed: $0, count: $1) }),
    ("permissions in the database", 10, 200, { permissionStepsOld(seed: $0, count: $1) }, { permissionStepsNew(seed: $0, count: $1) }),
]
var failed = false
for (name, runs, count, old, new) in suites {
    var steps = 0, different = 0, kinds: [String: Int] = [:]
    for seed in 1 ... UInt64(max(1, Double(runs) * scale)) {
        let a = old(seed, count), b = new(seed, count)
        steps += a.count
        for line in a { kinds[String(line.split(separator: "\n").first ?? "").components(separatedBy: " ").prefix(3).joined(separator: " "), default: 0] += 1 }
        if let first = a.indices.first(where: { a[$0] != b[$0] }) {
            if different == 0 { print("first difference, seed \(seed), step \(first)\nOLD\n\(a[first])\nNEW\n\(b[first])") }
            different += zip(a, b).filter { $0 != $1 }.count
        }
    }
    print("\(name): \(steps) steps, \(different) different")
    if name.hasPrefix("secret") || name.hasPrefix("equality") { print("   ", kinds.sorted { $0.value > $1.value }.prefix(24).map { "\($0.key)=\($0.value)" }.joined(separator: ", ")) }
    failed = failed || different > 0
}
exit(failed ? 1 : 0)
