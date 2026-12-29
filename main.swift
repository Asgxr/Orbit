import os
import Cocoa
import ScreenCaptureKit
import SwiftUI
import UniformTypeIdentifiers
import ImageIO

let names = ["PNG","JPEG","TIFF","PDF","Папка","Экран","Область","Word","1 PDF","OCR → Word","Копия","Текст","Свернуть","Порядок"]
let icons = ["photo","photo.stack","doc.richtext","doc.text","folder","display","viewfinder","doc.text.fill","square.stack","text.viewfinder","doc.on.doc","text.alignleft","arrow.down.right.and.arrow.up.left","folder.badge.gearshape"]
let folder = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Orbit",isDirectory:true)
enum Destination:String, CaseIterable {
    case shots="Скриншоты", images="Изображения", pdf="PDF", word="Word", other="Другие файлы"
    var url:URL { folder.appendingPathComponent(rawValue,isDirectory:true) }
    static func prepare() throws {
        for category in allCases {try FileManager.default.createDirectory(at:category.url,withIntermediateDirectories:true)}
    }
}
func copyPNG(_ png:Data,to board:NSPasteboard = .general)->Bool {
    board.prepareForNewContents(with:.currentHostOnly)
    return board.setData(png,forType:.png)
}
func save(_ image:CGImage,_ index:Int,_ title:String,beside input:URL) throws -> URL {
    try writeCopy(encoded(image,index),title,[UTType.png,.jpeg,.tiff,.pdf][index].preferredFilenameExtension!,beside:input)
}
func encoded(_ image:CGImage,_ index:Int)throws->Data {
    let type = [UTType.png,.jpeg,.tiff,.pdf][index]
    let data = NSMutableData()
    if index == 3 {
        var box = CGRect(x:0,y:0,width:image.width,height:image.height)
        guard let sink = CGDataConsumer(data:data),
              let pdf = CGContext(consumer:sink,mediaBox:&box,nil) else { throw CocoaError(.fileWriteUnknown) }
        pdf.beginPDFPage(nil)
        pdf.draw(image,in:box)
        pdf.endPDFPage()
        pdf.closePDF()
        guard data.length > 0 else {throw CocoaError(.fileWriteUnknown)}
    } else {
        guard let dest = CGImageDestinationCreateWithData(data,type.identifier as CFString,1,nil) else { throw CocoaError(.fileWriteUnknown) }
        var frame = image
        if index == 1 {
            guard let ctx = CGContext(data:nil,width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else {throw CocoaError(.fileWriteUnknown)}
            let rect = CGRect(x:0,y:0,width:image.width,height:image.height)
            ctx.setFillColor(gray:1,alpha:1)
            ctx.fill(rect)
            ctx.draw(image,in:rect)
            guard let flat = ctx.makeImage() else {throw CocoaError(.fileWriteUnknown)}
            frame = flat
        }
        CGImageDestinationAddImage(dest,frame,[kCGImageDestinationLossyCompressionQuality:0.93] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {throw CocoaError(.fileWriteUnknown)}
    }
    return data as Data
}
func writeCopy(_ data:Data,_ title:String,_ ext:String,beside input:URL)throws->URL {
    try writeOutput(data,title,ext,in:input.deletingLastPathComponent())
}
func saveScreenshot(_ png:Data)throws->URL {
    try FileManager.default.createDirectory(at:Destination.shots.url,withIntermediateDirectories:true)
    return try writeOutput(png,"Снимок","png",in:Destination.shots.url)
}
func writeOutput(_ data:Data,_ title:String,_ ext:String,in directory:URL)throws->URL {
    var number = 1
    while true {
        let suffix = number == 1 ? "" : " (\(number))"
        let url = directory.appendingPathComponent(title+suffix+"."+ext)
        do {
            try (data as Data).write(to:url,options:.withoutOverwriting)
            return url
        } catch CocoaError.fileWriteFileExists {
            number += 1
        }
    }
}
class Selection:ObservableObject {
    @Published var index = -1
    @Published var restoring=false
    func label(_ action:Int)->String {restoring && action==12 ? "Вернуть" : names[action]}
    @Published var actions=[0,1,2,3,9,4,5,6,12,13]
}
struct Slice: Shape {
    let i:Int
    let count:Int
    func path(in rect:CGRect)->Path {
        var p = Path()
        let c = CGPoint(x:180,y:180)
        let a = Double(i)*360/Double(count)-90
        p.addArc(center:c,radius:176,startAngle:.degrees(a-(180/Double(count)-0.4)),endAngle:.degrees(a+(180/Double(count)-0.4)),clockwise:false)
        p.addArc(center:c,radius:66,startAngle:.degrees(a+(180/Double(count)-0.4)),endAngle:.degrees(a-(180/Double(count)-0.4)),clockwise:true)
        p.closeSubpath()
        return p
    }
}
struct Ring:View {
    @ObservedObject var state:Selection
    private var selected:Int? {
        state.actions.indices.contains(state.index) ? state.actions[state.index] : nil
    }
    var body:some View {
        ZStack {
            Circle().fill(Color(white:0.035))
                .overlay(Circle().strokeBorder(.white.opacity(0.28),lineWidth:1))
            ForEach(0..<state.actions.count,id:\.self) { i in
                let active = state.index == i
                let action = state.actions[i]
                let angle = Double(i)*Double.pi*2/Double(state.actions.count)
                Slice(i:i,count:state.actions.count)
                    .fill(active ? Color.white : Color(white:0.115))
                Image(systemName:state.restoring && action==12 ? "arrow.up.left.and.arrow.down.right" : icons[action])
                    .font(.system(size:24,weight:.regular))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(active ? Color.black : Color.white)
                    .accessibilityLabel(Text(state.label(action)))
                    .offset(x:122*sin(angle),y:-122*cos(angle))
            }
            Circle().stroke(.white.opacity(0.18),lineWidth:1).frame(width:125,height:125)
            VStack(spacing:7) {
                if let action=selected {
                    Text(state.label(action)).font(.system(size:18,weight:.semibold))
                        .lineLimit(1).minimumScaleFactor(0.72).frame(width:110)
                    Text("Отпустите").font(.system(size:11)).foregroundStyle(.white.opacity(0.7))
                } else {
                    ZStack {
                        Circle().frame(width:6,height:6)
                        ForEach(0..<6,id:\.self) { n in
                            Circle().frame(width:6,height:6).offset(x:8)
                                .rotationEffect(.degrees(Double(n)*60))
                        }
                    }.frame(width:24,height:24)
                    Text("ORBIT").tracking(2.5).font(.system(size:13,weight:.semibold))
                }
            }.foregroundStyle(.white)
        }.frame(width:360,height:360)
    }
}
class Overlay:NSPanel {
    override var canBecomeKey:Bool {true}
    init(_ frame:NSRect) {
        super.init(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        isOpaque=false
        backgroundColor = .clear
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
    }
    override func cancelOperation(_ sender:Any?) { orderOut(nil) }
}
class Region:NSView {
    var start = CGPoint.zero
    var area = CGRect.zero
    var done:((CGRect)->Void)?
    override var acceptsFirstResponder:Bool {true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func resetCursorRects(){ addCursorRect(bounds,cursor:.crosshair) }
    override func mouseDown(with event:NSEvent){ start=event.locationInWindow }
    override func mouseDragged(with event:NSEvent){
        let end=event.locationInWindow
        area=CGRect(x:start.x,y:start.y,width:end.x-start.x,height:end.y-start.y).standardized
        needsDisplay=true
    }
    override func mouseUp(with event:NSEvent){
        mouseDragged(with:event)
        let r=window!.convertToScreen(area)
        window?.orderOut(nil)
        if r.width>2 && r.height>2 {done?(r)}
    }
    override func keyDown(with event:NSEvent){if event.keyCode==53 {window?.orderOut(nil)}}
    override func draw(_ dirtyRect:NSRect){
        NSColor.black.withAlphaComponent(0.32).setFill()
        bounds.fill()
        area.fill(using:.clear)
        NSColor.white.setStroke()
        NSBezierPath(rect:area).stroke()
        let tip="Выделите область   ·   Esc для отмены" as NSString
        tip.draw(at:NSPoint(x:bounds.midX-140,y:bounds.height-80),withAttributes:[.foregroundColor:NSColor.white,.backgroundColor:NSColor.black,.font:NSFont.systemFont(ofSize:15)])
    }
}
let featureTitles=["Фото или PDF в PNG","Фото или PDF в JPEG","Фото в TIFF","В PDF","Снимки и архив","Снимок экрана","Снимок области","PDF в Word","Фото в один PDF","Распознать в Word","PDF в Word · копия страниц","PDF в Word · сплошной текст"] + ["Свернуть и вернуть окна", "Порядок и автосортировка"]

final class Features:ObservableObject {
    @Published private(set) var off=Set(UserDefaults.standard.array(forKey:"disabledActions") as? [Int] ?? [])
    func allows(_ id:Int)->Bool { !off.contains(id) }
    func set(_ id:Int,_ on:Bool) {
        if on { off.remove(id) } else { off.insert(id) }
        UserDefaults.standard.set(off.sorted(),forKey:"disabledActions")
    }
}

struct FeaturePanel:View {
    @ObservedObject var features:Features
    let update:(Int)->Void
    func section(_ title:String,_ ids:[Int])->some View {
        VStack(alignment:.leading,spacing:7) {
            Text(title).font(.headline).foregroundStyle(.secondary)
            ForEach(ids,id:\.self) { id in
                HStack {
                    Image(systemName:icons[id]).frame(width:23)
                    Text(featureTitles[id])
                    Spacer()
                    Toggle(featureTitles[id],isOn:Binding(get:{features.allows(id)},set:{ value in
                        features.set(id,value)
                        update(id)
                    })).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }.frame(height:23)
            }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Функции Orbit").font(.title2.bold())
            Text("Изменения сразу действуют в круге и меню.").foregroundStyle(.secondary)
            section("Конвертация",[0,1,2,3,8,7,9,10,11])
            Divider()
            section("Снимки и файлы",[5,6,4])
            Divider()
            section("Система",[12,13])
            Text("Окна · ⌃⌥D. Выключение «Порядка» приостанавливает оба расписания.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }.padding(22).frame(width:390).background(Color(white:0.08)).preferredColorScheme(.dark)
    }
}

class App:NSObject,NSApplicationDelegate {
    let item=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
    let features=Features()
    private var settings:NSWindow?
    @objc func showFeatures(){
        if settings == nil {
            let view=FeaturePanel(features:features){ [weak self] id in self?.refresh(id) }
            let window=NSWindow(contentViewController:NSHostingController(rootView:view))
            window.styleMask=[.titled,.closable]
            window.title="Orbit"
            window.appearance=NSAppearance(named:.darkAqua)
            window.isReleasedWhenClosed=false
            window.center()
            settings=window
        }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }
    private func refresh(_ id:Int){
        if visible {ring.orderOut(nil);visible=false;cached=nil;since=nil;poll(0.13)}
        if id==12 {
            desktopKey.unregister()
            shortcutReady=features.allows(12) && desktopKey.register()
            item.menu?.item(withTag:12)?.title=(state.restoring ? "Вернуть окна":"Свернуть все окна")+(shortcutReady ? "    ⌃⌥D":"")
            if shortcutReady {checkWindowControl()}
        }
        if id==13 {
            desktopSorter.setAllowed(features.allows(13))
            downloadSorter.setAllowed(features.allows(13))
        }
        for row in item.menu?.items ?? [] where row.action == #selector(pick) {
            row.isHidden = !features.allows(row.tag)
        }
    }
    let state=Selection()
    let desktopKey=DesktopKey()
    let desktopSorter=DesktopSorter()
    let downloadSorter=DesktopSorter(downloads:true)
    let windowToggle=WindowToggle()
    var shortcutReady=false
    lazy var ring:Overlay = {
        let panel=Overlay(NSRect(x:0,y:0,width:360,height:360))
        panel.contentView=NSHostingView(rootView:Ring(state:state))
        panel.ignoresMouseEvents=true
        return panel
    }()
    var visible=false
    var cached:[URL]?
    var timer:Timer?
    func poll(_ interval:Double){
        timer?.invalidate()
        timer=Timer.scheduledTimer(withTimeInterval:interval,repeats:true){[weak self] _ in self?.tick()}
        timer?.tolerance=interval*0.12
    }
    var region:Overlay?
    var since:Date?
    var initial = CGPoint.zero
    var busy=false
    var screen:NSScreen { NSScreen.screens.first{$0.frame.contains(NSEvent.mouseLocation)} ?? NSScreen.screens[0] }
    func applicationDidFinishLaunching(_ note:Notification){
        item.button?.image=NSImage(systemSymbolName:"circle.hexagongrid",accessibilityDescription:"Orbit")
        item.button?.toolTip="Orbit · удерживайте ⌥ ⌘"
        let menu=NSMenu()
        menu.addItem(withTitle:"Orbit    ·    Удерживайте ⌥ ⌘",action:nil,keyEquivalent:"")
        let settingsRow=menu.addItem(withTitle:"Функции…",action:#selector(showFeatures),keyEquivalent:",")
        settingsRow.target=self
        settingsRow.image=NSImage(systemSymbolName:"slider.horizontal.3",accessibilityDescription:nil)
        menu.addItem(.separator())
        for (i,title) in featureTitles.prefix(12).enumerated(){
            if i==4 || i==5 || i==7 {menu.addItem(.separator())}
            let row=menu.addItem(withTitle:title,action:#selector(pick),keyEquivalent:"")
            row.target=self
            row.tag=i
            row.image=NSImage(systemSymbolName:icons[i],accessibilityDescription:nil)
        }
        menu.addItem(.separator())
        desktopKey.action = { [weak self] in self?.run(12) }
        let registered=features.allows(12) && desktopKey.register()
        shortcutReady=registered
        Logger(subsystem:"local.asger.Orbit",category:"WindowControl").notice("Hotkey registered: \(registered,privacy:.public)")
        let minimize=menu.addItem(withTitle:registered ? "Свернуть все окна    ⌃⌥D" : "Свернуть все окна",action:#selector(pick),keyEquivalent:"")
        minimize.target=self
        minimize.tag=12
        minimize.image=NSImage(systemSymbolName:icons[12],accessibilityDescription:nil)
        desktopSorter.install(menu,allowed:features.allows(13))
        downloadSorter.install(menu,allowed:features.allows(13))
        menu.addItem(withTitle:"Разрешения…",action:#selector(permissions),keyEquivalent:"").target=self
        menu.addItem(withTitle:"Завершить Orbit",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        item.menu=menu
        refresh(-1)
        poll(0.13)
        let first = !UserDefaults.standard.bool(forKey:"permissionSetupCompleted")
        if first {
            UserDefaults.standard.set(true,forKey:"permissionSetupCompleted")
            if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
        }
        checkPermissions(request:first)
        DispatchQueue.main.asyncAfter(deadline:.now()+1) {if self.features.allows(12) {self.checkWindowControl()}}
    }
    var finderOK=false
    func checkPermissions(request:Bool = false){
        let prefs=UserDefaults.standard
        prefs.set(CGPreflightScreenCaptureAccess(),forKey:"screenGranted")
        DispatchQueue.global(qos:.utility).async {
            let target=NSAppleEventDescriptor(bundleIdentifier:"com.apple.finder")
            let result=AEDeterminePermissionToAutomateTarget(target.aeDesc,typeWildCard,typeWildCard,request)
            DispatchQueue.main.async {
                self.finderOK=result==noErr
                prefs.set(Int(result),forKey:"finderPermissionStatus")
                Logger(subsystem:"local.asger.Orbit",category:"Permissions").notice("Screen granted: \(CGPreflightScreenCaptureAccess(),privacy:.public), Finder status: \(result,privacy:.public)")
            }
        }
    }
    @objc func permissions(){
        let a=NSAlert()
        a.messageText="Разрешения Orbit на этом Mac"
        a.informativeText="Снимки экрана: "+(CGPreflightScreenCaptureAccess() ? "разрешены" : "нужен доступ")+"\nВыделение в Finder: "+(finderOK ? "разрешено" : "проверьте доступ")+"\n\nДля снимков включите запись экрана. Для конвертации выделения разрешите управление Finder в разделе «Автоматизация»."
        a.addButton(withTitle:"Запись экрана")
        a.addButton(withTitle:"Автоматизация")
        a.addButton(withTitle:"Закрыть")
        NSApp.activate()
        switch a.runModal() {
        case .alertFirstButtonReturn:
            if !CGPreflightScreenCaptureAccess() {_ = CGRequestScreenCaptureAccess()}
            if !CGPreflightScreenCaptureAccess() {openPrivacy("ScreenCapture")}
        case .alertSecondButtonReturn:
            DispatchQueue.global(qos:.userInitiated).async {
                let t=NSAppleEventDescriptor(bundleIdentifier:"com.apple.finder")
                let rc=AEDeterminePermissionToAutomateTarget(t.aeDesc,typeWildCard,typeWildCard,true)
                DispatchQueue.main.async {
                    self.finderOK=rc==noErr
                    if !self.finderOK {self.openPrivacy("Automation")}
                }
            }
        default:break
        }
    }
    func openPrivacy(_ pane:String){
        if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_"+pane) {NSWorkspace.shared.open(url)}

    }
    @objc func pick(_ row:NSMenuItem){run(row.tag)}
    func tick(){
        guard !busy,region?.isVisible != true else {since=nil;return}
        let held=NSEvent.modifierFlags.intersection([.command,.option,.control,.shift]) == [.command,.option]
        if !held {
            if since != nil && !visible {poll(0.13)}
            since=nil
            if visible {
                visible=false
                poll(0.13)
                ring.orderOut(nil)
                if state.index>=0 {run(state.actions[state.index])}
                cached=nil
            }
            return
        }
        if since==nil {since=Date();poll(0.04)}
        guard Date().timeIntervalSince(since!)>0.3 else {return}
        let p=NSEvent.mouseLocation
        if !visible {
            state.index = -1
            if [0,1,2,3,7,8,9,10,11].contains(where:features.allows) && finderOK && NSWorkspace.shared.frontmostApplication?.bundleIdentifier=="com.apple.finder" {
                cached=selection()
            } else {cached=nil}
            let files=cached ?? []
            let types=Set(files.map(kind))
            if types==["pdf"] {state.actions=[7,10,11,0,1,9,4,5,6,12,13]}
            else if types==["office"] {state.actions=[3,4,5,6,12,13]}
            else if types==["image"] {state.actions=[0,1,2,3]+(files.count>1 ? [8] : [])+[9,4,5,6,12,13]}
            else {state.actions=[0,1,2,3,7,8,9,4,5,6,12,13]}
            state.actions=state.actions.filter(features.allows)
            guard NSEvent.modifierFlags.contains([.command,.option]) else {since=nil;cached=nil;poll(0.13);return}
            visible=true
            poll(0.02)
            let f=screen.visibleFrame
            initial=p
            ring.setFrameOrigin(NSPoint(x:min(max(p.x-180,f.minX),f.maxX-360),y:min(max(p.y-180,f.minY),f.maxY-360)))
            state.index = -1
            if !state.actions.isEmpty {ring.orderFrontRegardless()}
            return
        }
        guard !state.actions.isEmpty else {return}
        if hypot(p.x-initial.x,p.y-initial.y)<10 {if state.index != -1 {state.index = -1};return}
        let x=p.x-ring.frame.midX,y=p.y-ring.frame.midY
        let r=hypot(x,y)
        let n=state.actions.count
        let next = r<65 || r>180 ? -1 : (Int(round(atan2(x,y)*Double(n)/(2*Double.pi)))+n)%n
        if state.index != next {state.index=next}
    }
    func alert(_ msg:String){
        NSApp.activate()
        let a=NSAlert()
        a.messageText="Orbit"
        a.informativeText=msg
        a.runModal()
    }
    var clearStatus:Timer?
    func status(_ text:String){
        clearStatus?.invalidate()
        item.button?.title=" "+text
        clearStatus=Timer.scheduledTimer(withTimeInterval:3,repeats:false){[weak self] _ in
            if self?.busy == false {self?.item.button?.title=""}
        }
    }
    func access(_ files:[URL])->[URL] {
        let defaults=UserDefaults.standard
        var saved=defaults.dictionary(forKey:"writableFolders") as? [String:Data] ?? [:]
        var active=[URL]()
        for dir in Set(files.map{$0.deletingLastPathComponent()}) {
            let key=dir.path
            var stale=false
            if let data=saved[key],let url=try? URL(resolvingBookmarkData:data,options:[.withSecurityScope,.withoutUI,.withoutMounting],relativeTo:nil,bookmarkDataIsStale:&stale),url.startAccessingSecurityScopedResource(){
                if FileManager.default.isWritableFile(atPath:key) {
                    active.append(url)
                    if stale {
                        saved[key]=try? url.bookmarkData(options:[.withSecurityScope],includingResourceValuesForKeys:nil,relativeTo:nil)
                        defaults.set(saved,forKey:"writableFolders")
                    }
                    continue
                }
                url.stopAccessingSecurityScopedResource()
            }
            if FileManager.default.isWritableFile(atPath:key) && files.filter({$0.deletingLastPathComponent()==dir}).allSatisfy({FileManager.default.isReadableFile(atPath:$0.path)}) {continue}
            let panel=NSOpenPanel()
            panel.canChooseDirectories=true
            panel.canChooseFiles=false
            panel.directoryURL=dir
            panel.message="Разрешите Orbit сохранять копии рядом с оригиналами в папке «"+dir.lastPathComponent+"» для быстрой конвертации. Доступ сохранится на этом Mac."
            panel.prompt="Разрешить"
            NSApp.activate()
            if panel.runModal() == .OK,let url=panel.url,url.standardizedFileURL.path==dir.standardizedFileURL.path {
                saved[key]=try? url.bookmarkData(options:[.withSecurityScope],includingResourceValuesForKeys:nil,relativeTo:nil)
                defaults.set(saved,forKey:"writableFolders")
                if url.startAccessingSecurityScopedResource(){active.append(url)}
            }
        }
        return active
    }
    func selection()->[URL] {
                let script = NSAppleScript(source: """
                tell application "Finder"
                    set chosen to selection as alias list
                    set paths to {}
                    repeat with f in chosen
                        set end of paths to POSIX path of f
                    end repeat
                    return paths
                end tell
                """)
                var error:NSDictionary?
                guard let list=script?.executeAndReturnError(&error), error == nil else {

                    alert("Нет доступа к выделению. В настройках macOS откройте «Конфиденциальность и безопасность» → «Автоматизация» и разрешите Orbit управлять Finder.\n"+(error?["NSAppleScriptErrorMessage"] as? String ?? ""))
                    return []
                }
                finderOK=true
                return (0..<list.numberOfItems).compactMap { n -> URL? in
                    guard let path=list.atIndex(n+1)?.stringValue else {return nil}
                    let url=URL(fileURLWithPath:path,isDirectory:false)
                    guard !kind(url).isEmpty else {return nil}
                    return url
                }
    }
    func accepts(_ file:URL,_ i:Int)->Bool {
        switch kind(file) {
        case "office":return i==3
        case "pdf":return [0,1,7,9,10,11].contains(i)
        case "image":return [0,1,2,3,8,9].contains(i)
        default:return false
        }
    }
    private var sorting=false
    private func tidy(){
        guard !sorting else {return}
        sorting=true
        status("Сортировка…")
        var remaining=2, moved=0, errors=0
        for sorter in [desktopSorter,downloadSorter] {
            sorter.sortNow { count, failures in
                moved+=count
                errors+=failures
                remaining-=1
                guard remaining==0 else {return}
                self.sorting=false
                if !self.busy {
                    self.status(errors>0 ? "Перемещено: \(moved) · Проверьте меню" :
                        (moved==0 ? "✓ Уже чисто" : "✓ Перемещено: \(moved)"))
                }
            }
        }
    }
    func run(_ i:Int){
        guard features.allows(i) else {return}
        if i==13 && !busy {tidy();return}
        guard !busy else {return}
        if i==12 { minimizeWindows();return }
        if i==4 {
            do {try Destination.prepare()
                NSWorkspace.shared.open(folder)
            } catch {alert(error.localizedDescription)}
        } else if i==5 { shot(screen.frame) }
        else if i==6 {
            let panel=Overlay(screen.frame)
            region=panel
            let view=Region(frame:NSRect(origin:.zero,size:panel.frame.size))
            view.done={[weak self] in self?.shot($0)}
            panel.contentView=view
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(view)
        } else {
            busy=true
            let quick = cached != nil || NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder"
            let files:[URL]
            if quick {
                files=(cached ?? selection()).filter{ accepts($0,i) }
                guard !files.isEmpty else {busy=false; status("Выберите файлы");return}
            } else {
                NSApp.activate()
                let picker=NSOpenPanel()
                let officeTypes=officeExtensions.compactMap{UTType(filenameExtension:$0)}
                picker.allowedContentTypes = [7,10,11].contains(i) ? [.pdf] : (i==3 ? [.image]+officeTypes : ([0,1,9].contains(i) ? [.image,.pdf] : [.image]))
                picker.allowsMultipleSelection=true
                picker.prompt="В "+names[i]
                picker.message="Копии сохранятся рядом с оригиналами и выделятся в Finder."
                guard picker.runModal() == .OK else {busy=false;return}
                files=picker.urls
            }
            let grants=access(files)
            item.button?.title=" …"
            DispatchQueue.global(qos:.userInitiated).async {
                var outputs=[URL]()
                var failures=[String]()
                let jobs = i==8 ? [files] : files.map {[$0]}
                for job in jobs {
                    autoreleasepool {
                        do {
                            if i==8 {outputs.append(try mergePhotos(job))}
                            else {try processFile(job[0],i,into:&outputs)}
                        } catch {
                            failures.append(job[0].lastPathComponent+" — "+error.localizedDescription)
                        }
                    }
                }
                let results=outputs,errors=failures
                DispatchQueue.main.async {
                    self.busy=false
                    defer {grants.forEach{$0.stopAccessingSecurityScopedResource()}}
                    if !results.isEmpty {
                        NSWorkspace.shared.activateFileViewerSelecting(results)
                    }
                    self.status(errors.isEmpty ? "✓ "+names[i]+" × "+String(results.count) : "Ошибок: "+String(errors.count))
                    if !errors.isEmpty {
                        self.alert("Не удалось завершить конвертацию.\n"+errors.prefix(3).joined(separator:"\n"))
                    }
                }
            }
        }
    }
    var pendingRect:CGRect?
    var pendingDisplay:CGDirectDisplayID=0
    var pendingScale:CGFloat=1
    func shot(_ rect:CGRect){
        guard let display=NSScreen.screens.first(where:{$0.frame.contains(CGPoint(x:rect.midX,y:rect.midY))}),
              let number=display.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {return}
        let clipped=rect.intersection(display.frame)
        guard !clipped.isEmpty else {return}
        busy=true
        pendingRect=CGRect(x:clipped.minX-display.frame.minX,y:display.frame.maxY-clipped.maxY,width:clipped.width,height:clipped.height)
        pendingDisplay=number.uint32Value
        pendingScale=display.backingScaleFactor
        DispatchQueue.main.asyncAfter(deadline:.now()+0.18){
            guard CGPreflightScreenCaptureAccess() else {self.chooseDisplay();return}
            SCShareableContent.getExcludingDesktopWindows(false,onScreenWindowsOnly:true){ content,_ in
                DispatchQueue.main.async {
                    guard let display=content?.displays.first(where:{$0.displayID==self.pendingDisplay}) else {self.chooseDisplay();return}
                    let own=content?.applications.filter{$0.processID==ProcessInfo.processInfo.processIdentifier} ?? []
                    self.capture(SCContentFilter(display:display,excludingApplications:own,exceptingWindows:[]))
                }
            }
        }
    }
    func chooseDisplay(){
        let picker=SCContentSharingPicker.shared
        var config=SCContentSharingPickerConfiguration()
        config.allowedPickerModes=[.singleDisplay]
        picker.defaultConfiguration=config
        picker.add(self)
        picker.isActive=true
        picker.present(using:.display)
    }
    func finishPicker(){
        SCContentSharingPicker.shared.remove(self)
        SCContentSharingPicker.shared.isActive=false
    }
    func capture(_ filter:SCContentFilter,fromPicker:Bool=false){
        guard let rect=pendingRect else {return}
        pendingRect=nil
        let config=SCStreamConfiguration()
        config.sourceRect=rect
        config.width=max(1,Int((rect.width*pendingScale).rounded()))
        config.height=max(1,Int((rect.height*pendingScale).rounded()))
        config.showsCursor=false
        config.capturesAudio=false
        SCScreenshotManager.captureImage(contentFilter:filter,configuration:config){ img,err in
                if fromPicker { DispatchQueue.main.async {self.finishPicker()} }
                guard let img else {
                    DispatchQueue.main.async {
                        if !fromPicker {
                            self.pendingRect=rect
                            self.chooseDisplay()
                            return
                        }
                        self.busy=false
                        self.checkPermissions()
                        self.alert("Проверьте доступ к записи экрана в меню Orbit → Разрешения. "+(err?.localizedDescription ?? ""))
                    }
                    return
                }
                DispatchQueue.global(qos:.userInitiated).async {
                    do {
                        let png=try encoded(img,0)
                        DispatchQueue.main.async {
                            let copied=copyPNG(png)
                            DispatchQueue.global(qos:.userInitiated).async {
                                let result=Result {try saveScreenshot(png)}
                                DispatchQueue.main.async {
                                    self.busy=false
                                    switch result {
                                    case .success:self.status(copied ? "✓ Скопировано" : "Сохранено без копирования")
                                    case .failure(let error):self.alert((copied ? "Снимок в буфере, но не сохранён. " : "Не удалось сохранить снимок. ")+error.localizedDescription)
                                    }
                                }
                            }
                        }
                    } catch {
                        DispatchQueue.main.async {self.busy=false;self.alert(error.localizedDescription)}
                    }
                }
            }
    }
}
extension App:SCContentSharingPickerObserver {
    func contentSharingPicker(_ picker:SCContentSharingPicker,didCancelFor stream:SCStream?){
        DispatchQueue.main.async { self.finishPicker();self.pendingRect=nil;self.busy=false }
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker,didUpdateWith filter:SCContentFilter,for stream:SCStream?){
        DispatchQueue.main.asyncAfter(deadline:.now()+0.45){
            if let id=filter.includedDisplays.first?.displayID,id != self.pendingDisplay {
                self.finishPicker();self.pendingRect=nil;self.busy=false
                self.alert("Выберите тот экран, на котором вызвали Orbit.")
                return
            }
            self.capture(filter,fromPicker:true)
        }
    }
    func contentSharingPickerStartDidFailWithError(_ error:Error){
        DispatchQueue.main.async {self.finishPicker();self.pendingRect=nil;self.busy=false;self.alert(error.localizedDescription)}
    }
}
let app=NSApplication.shared
let delegate=App()
app.delegate=delegate
app.run()
