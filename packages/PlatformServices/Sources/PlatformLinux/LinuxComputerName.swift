import Foundation

struct LinuxComputerName {
    static let longest = 64
    static let fallback = "Linux PC"

    let root: URL
    let userNames: [String]

    func read() -> String {
        let vendor = field("sys/class/dmi/id/sys_vendor"), product = field("sys/class/dmi/id/product_name")
        let name = virtualMachine(vendor: vendor, product: product)
            ?? machine(vendor: vendor, product: product)
            ?? board()
            ?? deviceTree()
            ?? prettyHostName()
            ?? subsystem()
            ?? Self.fallback
        return Self.bounded(name)
    }

    private func virtualMachine(vendor: String?, product: String?) -> String? {
        let vendor = vendor?.lowercased() ?? "", product = product?.lowercased() ?? ""
        let hypervisor: String? = if product.contains("virtualbox") {
            "VirtualBox"
        } else if vendor.contains("vmware") || product.contains("vmware") {
            "VMware"
        } else if vendor.contains("qemu") {
            "QEMU"
        } else if product == "kvm" || product == "rhev hypervisor" || vendor == "ovirt" {
            "KVM"
        } else if vendor.contains("microsoft") && product == "virtual machine" {
            "Hyper-V"
        } else if vendor == "xen" || product.contains("hvm domu") {
            "Xen"
        } else if vendor.contains("parallels") || product.contains("parallels") {
            "Parallels"
        } else if vendor == "amazon ec2" {
            "Amazon EC2"
        } else if product == "google compute engine" {
            "Google Cloud"
        } else if vendor == "digitalocean" {
            "DigitalOcean"
        } else if vendor == "bochs" || product.contains("bochs") {
            "Bochs"
        } else if product.contains("apple virtualization") {
            "Apple"
        } else if vendor == "bhyve" || product == "bhyve" {
            "bhyve"
        } else {
            nil
        }
        return hypervisor.map { "\($0) virtual machine" }
    }

    private func machine(vendor: String?, product: String?) -> String? {
        let maker = vendor.flatMap(Self.meaningful).map(Self.maker)
        let family = field("sys/class/dmi/id/product_family")
        let candidates = maker == "Lenovo" ? [field("sys/class/dmi/id/product_version"), family, product] : [product, family]
        guard let model = candidates.compactMap({ $0.flatMap(Self.meaningful) }).first else { return nil }
        return Self.joined(maker, model)
    }

    private func board() -> String? {
        guard let board = field("sys/class/dmi/id/board_name").flatMap(Self.meaningful) else { return nil }
        return Self.joined(field("sys/class/dmi/id/board_vendor").flatMap(Self.meaningful).map(Self.maker), board)
    }

    private func deviceTree() -> String? {
        (field("proc/device-tree/model") ?? field("sys/firmware/devicetree/base/model")).flatMap(Self.meaningful)
    }

    private func prettyHostName() -> String? {
        guard let line = text("etc/machine-info", limit: 4096)?.split(whereSeparator: \.isNewline).last(where: { $0.hasPrefix("PRETTY_HOSTNAME=") }) else { return nil }
        var value = String(line.dropFirst("PRETTY_HOSTNAME=".count))
        if value.count >= 2, let quote = value.first, quote == "\"" || quote == "'", value.last == quote {
            value = String(value.dropFirst().dropLast())
        }
        value = value.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\'", with: "'")
        guard let name = Self.meaningful(Self.cleaned(value)), !namesAPerson(name) else { return nil }
        return name
    }

    private func namesAPerson(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.contains("'s ") || lower.contains("\u{2019}s ") { return true }
        let words = userNames.flatMap { $0.lowercased().split { !$0.isLetter && !$0.isNumber } }.filter { $0.count >= 3 && $0 != "root" }
        return words.contains { lower.contains($0) }
    }

    private func subsystem() -> String? {
        field("proc/sys/kernel/osrelease")?.lowercased().contains("microsoft") == true ? "Windows Subsystem for Linux" : nil
    }

    private func text(_ path: String, limit: Int) -> String? {
        guard let handle = FileHandle(forReadingAtPath: root.appendingPathComponent(path).path) else { return nil }
        defer { handle.closeFile() }
        if #available(macOS 10.15.4, *) {
            guard let data = try? handle.read(upToCount: limit) else { return nil }
            return String(decoding: data, as: UTF8.self)
        }
        return String(decoding: handle.readData(ofLength: limit), as: UTF8.self)
    }

    private func field(_ path: String) -> String? {
        guard let line = text(path, limit: 512)?.split(whereSeparator: { $0 == "\0" || $0.isNewline }).first else { return nil }
        let value = Self.cleaned(String(line))
        return value.isEmpty ? nil : value
    }

    private static func cleaned(_ value: String) -> String {
        let space: Unicode.Scalar = " "
        let scalars = value.unicodeScalars.map { (scalar: Unicode.Scalar) -> Unicode.Scalar in
            let category = scalar.properties.generalCategory
            return category == .control || category == .format ? space : scalar
        }
        let plain = String(String.UnicodeScalarView(scalars))
        return plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static let placeholders: Set<String> = [
        "systemproductname", "systemmanufacturer", "systemversion", "systemname", "defaultstring", "notapplicable", "notspecified", "notavailable", "none", "na", "oem", "unknown",
        "undefined", "invalid", "empty", "productname", "manufacturer", "version", "type1productconfigid", "type1family", "allseries", "baseboardproductname", "baseboardmanufacturer", "sku", "serialnumber",
    ]

    private static func meaningful(_ value: String) -> String? {
        let key = value.lowercased().filter { $0.isLetter || $0.isNumber }
        guard !placeholders.contains(key), !key.hasPrefix("tobefilled"), key.contains(where: \.isLetter), !key.allSatisfy({ $0 == "x" }) else { return nil }
        return value
    }

    private static let makers = [
        ("asustek", "ASUS"), ("lenovo", "Lenovo"), ("dell", "Dell"), ("hewlett-packard", "HP"), ("hp", "HP"), ("micro-star", "MSI"), ("gigabyte", "Gigabyte"), ("samsung", "Samsung"),
        ("microsoft", "Microsoft"), ("apple", "Apple"), ("acer", "Acer"), ("asrock", "ASRock"), ("intel", "Intel"), ("framework", "Framework"), ("system76", "System76"), ("huawei", "HUAWEI"),
    ]

    private static func maker(_ vendor: String) -> String {
        let lower = vendor.lowercased()
        if let known = makers.first(where: { lower.hasPrefix($0.0) }) { return known.1 }
        var name = vendor
        let endings = [" ltd.", " ltd", " inc.", " inc", " corporation", " corp.", " co.", " gmbh", " llc", " ag"]
        while let ending = endings.first(where: { name.lowercased().hasSuffix($0) }) {
            name = String(name.dropLast(ending.count)).trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        }
        return name
    }

    private static func joined(_ maker: String?, _ model: String) -> String {
        guard let maker, !maker.isEmpty, !model.lowercased().hasPrefix(maker.lowercased()) else { return model }
        return "\(maker) \(model)"
    }

    private static func bounded(_ name: String) -> String {
        guard name.count > longest else { return name }
        return String(name.prefix(longest)).trimmingCharacters(in: .whitespaces)
    }
}
