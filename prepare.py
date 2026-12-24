import argparse
import re
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser(description="Adds a program to packages/WebAppUI of a throwaway checkout that runs the old and the new storage and browser state of mini apps side by side.")
parser.add_argument("--repo", type=Path, required=True, help="checkout of telegram-macos with the new code")
parser.add_argument("--old", required=True, help="commit with the old code")
parser.add_argument("--manifest", type=Path, help="write the changed Package.swift here instead of the checkout")
args = parser.parse_args()
here = Path(__file__).resolve().parent
repo = args.repo.resolve()
package = repo / "packages/WebAppUI"
out = package / "Compare"
web = "packages/WebAppUI/Sources/"


def old(name):
    return subprocess.run(["git", "-C", str(repo), "show", f"{args.old}:{web}{name}"], capture_output=True, text=True, check=True).stdout


def cut(text, start, end):
    return text[text.index(start):text.index(end, text.index(start))]


def write(path, text):
    path = out / path
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


def imports_off(text):
    return re.sub(r"^import (TelegramContext|LoomAppKit; import FoundationUtils)\n", "", text, flags=re.M)


head = "import FoundationUtils\nimport IdentifiedEquatable\nimport LoomCore\nimport Postbox\nimport SwiftSignalKit\nimport TelegramCore\n\n"
storage = imports_off(old("WebAppUI/WebAppSecureStorage.swift")).replace("Platform.current.secrets", "Stand.secrets").replace("WebAppSecureStorageTransfer()", "WebAppSecureStorageTransfer(secrets: Stand.secrets)")
write("OldState/WebAppSecureStorage.swift", storage)
write("OldState/WebAppPermissionsState.swift", imports_off(old("WebAppUI/WebAppPermissionsState.swift")))
write("OldState/WebpageModalTypes.swift", old("WebAppUI/WebpageModalTypes.swift"))
tabs = cut(old("WebAppUI/BrowserTabData.swift"), "public struct BrowserTabData: ValueComparable", "final class BrowserLinkManager")
write("OldState/BrowserTabData.swift", head + tabs[:tabs.index("    public var titleText")] + tabs[tabs.index("    public var index: Int"):])
write("OldState/Snapshot.swift", head + cut(old("WebAppUI/WebappBrowserSession.swift"), "    struct Snapshot: Equatable {", "    let context: any AccountContextProtocol"))
state = old("WebAppUI/BrowserState.swift")
write("OldState/BrowserStateContext.swift", head + cut(state, "public class WebappRecentlyUsed", "private let accountHolder") + """final class BrowserStateContext {
    let context: any AccountContextProtocol
    let browserState = Promise<[BrowserTabData]>([])
    init(context: any AccountContextProtocol) { self.context = context }

""" + cut(state, "    private let statePromise = ValuePromise<WebappsState>", "    public func closeAll()") + "}\n")
for side, module in (("Old", "OldState"), ("New", "NewSide")):
    write(f"{module}/{side}Side.swift", (here / "src" / f"{side}Side.swift").read_text())
    write(f"{module}/Steps.swift", ("import WebAppState\n" if side == "New" else "") + (here / "src/Steps.swift").read_text().replace("SIDE", side))
write("Shared/Shared.swift", (here / "src/Shared.swift").read_text())
write("Program/main.swift", (here / "src/main.swift").read_text())
manifest = (package / "Package.swift").read_text()
anchor = '    .testTarget(name: "WebAppStateTests", dependencies: ["WebAppState", "MiniAppSecurity", "PlatformServices", "InAppSettings"'
if anchor not in manifest:
    raise SystemExit("the checkout has no WebAppState target for Linux")
targets = """    .target(name: "Shared", dependencies: ["PlatformServices", .product(name: "LoomCore", package: "Loom")] + engineModules, path: "Compare/Shared"),
    .target(name: "OldState", dependencies: ["Shared", "MiniAppSecurity", "PlatformServices", "FoundationUtils", "InAppSettings", .product(name: "IdentifiedEquatable", package: "Strings"), .product(name: "LoomCore", package: "Loom")] + engineModules, path: "Compare/OldState"),
    .target(name: "NewSide", dependencies: ["Shared", "WebAppState", "InAppSettings", .product(name: "LoomCore", package: "Loom")] + engineModules, path: "Compare/NewSide"),
    .executableTarget(name: "Compare", dependencies: ["OldState", "NewSide"], path: "Compare/Program"),
"""
if "Compare/Shared" not in manifest:
    (args.manifest or package / "Package.swift").write_text(manifest.replace(anchor, targets + anchor))
