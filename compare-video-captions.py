import argparse
from pathlib import Path
import subprocess
import tempfile

parser = argparse.ArgumentParser(description="Runs the captions and frame previews of two revisions of GalleryUI side by side on the same random videos.")
parser.add_argument("before")
parser.add_argument("after")
parser.add_argument("--signals", default="submodules/telegram-ios/submodules/SSignalKit/SwiftSignalKit2/Source", help="sources of SwiftSignalKit")
parser.add_argument("--count", default="200")
parser.add_argument("--seed", default="1")
parser.add_argument("--folder")
parser.add_argument("--jobs", default="16")
parser.add_argument("--write-only", action="store_true", help="write the package and stop")
args = parser.parse_args()


def git(*command):
    return subprocess.run(["git", *command], check=True, capture_output=True, text=True).stdout


def files(revision, folder):
    return [name for name in git("ls-tree", "-r", "--name-only", revision, folder).split("\n") if name.endswith(".swift")]


def read(revision, name):
    return git("show", f"{revision}:{name}")


root = Path(args.folder or tempfile.mkdtemp(prefix="video-captions-"))
sources = root / "Sources"


def write(target, name, text):
    path = sources / target / name
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


GALLERY = "packages/GalleryUI/Sources"
WANTED = ("VideoCaptions/", "IsolatedMediaFramePreviewSource.swift", "MediaPlayerFramePreview.swift")

for name in files(args.after, "packages/HLSPlayback/Sources"):
    write("HLSPlayback", Path(name).name, read(args.after, name))
write("MediaDecodeXPC", "MediaDecodeError.swift", read(args.after, "packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeError.swift"))
for revision, target in ((args.before, "Before"), (args.after, "After")):
    for folder, module in (("GalleryUI", target), ("GalleryRules", "GalleryRules" + target)):
        for name in files(revision, f"{GALLERY}/{folder}"):
            short = name[len(f"{GALLERY}/{folder}/"):]
            if short.startswith(WANTED) or (folder == "GalleryRules" and short.startswith("FramePreview")):
                write(module, short.replace("/", "-"), read(revision, name))
            elif short == "GalleryRulesExports.swift":
                write(module, short, f"@_exported import GalleryRules{target}\n")
    if (sources / ("GalleryRules" + target)).exists() and not (sources / target / "GalleryRulesExports.swift").exists():
        raise SystemExit(f"{revision}: GalleryRules is not exported by GalleryUI")
if list((sources / "GalleryRulesBefore").glob("FramePreview*")):
    raise SystemExit("the first revision already has the new files")
if not args.write_only:
    (sources / "SwiftSignalKit").mkdir()
    for path in Path(args.signals).resolve().rglob("*.swift"):
        (sources / "SwiftSignalKit" / path.name).symlink_to(path)
write("SwiftSignalKit", "LinuxShims.swift", """
#if os(Linux)
import Foundation
import Glibc
func CFAbsoluteTimeGetCurrent() -> Double { Date().timeIntervalSinceReferenceDate }
func autoreleasepool<Result>(_ body: () throws -> Result) rethrows -> Result { try body() }
typealias os_unfair_lock = pthread_mutex_t
func os_unfair_lock_lock(_ lock: UnsafeMutablePointer<os_unfair_lock>) { pthread_mutex_lock(lock) }
func os_unfair_lock_unlock(_ lock: UnsafeMutablePointer<os_unfair_lock>) { pthread_mutex_unlock(lock) }
func os_unfair_lock_trylock(_ lock: UnsafeMutablePointer<os_unfair_lock>) -> Bool { pthread_mutex_trylock(lock) == 0 }
#endif
""")

STUBS = {
    "LoomCore": "public final class LoomPixelImage { public let text: String; public init(_ text: String) { self.text = text } }\n",
    "LoomUI": """
import Foundation
import LoomAppKit
public enum LoomCoreTextBackend { public static func line(_ text: String, font: Font) -> TextLine { TextLine(text, font.size) } }
""",
    "LoomAppKit": """
import Foundation
public struct Font { public let size: CGFloat; public static func boldSystemFont(ofSize size: CGFloat) -> Font { Font(size: size) } }
public struct TextLine {
    let units: [UInt16]
    let size: CGFloat
    public init(_ text: String, _ size: CGFloat) { units = Array(text.utf16); self.size = size }
    public var width: CGFloat { offset(at: units.count) }
    public func offset(at index: Int) -> CGFloat { units.prefix(max(0, index)).reduce(0) { $0 + size * (0.3 + CGFloat($1 % 7) / 10) } }
}
""",
    "Postbox": """
import Foundation
import SwiftSignalKit
public struct AccountRecordId: Hashable { public let value: Int; public init(_ value: Int) { self.value = value } }
public struct MediaId: Hashable { public let id: Int; public init(_ id: Int) { self.id = id } }
public struct MediaResourceData { public let storagePath: String; public let complete: Bool }
public final class MediaBox {
    public func resourceData(_ resource: Resource) -> Signal<MediaResourceData, NoError> {
        World.current.log("resource", "data \\(resource.id.stringRepresentation)")
        return .single(MediaResourceData(storagePath: resource.id.stringRepresentation, complete: true))
    }
}
public final class Postbox { public let mediaBox = MediaBox(); public init() {} }
public struct ResourceId { public let stringRepresentation: String }
public struct Resource { public let id: ResourceId; public let size: Int64?; public init(_ name: String, size: Int64?) { id = ResourceId(stringRepresentation: name); self.size = size } }
public final class World {
    public static var current = World(seed: 0)
    public let seed: UInt64
    private let lock = NSLock()
    private var entries: [String: [String]] = [:]
    private var last = ProcessInfo.processInfo.systemUptime
    public var files: [String: Data] = [:]
    public var local: Set<String> = []
    public var cached: [String: Range<Int64>] = [:]
    public init(seed: UInt64) { self.seed = seed }
    public func log(_ channel: String, _ text: String) {
        lock.lock(); entries[channel, default: []].append(text); last = ProcessInfo.processInfo.systemUptime; lock.unlock()
    }
    public func touch() { lock.lock(); last = ProcessInfo.processInfo.systemUptime; lock.unlock() }
    public var idle: Double { lock.lock(); defer { lock.unlock() }; return ProcessInfo.processInfo.systemUptime - last }
    public var events: [String: [String]] { lock.lock(); defer { lock.unlock() }; return entries }
    public func hash(_ text: String) -> UInt64 {
        var value: UInt64 = 14695981039346656037 ^ seed
        for byte in text.utf8 { value = (value ^ UInt64(byte)) &* 1099511628211 }
        value ^= value >> 33; value = value &* 0xff51afd7ed558ccd; value ^= value >> 33
        return value
    }
}
""",
    "TelegramCore": """
import Foundation
import Postbox
import SwiftSignalKit
public struct MediaResourceUserLocation { public init() {} }
public enum MediaResourceUserContentType { case video }
public enum MediaResourceStatsCategory { case video, generic }
public enum MediaResourceStatus: Equatable { case Local, Remote }
public enum FetchError: Error { case failed }
public struct ResourceReference { public let resource: Resource }
public struct TelegramMediaFile { public let fileId: MediaId; public let resource: Resource; public let size: Int64? }
public struct FileMediaReference {
    public let media: TelegramMediaFile
    public let userLocation = MediaResourceUserLocation()
    public let userContentType = MediaResourceUserContentType.video
    public init(_ id: Int, name: String, size: Int64?) {
        media = TelegramMediaFile(fileId: MediaId(id), resource: Resource(name, size: size), size: size)
    }
    public func resourceReference(_ resource: Resource) -> ResourceReference { ResourceReference(resource: resource) }
}
public struct EngineMediaResource { public let resource: Resource; public init(_ resource: Resource) { self.resource = resource } }
public struct Account { public let id: AccountRecordId }
public final class TelegramEngine {
    public let account: Account
    public let resources = Resources()
    public init(account: Int) { self.account = Account(id: AccountRecordId(account)) }
    public final class Resources {
        private let arrived = ValuePromise<Int>(0, ignoreRepeated: false)
        public func status(resource: EngineMediaResource) -> Signal<MediaResourceStatus, NoError> {
            Signal { subscriber in
                World.current.log("resource", "status \\(resource.resource.id.stringRepresentation)")
                subscriber.putNext(World.current.local.contains(resource.resource.id.stringRepresentation) ? .Local : .Remote)
                subscriber.putCompletion()
                return EmptyDisposable
            }
        }
        public func rangeData(resource: EngineMediaResource, size: Int64, range: Range<Int64>) -> Signal<(Data, Bool), NoError> {
            let name = resource.resource.id.stringRepresentation
            World.current.log("resource", "range \\(name) \\(size) \\(range)")
            return arrived.get() |> map { _ in
                let bytes = World.current.files[name] ?? Data()
                let known = World.current.local.contains(name) || World.current.cached["\\(name) \\(range)"] != nil
                guard known, range.upperBound <= bytes.count else { return (Data(), false) }
                return (bytes.subdata(in: Int(range.lowerBound) ..< Int(range.upperBound)), true)
            }
        }
        public func fetch(reference: ResourceReference, userLocation: MediaResourceUserLocation, userContentType: MediaResourceUserContentType,
                          range: (Range<Int64>, MediaPriority), statsCategory: MediaResourceStatsCategory,
                          preferBackgroundReferenceRevalidation: Bool, continueInBackground: Bool) -> Signal<Int, FetchError> {
            let name = reference.resource.id.stringRepresentation
            World.current.log("resource", "fetch \\(name) \\(range) \\(preferBackgroundReferenceRevalidation) \\(continueInBackground)")
            return Signal { subscriber in
                World.current.cached["\\(name) \\(range.0)"] = range.0
                self.arrived.set(1)
                if World.current.hash("fetch \\(range)") % 2 == 0 { subscriber.putError(.failed) } else { subscriber.putNext(1); subscriber.putCompletion() }
                return EmptyDisposable
            }
        }
    }
}
public enum MediaPriority { case `default` }
public func fetchedMediaResource(mediaBox: MediaBox, userLocation: MediaResourceUserLocation, userContentType: MediaResourceUserContentType,
                                 reference: ResourceReference, statsCategory: MediaResourceStatsCategory) -> Signal<Int, FetchError> {
    World.current.log("resource", "whole \\(reference.resource.id.stringRepresentation)")
    return .complete()
}
""",
    "MediaPlayerCore": """
import Foundation
public enum MediaPlayerPlaybackStatus: Equatable { case playing, paused, buffering }
public struct MediaPlayerStatus {
    public let generationTimestamp: Double, duration: Double, timestamp: Double, baseRate: Double
    public let status: MediaPlayerPlaybackStatus
    public init(generationTimestamp: Double, duration: Double, timestamp: Double, baseRate: Double, status: MediaPlayerPlaybackStatus) {
        (self.generationTimestamp, self.duration, self.timestamp, self.baseRate, self.status) = (generationTimestamp, duration, timestamp, baseRate, status)
    }
}
""",
    "TelegramMedia": """
import TelegramCore
public enum UniversalVideoContentVideoQuality { case quality(Int) }
public enum HLSVideoContent {
    public static var chosen: (playlist: FileMediaReference, file: FileMediaReference)?
    public static func minimizedHLSQuality(file: FileMediaReference, initialQuality: UniversalVideoContentVideoQuality? = nil) -> (playlist: FileMediaReference, file: FileMediaReference)? { chosen }
}
""",
    "MediaDecodeXPC": """
import Foundation
import Postbox
public protocol MediaDecodeInputSource: AnyObject { func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) }
public struct MediaDecodeInfo {}
public struct MediaDecodeBackoff {
    let initial: Double, maximum: Double
    var attempt = 0
    public init(initial: Double, maximum: Double) { self.initial = initial; self.maximum = maximum }
    public static func delay(attempt: Int, initial: Double, maximum: Double, jitter: Double) -> Double {
        World.current.log("decode", "delay \\(attempt) \\(initial) \\(maximum)")
        return initial < 0.1 ? 0.002 : 0
    }
    public mutating func next() -> Double { attempt += 1; return Self.delay(attempt: attempt - 1, initial: initial, maximum: maximum, jitter: 0) }
    public mutating func reset() { attempt = 0 }
}
public struct MediaDecodeAudioFrame { public let data: Data; public let sampleCount, sampleRate, channels: Int; public let presentationTimeSeconds: Double }
public struct MediaDecodeVideoFrame { public let text: String }
public enum MediaDecodeOutput { case video(MediaDecodeVideoFrame), audio(MediaDecodeAudioFrame) }
public final class MediaDecodeStream {
    public let info = MediaDecodeInfo()
    private let identity: String, content: String, audio: Bool
    private let queue: DispatchQueue
    private var step = 0, seekIndex = 0, position = 0.0
    init(identity: String, content: String, audio: Bool) { self.identity = identity; self.content = content; self.audio = audio; queue = audio ? DispatchQueue(label: "stream") : .main }
    private func roll(_ text: String) -> UInt64 { World.current.hash("\\(identity) \\(content) \\(text)") }
    public func seek(toSeconds seconds: Double, preferredTimescale: Int32, completion: @escaping (Bool) -> Void) {
        World.current.log("decode", "seek \\(identity) \\(seconds) \\(preferredTimescale)")
        queue.async { self.position = seconds; self.step = 0; self.seekIndex += 1; completion(self.roll("seek \\(self.seekIndex)") % 9 != 0) }
    }
    public func read(completion: @escaping (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void) {
        queue.async {
            self.step += 1
            let value = self.roll("read \\(self.seekIndex) \\(self.step)")
            if !self.audio {
                World.current.log("decode", "read \\(self.identity)")
                switch value % 12 {
                case 0: completion(.failure(.busy))
                case 1: completion(.failure(.interrupted))
                case 2: completion(.failure(value % 5 == 0 ? .poisoned : .closed))
                case 3: completion(.success(nil))
                case 4: completion(.success(.audio(self.frame(value))))
                default: completion(.success(.video(MediaDecodeVideoFrame(text: "\\(self.identity) \\(self.position) \\(value % 100)"))))
                }
                return
            }
            if self.step > 5 || value % 23 == 0 { completion(value % 2 == 0 ? .success(nil) : .failure(.interrupted)); return }
            if value % 47 == 0 { completion(.success(.video(MediaDecodeVideoFrame(text: "")))); return }
            completion(.success(.audio(self.frame(value))))
        }
    }
    private func frame(_ value: UInt64) -> MediaDecodeAudioFrame {
        let rate = [8000, 16000, 44100, 48000][Int(value % 4)], channels = Int(value / 4 % 2) + 1, count = Int(value / 8 % 4000) + (value % 31 == 0 ? 0 : 1)
        var state = value
        var data = Data(capacity: count * channels * 2)
        for _ in 0 ..< count * channels { state = state &* 6364136223846793005 &+ 1442695040888963407; data.append(UInt8(truncatingIfNeeded: state >> 40)); data.append(UInt8(truncatingIfNeeded: state >> 48)) }
        if value % 37 == 0 { data.removeLast() }
        let seconds = value % 53 == 0 ? Double.nan : position + Double(step) * 0.7 + Double(value % 100) / 1000
        return MediaDecodeAudioFrame(data: data, sampleCount: count, sampleRate: rate, channels: channels, presentationTimeSeconds: seconds)
    }
    public func close() { World.current.log("decode", "close \\(identity)") }
}
public final class MediaDecodeClient {
    public static let shared = MediaDecodeClient()
    private var opens = 0
    public func reset() { opens = 0 }
    public func open(input: MediaDecodeInputSource, size: Int64, identity: String, audio: Bool, hardware: Bool = true, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
        opens += 1
        let value = World.current.hash("open \\(identity) \\(opens)")
        World.current.log("decode", "open \\(identity) \\(size) \\(audio) \\(hardware)")
        var parts: [String] = []
        let group = DispatchGroup()
        for (offset, count) in [(0, 16), (size / 2, 40), (max(0, size - 4), 4), (size, 1), (-1, 4), (0, 0), (0, 8388609)] as [(Int64, Int32)] {
            group.enter()
            input.read(offset, count: count) { data in
                DispatchQueue.main.async { parts.append("\\(offset)+\\(count)=\\(data.map { [UInt8]($0).description } ?? "nil")"); group.leave() }
            }
        }
        group.notify(queue: .main) {
            let content = parts.sorted().joined(separator: ";")
            World.current.log("decode", "content \\(content)")
            if value % 11 == 0 { completion(.failure(value % 3 == 0 ? .rejected : .unavailable)); return }
            completion(.success(MediaDecodeStream(identity: identity, content: content, audio: audio)))
        }
    }
}
""",
    "LottiePlayer": """
import Foundation
import LoomCore
import MediaDecodeXPC
import Postbox
import TelegramCore
public final class IsolatedMediaResourceInput: MediaDecodeInputSource {
    public let identity: String
    public init(postbox: Postbox, reference: ResourceReference, size: Int64, location: MediaResourceUserLocation, contentType: MediaResourceUserContentType, fetchAutomatically: Bool) {
        identity = "\\(reference.resource.id.stringRepresentation):\\(size):\\(fetchAutomatically)"
    }
    public func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) { reply(nil) }
    public func cancel() { World.current.log("decode", "cancel \\(identity)") }
}
public func openIsolatedMedia(path: String, audio: Bool, hardware: Bool = true, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
    final class Input: MediaDecodeInputSource { func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) { reply(nil) } }
    MediaDecodeClient.shared.open(input: Input(), size: 1, identity: "path " + path, audio: audio, hardware: hardware, completion: completion)
}
public func isolatedMediaImage(_ frame: MediaDecodeVideoFrame, info: MediaDecodeInfo, maximumSize: CGSize) -> LoomPixelImage? {
    LoomPixelImage("\\(frame.text) \\(maximumSize.width)x\\(maximumSize.height)")
}
""",
    "OnDeviceSpeech": """
import Foundation
import Postbox
import SwiftSignalKit
public struct SpeechWord { public let text: String; public let start, end: Double; public let join: Bool }
public struct SpeechRoute: Equatable { public let languages: [String]; public let modelKey: String }
public struct SpeechLanguageVerdict { let value: String?; public func language() -> String? { value } }
private func digest(_ samples: [Float]) -> String {
    var value: UInt64 = 1469598103934665603
    for sample in samples { value = (value ^ UInt64(sample.bitPattern)) &* 1099511628211 }
    return "\\(samples.count):\\(value)"
}
public final class SpeechModels {
    public static let shared = SpeechModels()
    public let revision = ValuePromise<Int>(0, ignoreRepeated: false)
    public var version = 0
    public var downloaded = false
    public var changes: Signal<Void, NoError> { revision.get() |> map { _ in Void() } }
    public var hasCaptionLanguageModel: Bool { downloaded || World.current.hash("lid") % 5 != 0 }
    private var languageCalls = 0
    public func reset() { version = 0; downloaded = false; languageCalls = 0 }
    public func callCaptionRoute(language: String) -> SpeechRoute? {
        language == "xx" ? nil : SpeechRoute(languages: [language], modelKey: "model \\(version)")
    }
    public func callCaptionDownloadProgress(for route: SpeechRoute) -> Signal<Double?, NoError> {
        World.current.hash("progress \\(route.modelKey)") % 2 == 0 ? .single(nil) : .single(0.5) |> then(.single(nil))
    }
    public func load(_ route: SpeechRoute, explicit: Bool = false) async -> SpeechRecognizer? {
        World.current.log("speech", "load \\(route) \\(explicit)")
        return World.current.hash("load \\(route.modelKey)") % 13 == 0 ? nil : SpeechRecognizer(route.modelKey)
    }
    public func loadIfInstalled(_ route: SpeechRoute) async -> SpeechRecognizer? {
        World.current.log("speech", "installed \\(route)")
        return World.current.hash("installed") % 4 == 0 ? nil : SpeechRecognizer(route.modelKey)
    }
    public func languageID(_ samples: [Float], wait: Bool, explicit: Bool) async -> SpeechLanguageVerdict? {
        let text = digest(samples)
        World.current.log("speech", "language \\(text) \\(wait) \\(explicit)")
        languageCalls += 1
        if wait && World.current.hash("download") % 7 != 0 { downloaded = true }
        switch World.current.hash("language \\(languageCalls)") % 8 {
        case 0: return nil
        case 1: return SpeechLanguageVerdict(value: nil)
        case 2: return SpeechLanguageVerdict(value: "xx")
        default: return SpeechLanguageVerdict(value: "en")
        }
    }
}
public final class SpeechRecognizer {
    public static var foregroundSpeechActive = false
    private let key: String
    private var calls: [String: Int] = [:]
    init(_ key: String) { self.key = key }
    public func transcribeVideo(_ samples: [Float], route: SpeechRoute, onWords: ([SpeechWord], Float) -> Bool) -> Bool {
        let text = digest(samples)
        calls[text, default: 0] += 1
        World.current.log("speech", "transcribe \\(key) \\(text) \\(route)")
        if World.current.hash("fail \\(text) \\(calls[text]!)") % 5 == 0 { return false }
        let length = Double(samples.count) / 16000
        for piece in 0 ..< 4 {
            var words: [SpeechWord] = []
            for index in 0 ..< 6 {
                let value = World.current.hash("word \\(text) \\(piece) \\(index)")
                let start = value % 41 == 0 ? Double.nan : length * (Double(piece * 6 + index) + Double(value % 100) / 200) / 24
                words.append(SpeechWord(text: ["one", "naïve", "👍🏽", "(four),", " ", "семь", "a", ""][Int(value / 100 % 8)], start: start, end: value % 43 == 0 ? .infinity : start + length / 40, join: value % 6 == 0))
            }
            guard onWords(words, 0) else { return false }
        }
        return true
    }
}
""",
}
for module, text in STUBS.items():
    write(module, "Stub.swift", text)

LOADER = """
import Foundation
import HLSPlayback
import Postbox
import TelegramCore
struct HLSNativeQualityFile { let level: Int; let file: FileMediaReference; let playlistFile: FileMediaReference; let size: Int64 }
final class HLSNativePlaylistLoader {
    private let file: HLSNativeQualityFile
    private var cancelled = false
    var onPlaylist: ((Int, HLSMediaPlaylist) -> Void)?
    var onPlaylistRejected: ((Int) -> Void)?
    init(engine: TelegramEngine, userLocation: MediaResourceUserLocation, files: [HLSNativeQualityFile], startLevel: Int) { file = files[0] }
    func start() {
        DispatchQueue.main.async {
            guard !self.cancelled else { return }
            let name = self.file.playlistFile.media.resource.id.stringRepresentation
            let text = String(data: World.current.files[name] ?? Data(), encoding: .utf8) ?? ""
            do {
                let playlist = try HLSMediaPlaylist.parse(text)
                World.current.log("resource", "playlist \\(self.file.size) \\(playlist.segments.count)")
                self.onPlaylist?(0, playlist)
            } catch {
                World.current.log("resource", "rejected \\(self.file.size)")
                self.onPlaylistRejected?(0)
            }
        }
    }
    func cancel() { cancelled = true }
}
"""
DRIVER = """
import Foundation
import LoomCore
import MediaPlayerCore
import Postbox
import SwiftSignalKit
import TelegramCore
public final class NAMECaptions {
    private let controller: VideoCaptionsController
    public var clock: (() -> (MediaPlayerStatus, CGFloat)?)?
    public init(engine: TelegramEngine, file: FileMediaReference, duration: Double, requested: Bool) {
        controller = VideoCaptionsController(engine: engine, file: file, duration: duration, requested: requested)
        controller.clock = { [weak self] in self?.clock?() }
        controller.display = { World.current.log("display", $0.map { "\\($0.text)|\\($0.width)|\\($0.x)|\\($0.wordWidth)|\\($0.fontSize)" } ?? "nil") }
        controller.notify = { World.current.log("notify", $0) }
    }
    public func start() { controller.start() }
}
public final class NAMEPreview {
    private let preview: MediaPlayerFramePreview
    private var disposable: Disposable?
    public init(postbox: Postbox, file: FileMediaReference) {
        preview = MediaPlayerFramePreview(postbox: postbox, fileReference: file)
        disposable = preview.generatedFrames.start(next: { update in
            switch update {
            case let .image(image): World.current.log("preview", image.text)
            case .waitingForData: World.current.log("preview", "waiting")
            }
        })
    }
    public func generate(_ time: Double) { preview.generateFrame(at: time) }
    public func cancel() { preview.cancelPendingFrames() }
}
"""
for target in ("Before", "After"):
    write(target, "Loader.swift", LOADER)
    write(target, "Driver.swift", DRIVER.replace("NAME", target))

write("Compare", "main.swift", """
import After
import Before
import Foundation
import MediaDecodeXPC
import MediaPlayerCore
import OnDeviceSpeech
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia

struct Random: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &+ 0x9e3779b97f4a7c15
        var value = state
        value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
        return value ^ (value >> 31)
    }
}

func pump(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
func settle() {
    World.current.touch()
    let limit = Date().addingTimeInterval(20)
    repeat { pump(0.02) } while World.current.idle < 0.35 && Date() < limit
}

func playlist(_ random: inout Random, id: Int, size: inout Int, duration: Double) -> String {
    var text = "#EXTM3U\\n#EXT-X-VERSION:7\\n#EXT-X-TARGETDURATION:10\\n#EXT-X-MAP:URI=\\"mtproto:\\(id)\\",BYTERANGE=\\"20@0\\"\\n"
    var offset = 20, time = 0.0
    while time < duration {
        let length = Double.random(in: 2 ... 12, using: &random), count = Int.random(in: 1 ... 200, using: &random)
        text += "#EXTINF:\\(length),\\n#EXT-X-BYTERANGE:\\(count)@\\(offset)\\nmtproto:\\(id)\\n"
        offset += count; time += length
    }
    size = offset
    text += "#EXT-X-ENDLIST\\n"
    switch Int.random(in: 0 ..< 12, using: &random) {
    case 0: return String(text.prefix(Int.random(in: 0 ..< text.count, using: &random)))
    case 1: return text.replacingOccurrences(of: "BYTERANGE:", with: "BYTERANGE:-")
    case 2: return text.replacingOccurrences(of: "EXTINF:", with: "EXTINF:nan")
    case 3: size -= Int.random(in: 1 ... min(size - 1, 300), using: &random); return text
    default: return text
    }
}

enum Side { case before, after }

func captions(_ side: Side, _ number: UInt64) -> [String: [String]] {
    var random = Random(state: number)
    let world = World(seed: number)
    World.current = world
    MediaDecodeClient.shared.reset(); SpeechModels.shared.reset(); SpeechRecognizer.foregroundSpeechActive = false
    let id = Int(number) * 2 + (side == .before ? 0 : 1)
    let duration = Double.random(in: 1 ... 150, using: &random)
    let isLocal = Int.random(in: 0 ..< 3, using: &random) == 0, hasHLS = Int.random(in: 0 ..< 4, using: &random) != 0
    var size = Int.random(in: 1 ... 3000, using: &random)
    let list = playlist(&random, id: 7, size: &size, duration: duration)
    func bytes(_ count: Int) -> Data { Data((0 ..< max(0, count)).map { _ in UInt8.random(in: 0 ... 255, using: &random) }) }
    world.files = ["video": bytes(size), "quality": bytes(size), "playlist": Data(list.utf8)]
    if isLocal || !hasHLS { world.local.insert("video") }
    if Bool.random(using: &random) { world.local.insert("quality") }
    let listSize: Int64? = [nil, 0, 2_097_153][safe: Int.random(in: 0 ..< 20, using: &random)] ?? Int64(list.utf8.count)
    HLSVideoContent.chosen = hasHLS ? (FileMediaReference(8, name: "playlist", size: listSize), FileMediaReference(9, name: "quality", size: Int64(size))) : nil
    let file = FileMediaReference(id, name: "video", size: Int.random(in: 0 ..< 25, using: &random) == 0 ? nil : Int64(size))
    let engine = TelegramEngine(account: 1), requested = Int.random(in: 0 ..< 4, using: &random) != 0
    var time = 0.0, width: CGFloat = 640, plays = false
    let clock: () -> (MediaPlayerStatus, CGFloat)? = {
        (MediaPlayerStatus(generationTimestamp: plays ? 0 : 5, duration: duration, timestamp: time, baseRate: 1.5, status: plays ? .playing : .paused), width)
    }
    func make() -> AnyObject {
        switch side {
        case .before: let it = BeforeCaptions(engine: engine, file: file, duration: duration, requested: requested); it.clock = clock; it.start(); return it
        case .after: let it = AfterCaptions(engine: engine, file: file, duration: duration, requested: requested); it.clock = clock; it.start(); return it
        }
    }
    var controller: AnyObject? = make()
    settle()
    for _ in 0 ..< 5 {
        world.log("notify", "step")
        switch Int.random(in: 0 ..< 9, using: &random) {
        case 0: SpeechRecognizer.foregroundSpeechActive.toggle()
        case 1: SpeechModels.shared.version += 1; SpeechModels.shared.revision.set(1)
        case 2: width = [20, 300, 599, 600, 1200].randomElement(using: &random)!
        case 3: controller = nil; pump(0.05); controller = make()
        case 4: time = [Double.nan, -5, 1e12].randomElement(using: &random)!
        case 5: plays.toggle()
        default: time = Double.random(in: 0 ... duration, using: &random)
        }
        settle()
        guard time.isFinite, time >= 0, time <= duration, !plays else { continue }
        for _ in 0 ..< 4 {
            time = min(duration, time + Double.random(in: 0 ... 1, using: &random))
            settle()
        }
    }
    controller = nil
    settle()
    return world.events
}

func preview(_ side: Side, _ number: UInt64) -> [String: [String]] {
    previews(side, number)
    settle()
    return World.current.events
}

func previews(_ side: Side, _ number: UInt64) {
    var random = Random(state: number)
    let world = World(seed: number)
    World.current = world
    MediaDecodeClient.shared.reset()
    let file = FileMediaReference(1, name: "video", size: Bool.random(using: &random) ? 100 : nil), postbox = Postbox()
    let generate: (Double) -> Void, cancel: () -> Void
    switch side {
    case .before: let it = BeforePreview(postbox: postbox, file: file); generate = it.generate; cancel = it.cancel
    case .after: let it = AfterPreview(postbox: postbox, file: file); generate = it.generate; cancel = it.cancel
    }
    settle()
    for _ in 0 ..< 6 {
        switch Int.random(in: 0 ..< 8, using: &random) {
        case 0: cancel()
        case 1: generate([Double.nan, -3, .infinity].randomElement(using: &random)!)
        case 2, 3:
            for _ in 0 ..< 4 { generate(Double.random(in: 0 ... 100, using: &random)) }
        default: generate(Double.random(in: 0 ... 100, using: &random))
        }
        settle()
    }
}

extension Array { subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil } }

let count = UInt64(CommandLine.arguments[1])!, seed = UInt64(CommandLine.arguments[2])!
var different = 0, events: [String: Int] = [:]
for number in seed ..< seed + count {
    for (name, run) in [("captions", captions), ("preview", preview)] {
        let before = run(.before, number), after = run(.after, number)
        for (channel, list) in before { events[name + " " + channel, default: 0] += list.count }
        guard before != after else { continue }
        different += 1
        for channel in Set(before.keys).union(after.keys).sorted() where before[channel] != after[channel] {
            let old = before[channel] ?? [], new = after[channel] ?? []
            let index = zip(old, new).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(old.count, new.count)
            print("\\(name) \\(number) \\(channel) \\(index): \\((old[safe: index] ?? "-").prefix(300)) | \\((new[safe: index] ?? "-").prefix(300))")
        }
    }
    if number % 20 == 0 { print("video \\(number)"); fflush(stdout) }
}
for (name, count) in events.sorted(by: { $0.key < $1.key }) { print("\\(name): \\(count) events") }
print("\\(count) random videos, \\(different) different")
exit(different == 0 ? 0 : 1)
""")

base = ["SwiftSignalKit", "Postbox", "TelegramCore", "LoomCore", "LoomAppKit", "LoomUI", "MediaPlayerCore", "TelegramMedia", "MediaDecodeXPC", "LottiePlayer", "OnDeviceSpeech", "HLSPlayback"]
stub_dependencies = {
    "Postbox": ["SwiftSignalKit"], "TelegramCore": ["Postbox", "SwiftSignalKit"], "LoomUI": ["LoomAppKit"], "TelegramMedia": ["TelegramCore"],
    "MediaDecodeXPC": ["Postbox"], "LottiePlayer": ["LoomCore", "MediaDecodeXPC", "Postbox", "TelegramCore"], "OnDeviceSpeech": ["Postbox", "SwiftSignalKit"],
}
targets = [(name, stub_dependencies.get(name, [])) for name in base]
for target in ("Before", "After"):
    rules = "GalleryRules" + target
    if (sources / rules).exists():
        targets.append((rules, ["SwiftSignalKit", "HLSPlayback"]))
        targets.append((target, base + [rules]))
    else:
        targets.append((target, base))
listed = ",\n".join(f'    .target(name: "{name}", dependencies: {str(needs).replace(chr(39), chr(34))})' for name, needs in targets)
(root / "Package.swift").write_text(f"""// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "Compare", platforms: [.macOS(.v10_15)], targets: [
{listed},
    .executableTarget(name: "Compare", dependencies: ["Before", "After", "MediaDecodeXPC", "MediaPlayerCore", "OnDeviceSpeech", "Postbox", "SwiftSignalKit", "TelegramCore", "TelegramMedia"]),
])
""")
if args.write_only:
    raise SystemExit(0)
subprocess.run(["swift", "build", "--package-path", str(root), "-c", "release"], check=True)
binary = str(root / ".build/release/Compare")
jobs = min(int(args.jobs), int(args.count))
share, seed = int(args.count) // jobs, int(args.seed)
running = [subprocess.Popen([binary, str(share), str(seed + index * share)]) for index in range(jobs)]
raise SystemExit(max(process.wait() for process in running))
