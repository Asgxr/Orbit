import Cocoa
import ScreenCaptureKit
import SwiftUI
import UniformTypeIdentifiers
import ImageIO

let names = ["PNG","JPEG","TIFF","PDF","Папка","Экран","Область","Word","1 PDF","OCR → Word","Копия","Текст"]
let icons = ["photo","photo.stack","doc.richtext","doc.text","folder","display","viewfinder","doc.text","square.stack","text.viewfinder","doc.on.doc","text.alignleft"]
let lime = Color(red:0.74,green:0.97,blue:0.36)
let navy = Color(red:0.055,green:0.12,blue:0.20)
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
func save(_ image:CGImage,_ index:Int,_ title:String) throws -> URL {
    try writeCopy(encoded(image,index),title,[UTType.png,.jpeg,.tiff,.pdf][index].preferredFilenameExtension!)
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
func writeCopy(_ data:Data,_ title:String,_ ext:String,screenshot:Bool = false)throws->URL {
    let category:Destination
    switch ext.lowercased() {
    case "pdf":category = .pdf
    case "doc","docx":category = .word
    case "jpg","jpeg","tiff","tif","png":category = screenshot ? .shots : .images
    default:category = .other
    }
    let directory=category.url
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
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
    @Published var actions=[0,1,2,3,9,4,5,6]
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
    var body:some View {
        ZStack {
            Circle().fill(navy.opacity(0.94)).overlay(Circle().stroke(.white.opacity(0.25)))
            ForEach(0..<state.actions.count,id:\.self) { i in
                let active = state.index == i
                Slice(i:i,count:state.actions.count).fill(active ? lime : Color.white.opacity(0.065))
                let angle = Double(i)*Double.pi*2/Double(state.actions.count)
                VStack(spacing:7){
                    Image(systemName:icons[state.actions[i]]).font(.system(size:23))
                    Text(names[state.actions[i]]).font(.system(size:11,weight:.semibold))
                }.foregroundStyle(active ? navy : Color.white)
                 .offset(x:119*sin(angle),y:-119*cos(angle))
            }
            Circle().stroke(.white.opacity(0.22)).frame(width:125,height:125)
            VStack(spacing:5) {
                Text(state.index < 0 ? "Orbit" : names[state.actions[state.index]]).font(.system(size:19,weight:.bold)).foregroundStyle(lime)
                Text(state.index < 0 ? "⌥  ⌘" : "Отпустите").font(.caption).foregroundStyle(.white)
            }
        }.frame(width:360,height:360).animation(.easeOut(duration:0.09),value:state.index)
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
class App:NSObject,NSApplicationDelegate {
    let item=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
    let state=Selection()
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
        for (i,title) in ["Фото или PDF в PNG","Фото или PDF в JPEG","Фото в TIFF","Фото или Word в PDF","Все результаты","Снимок экрана","Снимок области","PDF в Word","Фото в один PDF","Распознать в Word","PDF в Word · копия страниц","PDF в Word · сплошной текст"].enumerated(){
            if i==4 || i==5 || i==7 {menu.addItem(.separator())}
            let row=menu.addItem(withTitle:title,action:#selector(pick),keyEquivalent:"")
            row.target=self
            row.tag=i
            row.image=NSImage(systemSymbolName:icons[i],accessibilityDescription:nil)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle:"Разрешения…",action:#selector(permissions),keyEquivalent:"").target=self
        menu.addItem(withTitle:"Завершить Orbit",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        item.menu=menu
        poll(0.13)
        let first = !UserDefaults.standard.bool(forKey:"permissionSetupCompleted")
        if first {
            UserDefaults.standard.set(true,forKey:"permissionSetupCompleted")
            if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
        }
        checkPermissions(request:first)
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
            }
        }
    }
    @objc func permissions(){
        let a=NSAlert()
        a.messageText="Разрешения Orbit"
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
            if finderOK && NSWorkspace.shared.frontmostApplication?.bundleIdentifier=="com.apple.finder" {
                cached=selection()
            } else {cached=nil}
            let files=cached ?? []
            let types=Set(files.map(kind))
            if types==["pdf"] {state.actions=[7,10,11,0,1,9,4,5,6]}
            else if types==["word"] {state.actions=[3,4,5,6]}
            else if types==["image"] {state.actions=[0,1,2,3]+(files.count>1 ? [8] : [])+[9,4,5,6]}
            else {state.actions=[0,1,2,3,7,8,9,4,5,6]}
            guard NSEvent.modifierFlags.contains([.command,.option]) else {since=nil;cached=nil;poll(0.13);return}
            visible=true
            poll(0.02)
            let f=screen.visibleFrame
            initial=p
            ring.setFrameOrigin(NSPoint(x:min(max(p.x-180,f.minX),f.maxX-360),y:min(max(p.y-180,f.minY),f.maxY-360)))
            state.index = -1
            ring.orderFrontRegardless()
            return
        }
        if hypot(p.x-initial.x,p.y-initial.y)<10 {state.index = -1;return}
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
                active.append(url)
                continue
            }
            if files.filter({$0.deletingLastPathComponent()==dir}).allSatisfy({FileManager.default.isReadableFile(atPath:$0.path)}) {continue}
            let panel=NSOpenPanel()
            panel.canChooseDirectories=true
            panel.canChooseFiles=false
            panel.directoryURL=dir
            panel.message="Разрешите Orbit читать исходные файлы в папке «"+dir.lastPathComponent+"» для быстрой конвертации. Доступ сохранится на этом Mac."
            panel.prompt="Разрешить"
            NSApp.activate()
            if panel.runModal() == .OK,let url=panel.url,url.standardizedFileURL.path==dir.standardizedFileURL.path {
                saved[key]=try? url.bookmarkData(options:[.withSecurityScope,.securityScopeAllowOnlyReadAccess],includingResourceValuesForKeys:nil,relativeTo:nil)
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
        case "word":return i==3
        case "pdf":return [0,1,7,9,10,11].contains(i)
        case "image":return [0,1,2,3,8,9].contains(i)
        default:return false
        }
    }
    func run(_ i:Int){
        guard !busy else {return}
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
                let wordTypes=["doc","docx"].compactMap{UTType(filenameExtension:$0)}
                picker.allowedContentTypes = [7,10,11].contains(i) ? [.pdf] : (i==3 ? [.image]+wordTypes : ([0,1,9].contains(i) ? [.image,.pdf] : [.image]))
                picker.allowsMultipleSelection=true
                picker.prompt="В "+names[i]
                picker.message="Копии сохранятся в «Orbit — результаты» по типам файлов."
                guard picker.runModal() == .OK else {busy=false;return}
                files=picker.urls
            }
            let grants = quick ? access(files) : []
            item.button?.title=" …"
            DispatchQueue.global(qos:.userInitiated).async {
                let results:[URL]
                if i==8 { results=[try? makePDF(files,word:false)].compactMap{$0} }
                else {results=files.compactMap { url in autoreleasepool {try? processFile(url,i)} }}
                let total=i==8 ? 1 : files.count
                DispatchQueue.main.async {
                    self.busy=false
                    grants.forEach { $0.stopAccessingSecurityScopedResource() }
                    if quick {
                        self.status(results.count == total ? "✓ "+names[i]+" × "+String(results.count) : "Готово "+String(results.count)+"/"+String(total))
                        return
                    }
                    self.item.button?.title=""
                    if !results.isEmpty {NSWorkspace.shared.activateFileViewerSelecting(results)}
                    if results.count<total {self.alert("Не удалось обработать файлов: \(total-results.count). Проверьте формат, наличие текста, доступ к папке и свободное место.")}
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
    func capture(_ filter:SCContentFilter){
        guard let rect=pendingRect else {return}
        pendingRect=nil
        let config=SCStreamConfiguration()
        config.sourceRect=rect
        config.width=max(1,Int((rect.width*pendingScale).rounded()))
        config.height=max(1,Int((rect.height*pendingScale).rounded()))
        config.showsCursor=false
        config.capturesAudio=false
        SCScreenshotManager.captureImage(contentFilter:filter,configuration:config){ img,err in
                DispatchQueue.main.async {self.finishPicker()}
                guard let img else {
                    DispatchQueue.main.async {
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
                                let result=Result {try writeCopy(png,"Снимок","png",screenshot:true)}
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
            self.capture(filter)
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
