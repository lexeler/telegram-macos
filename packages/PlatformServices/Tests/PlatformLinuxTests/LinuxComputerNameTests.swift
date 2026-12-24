import Foundation
@testable import PlatformLinux
import XCTest

final class LinuxComputerNameTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("computer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func write(_ path: String, _ text: String) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    private func name(dmi: [String: String] = [:], files: [String: String] = [:], users: [String] = ["maria", "Maria Petrova"]) throws -> String {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for (field, value) in dmi { try write("sys/class/dmi/id/\(field)", value + "\n") }
        for (path, value) in files { try write(path, value) }
        return LinuxComputerName(root: root, userNames: users).read()
    }

    func testLaptopsAndDesktopsAreNamedByMakerAndModel() throws {
        XCTAssertEqual(try name(dmi: ["sys_vendor": "Dell Inc.", "product_name": "XPS 13 9310"]), "Dell XPS 13 9310")
        XCTAssertEqual(try name(dmi: ["sys_vendor": "HP", "product_name": "HP EliteBook 840 G8 Notebook PC"]), "HP EliteBook 840 G8 Notebook PC")
        XCTAssertEqual(try name(dmi: ["sys_vendor": "LENOVO", "product_name": "20XW004AGE", "product_version": "ThinkPad X1 Carbon Gen 9"]), "Lenovo ThinkPad X1 Carbon Gen 9")
        XCTAssertEqual(try name(dmi: ["sys_vendor": "LENOVO", "product_name": "10T7000UGE", "product_version": "1.0", "product_family": "ThinkCentre M720q"]), "Lenovo ThinkCentre M720q")
        XCTAssertEqual(try name(dmi: ["sys_vendor": "ASUSTeK COMPUTER INC.", "product_name": "ZenBook UX425EA"]), "ASUS ZenBook UX425EA")
        XCTAssertEqual(try name(dmi: ["sys_vendor": "Framework", "product_name": "Laptop (13th Gen Intel Core)"]), "Framework Laptop (13th Gen Intel Core)")
        XCTAssertEqual(try name(dmi: ["sys_vendor": "Microsoft Corporation", "product_name": "Surface Pro 7"]), "Microsoft Surface Pro 7")
        XCTAssertEqual(try name(dmi: ["sys_vendor": "Example Works Co., Ltd.", "product_name": "Cube"]), "Example Works Cube")
    }

    func testPlaceholdersGiveWayToTheBoard() throws {
        for filler in ["To Be Filled By O.E.M.", "To be filled by O.E.M.", "System Product Name", "System manufacturer", "Default string", "Not Applicable", "Not Specified", "None", "INVALID", "123456789", "x.x", "   "] {
            let found = try name(dmi: ["sys_vendor": filler, "product_name": filler, "product_family": filler, "board_vendor": "ASUSTeK COMPUTER INC.", "board_name": "PRIME Z490-A"])
            XCTAssertEqual(found, "ASUS PRIME Z490-A", filler)
        }
        XCTAssertEqual(try name(dmi: ["sys_vendor": "Default string", "product_name": "Default string", "board_name": "To be filled by O.E.M."]), "Linux PC")
    }

    func testVirtualMachinesSayWhatRunsThem() throws {
        let machines = [("innotek GmbH", "VirtualBox", "VirtualBox"), ("VMware, Inc.", "VMware20,1", "VMware"), ("QEMU", "Standard PC (Q35 + ICH9, 2009)", "QEMU"), ("Red Hat", "KVM", "KVM"),
                        ("Microsoft Corporation", "Virtual Machine", "Hyper-V"), ("Xen", "HVM domU", "Xen"), ("Parallels International GmbH.", "Parallels ARM Virtual Machine", "Parallels"),
                        ("Amazon EC2", "t3.micro", "Amazon EC2"), ("Google", "Google Compute Engine", "Google Cloud"), ("DigitalOcean", "Droplet", "DigitalOcean")]
        for (vendor, product, expected) in machines {
            XCTAssertEqual(try name(dmi: ["sys_vendor": vendor, "product_name": product]), "\(expected) virtual machine")
        }
        XCTAssertEqual(try name(files: ["proc/sys/kernel/osrelease": "5.15.167.4-microsoft-standard-WSL2\n"]), "Windows Subsystem for Linux")
    }

    func testArmBoardsTakeTheNameFromTheDeviceTree() throws {
        XCTAssertEqual(try name(files: ["proc/device-tree/model": "Raspberry Pi 5 Model B Rev 1.0\0"]), "Raspberry Pi 5 Model B Rev 1.0")
        XCTAssertEqual(try name(files: ["sys/firmware/devicetree/base/model": "Pine64 PinePhone\0junk"]), "Pine64 PinePhone")
    }

    func testThePrettyHostNameIsTheLastResortAndNeverNamesAPerson() throws {
        let info = "etc/machine-info"
        XCTAssertEqual(try name(files: [info: "CHASSIS=laptop\nPRETTY_HOSTNAME=\"Living Room PC\"\n"]), "Living Room PC")
        XCTAssertEqual(try name(files: [info: "PRETTY_HOSTNAME=Workshop\n"]), "Workshop")
        for personal in ["Maria's ThinkPad", "Petrova laptop", "maria-desktop", "Ann\u{2019}s machine"] {
            XCTAssertEqual(try name(files: [info: "PRETTY_HOSTNAME=\"\(personal)\"\n"]), "Linux PC", personal)
        }
        XCTAssertEqual(try name(dmi: ["sys_vendor": "Dell Inc.", "product_name": "Latitude 5420"], files: [info: "PRETTY_HOSTNAME=Workshop\n"]), "Dell Latitude 5420")
        XCTAssertEqual(try name(), "Linux PC")
    }

    func testTheNameIsPlainAndBounded() throws {
        XCTAssertEqual(try name(dmi: ["sys_vendor": "  Acer  ", "product_name": "Aspire\t\u{1}5\u{200B}   A515 "]), "Acer Aspire 5 A515")
        let long = try name(dmi: ["product_name": String(repeating: "Very Long Model ", count: 40)])
        XCTAssertLessThanOrEqual(long.count, LinuxComputerName.longest)
        XCTAssertTrue(long.hasPrefix("Very Long Model Very"))
    }

    func testNoSerialNumberIsRead() throws {
        let found = try name(dmi: ["sys_vendor": "Dell Inc.", "product_name": "XPS 13", "product_serial": "SN12345XYZ", "board_serial": "BS999ABC", "product_uuid": "4c4c4544-0032"])
        XCTAssertEqual(found, "Dell XPS 13")
    }
}
