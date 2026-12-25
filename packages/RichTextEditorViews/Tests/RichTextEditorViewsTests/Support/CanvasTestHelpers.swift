#if os(macOS)
import AppKit
import LoomAppKit
#else
import Foundation
import LoomNavigation
import LoomSignalBridge
#endif
@testable import RichTextEditorViews
import LoomUI
import PlatformServices
import RichTextEditorCore

final class FakePasteboard: TextPasteboard {
    var string: String? { didSet { richFragment = nil } }
    var richFragment: Data?
    var hasStrings: Bool { !(string ?? "").isEmpty }
}

func cell(_ id: String, _ text: String) -> Cell {
    Cell(id: BlockID(id), blocks: [.paragraph(ParagraphBlock(id: BlockID(id + "p"), runs: [TextRun(text: text)]))])
}

#if os(macOS)
typealias TestHostView = NSView
typealias TestWindow = NSWindow
typealias TestScrollView = NSScrollView
typealias TestClipView = NSClipView
typealias TestEvent = NSEvent
#else
typealias TestHostView = LoomHostView
typealias TestWindow = PortableWindow
typealias TestScrollView = ScrollView
typealias TestClipView = ScrollView.ClipView
#endif

private var retainedTestWindows: [TestWindow] = []

@discardableResult
func showInWindow(_ view: TestHostView) -> TestWindow {
    #if os(macOS)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 800), styleMask: [.borderless], backing: .buffered, defer: false)
    #else
    let window = PortableWindow(size: CGSize(width: 600, height: 800))
    #endif
    guard let content = window.contentView else { preconditionFailure("The window has no content") }
    content.addSubview(view)
    view.frame = content.bounds
    window.makeFirstResponder(view)
    return window
}

func pointerEvent(_ kind: PlatformEventKind, at point: CGPoint = .zero, clicks: Int = 1, in window: TestWindow?) -> TestEvent {
    #if os(macOS)
    let types: [PlatformEventKind: NSEvent.EventType] = [.mouseDown: .leftMouseDown, .mouseDragged: .leftMouseDragged, .mouseUp: .leftMouseUp, .rightMouseDown: .rightMouseDown]
    return NSEvent.mouseEvent(with: types[kind]!, location: point, modifierFlags: [], timestamp: 0, windowNumber: window?.windowNumber ?? 0,
                              context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    #else
    return TestEvent(kind, in: window, at: point, clicks: clicks)
    #endif
}

func keyEvent(_ characters: String, code: UInt16, shift: Bool = false, in window: LoomPlatformWindow?) -> TestEvent {
    #if os(macOS)
    return NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? [.shift] : [], timestamp: ProcessInfo.processInfo.systemUptime,
                            windowNumber: window?.windowNumber ?? 0, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                            isARepeat: false, keyCode: code)!
    #else
    return TestEvent(.keyDown, in: window, key: code, characters: characters, modifiers: shift ? .shift : [])
    #endif
}

@available(macOS 12, *)
func makeCanvas(_ blocks: [Block], width: CGFloat = 320, height: CGFloat = 600, host: Bool = false) -> DocumentCanvasSession {
    makeCanvas(blocks.map { .core($0) }, width: width, height: height, host: host)
}

@available(macOS 12, *)
func makeCanvas(_ blocks: [CanvasModelBlock], width: CGFloat = 320, height: CGFloat = 600, host: Bool = false) -> DocumentCanvasSession {
    #if !os(macOS)
    TestTextEditors.install()
    #endif
    let v = DocumentCanvasSession()
    v.setModelBlocks(blocks, width: width)
    v.frame = CGRect(x: 0, y: 0, width: width, height: height)
    if host { retainedTestWindows.append(showInWindow(v.view)) }
    v.layoutSubtreeIfNeeded()
    return v
}

@available(macOS 12, *)
func twoParagraphCanvas() -> DocumentCanvasSession {
    makeCanvas([para("a", "Alpha"), para("b", "Beta")], width: 300, height: 200)
}

func para(_ id: String, _ text: String = "", style: ParagraphStyleName = .body, list: ListMembership? = nil) -> Block {
    .paragraph(ParagraphBlock(id: BlockID(id), style: style, list: list, runs: text.isEmpty ? [] : [TextRun(text: text)]))
}

func codeBlock(_ id: String, language: String? = nil, _ text: String = "") -> Block {
    .code(CodeBlock(id: BlockID(id), language: language, runs: text.isEmpty ? [] : [TextRun(text: text)]))
}

@available(macOS 12, *)
func region(_ v: DocumentCanvasSession, _ ref: TextNodeRef) -> LeafTextRegion? {
    v.allLeafRegions().first { $0.ref == ref }
}

@available(macOS 12, *)
func withUndo(_ v: DocumentCanvasSession, _ body: () -> Void) -> UndoManager {
    let u = UndoManager(); u.groupsByEvent = false
    v.undoManagerOverride = u
    u.beginUndoGrouping()
    body()
    u.endUndoGrouping()
    u.groupsByEvent = true
    return u
}

@available(macOS 12, *)
func canvasWith(_ text: String) -> (DocumentCanvasSession, Int) {
    let v = makeCanvas([para("p", text)], height: 200)
    return (v, region(v, .paragraph(BlockID("p")))!.globalStart)
}

@available(macOS 12, *)
func layout(_ canvas: DocumentCanvasSession) {
    canvas.layoutSubtreeIfNeeded()
    canvas.layoutSubtreeIfNeeded()
}

@available(macOS 12, *)
func caret(_ v: DocumentCanvasSession, _ pos: Int) {
    v.selectedGlobalRange = (pos, pos)
}

@available(macOS 12, *)
func selectParagraph(_ v: DocumentCanvasSession, _ id: String, _ lo: Int, _ hi: Int) {
    let r = v.allLeafRegions().first { $0.ref == .paragraph(BlockID(id)) }!
    v.anchor = r.globalStart + lo; v.head = r.globalStart + hi
}

@available(macOS 12, *)
func runs(_ v: DocumentCanvasSession, _ id: String) -> [TextRun] {
    for b in v.currentBlocks() { if case .paragraph(let p) = b, p.id == BlockID(id) { return p.runs } }
    return []
}

@available(macOS 12, *)
func cellRuns(_ v: DocumentCanvasSession, _ row: Int, _ col: Int) -> [TextRun] {
    guard let t = v.boxes.first(where: { $0 is TableBlockBox }) as? TableBlockBox,
          case .table(let model) = t.currentBlock() else { return [] }
    if case .paragraph(let p) = model.rows[row].cells[col].blocks[0] { return p.runs }
    return []
}

@available(macOS 12, *)
func hasTable(_ v: DocumentCanvasSession) -> Bool {
    v.currentBlocks().contains { if case .table = $0 { return true } else { return false } }
}

@available(macOS 12, *)
func pressReturn(_ canvas: DocumentCanvasSession, keyCode: UInt16 = 36, shift: Bool = false, in window: LoomPlatformWindow? = nil) {
    let event = keyEvent("\r", code: keyCode, shift: shift, in: window)
    #if os(macOS)
    canvas.view.keyDown(with: event)
    #else
    if let window { _ = window.send(event) } else { _ = canvas.handleDocumentKey(event) }
    #endif
}

@available(macOS 12, *)
func hostedBlocks(_ provider: @escaping (String, String, Bool, CGFloat) -> TestHostView?) -> (String, String, Bool, CGFloat) -> HostedMediaBlock? {
    { kind, mediaID, spoiler, width in provider(kind, mediaID, spoiler, width).map { HostedMediaBlock(view: $0) } }
}

@available(macOS 12, *)
func hostedTiles(_ provider: @escaping (String, Bool, CGSize) -> TestHostView?) -> (String, Bool, CGSize) -> HostedMediaBlock? {
    { mediaID, spoiler, size in provider(mediaID, spoiler, size).map { HostedMediaBlock(view: $0) } }
}

@available(macOS 12, *)
func hostedSlider(_ provider: @escaping ([String], [Bool], CGFloat, TestHostView?) -> TestHostView?) -> ([String], [Bool], CGFloat, HostedMediaBlock?) -> HostedMediaBlock? {
    { ids, spoilers, width, current in
        provider(ids, spoilers, width, current?.view.appKitView).map { view in current.flatMap { $0.view === view ? $0 : nil } ?? HostedMediaBlock(view: view) }
    }
}

@available(macOS 12, *)
func hostedControls(_ provider: @escaping (MediaControlsContext) -> TestHostView?) -> (MediaControlsContext) -> HostedMediaControls? {
    { context in provider(context).map { HostedMediaControls(view: $0, context: context) } }
}

@available(macOS 12, *)
extension DocumentCanvasSession {
    func box(containingGlobal pos: Int) -> (box: CanvasBlock, local: Int)? {
        for box in boxes where pos >= box.textStart && pos <= box.textStart + box.textLength { return (box, pos - box.textStart) }
        return nil
    }

    func setParagraphs(_ paragraphs: [ParagraphBlock], width: CGFloat) { setBlocks(paragraphs.map { .paragraph($0) }, width: width) }
    func currentParagraphs() -> [ParagraphBlock] { boxes.compactMap { ($0 as? BlockBox)?.currentParagraph() } }

    func mediaBoxesInSelection<T: CanvasBlock>(of type: T.Type) -> [T] {
        guard selFrom != selTo else { return [] }
        return boxes.compactMap { box in
            guard let media = box as? T, selFrom <= media.nodeStart, media.nodeStart < selTo else { return nil }
            return media
        }
    }
}

extension PlatformColor {
    static let purple = PlatformColor(red: 0.5, green: 0, blue: 0.5)
    static let red = PlatformColor(red: 1, green: 0, blue: 0)
    static let blue = PlatformColor(red: 0, green: 0, blue: 1)
}
