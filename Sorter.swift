import os
import Cocoa
import Darwin

struct SortMove:Codable {
    let source:String
    let category:String
    let destination:String
    let inode:UInt64
    let device:Int32
    let seconds:Int
    let nanos:Int
    func matches(_ info:stat)->Bool {
        info.st_ino==inode && info.st_dev==device && info.st_mtimespec.tv_sec==seconds && info.st_mtimespec.tv_nsec==nanos
    }
}

struct FolderSort {
    static let groups:[String:String] = {
        var table=[String:String]()
        for (dir,extensions) in [
            ("Документы","doc docx odt rtf txt pdf xls xlsx ods csv ppt pptx odp pages numbers key"),
            ("Фото","png jpg jpeg heic heif gif webp bmp tiff tif avif svg"),
            ("Установщики","dmg pkg mpkg exe msi"),
            ("Архивы","zip 7z rar tar tgz gz bz2 xz"),
            ("Видео","mp4 mov m4v mkv avi webm"),
            ("Аудио","mp3 aac m4a wav flac ogg aiff")
        ] {for ext in extensions.split(separator:" ") {table[String(ext)]=dir}}
        return table
    }()
    static let categories=Set(groups.values).union(["Прочее"])
    static let partial:Set<String>=["crdownload","download","part","partial","tmp","temp","filepart","opdownload","icloud","aria2","swp","app","webloc","inetloc","url","lnk","alias"]
    let root:URL
    let downloads:Bool
    init(root:URL,downloads:Bool=false){self.root=root;self.downloads=downloads}
    private func category(_ group:String)->String {downloads && group=="Фото" ? "Изображения":group}
    private func baseDirectory(_ dir:Int32,create:Bool)->Int32 {
        downloads ? dup(dir) : subfolder(dir,"Файлы",create:create)
    }
    func prepare() throws {
        let dir=open(root.path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
        guard dir>=0 else {throw CocoaError(.fileReadNoPermission)}
        defer {close(dir)}
        let base=baseDirectory(dir,create:true)
        guard base>=0 else {throw CocoaError(.fileWriteNoPermission)}
        defer {close(base)}
        for category in Self.categories.map(category) {
            let child=subfolder(base,category,create:true)
            guard child>=0 else {throw CocoaError(.fileWriteNoPermission)}
            close(child)
        }
    }
    private func info(_ dir:Int32,_ name:String)->stat? {
        var value=stat()
        guard fstatat(dir,name,&value,AT_SYMLINK_NOFOLLOW)==0,
              value.st_mode & S_IFMT == S_IFREG,value.st_nlink==1 else {return nil}
        return value
    }
    private func subfolder(_ parent:Int32,_ name:String,create:Bool)->Int32 {
        if create && mkdirat(parent,name,0o700) != 0 && errno != EEXIST {return -1}
        return openat(parent,name,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
    }
    func sort(now:Date=Date(),preview:Bool=false,immediate:Bool=false)throws->(moves:[SortMove],errors:Int) {
        let dir=open(root.path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
        guard dir>=0 else {throw CocoaError(.fileReadNoPermission)}
        defer {close(dir)}
        let base=preview ? -1 : baseDirectory(dir,create:true)
        guard preview || base>=0 else {throw CocoaError(.fileWriteNoPermission)}
        defer {if base>=0 {close(base)}}
        let keys:[URLResourceKey]=[.isAliasFileKey,.isHiddenKey,.isUbiquitousItemKey]
        let keySet=Set(keys)
        let urls=try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:keys,options:.skipsHiddenFiles)
        var moves=[SortMove](),errors=0
        for url in urls {
            let name=url.lastPathComponent, ext=url.pathExtension
            let group=category(Self.groups[ext.lowercased()] ?? "Прочее")
            guard !Self.partial.contains(ext.lowercased()),!name.hasPrefix("~"),!name.hasSuffix("~"),
                  !name.localizedCaseInsensitiveContains(".part."),!name.hasPrefix("Unconfirmed "),
                  !name.hasPrefix("."),let before=info(dir,name),
                  before.st_mode & 0o111 == 0,immediate || now.timeIntervalSince1970-Double(max(before.st_mtimespec.tv_sec,before.st_ctimespec.tv_sec))>=300,
                  let values=try? url.resourceValues(forKeys:keySet),
                  values.isAliasFile != true,values.isHidden != true,values.isUbiquitousItem != true else {continue}
            let target=preview ? -1 : subfolder(base,group,create:true)
            guard preview || target>=0 else {errors+=1;continue}
            defer {if target>=0 {close(target)}}
            let stem=url.deletingPathExtension().lastPathComponent
            var moved=false
            for n in 1...10000 {
                let output=n==1 ? name : stem+" ("+String(n)+")"+(ext.isEmpty ? "" : "."+ext)
                let move=SortMove(source:name,category:group,destination:output,inode:before.st_ino,device:before.st_dev,seconds:before.st_mtimespec.tv_sec,nanos:before.st_mtimespec.tv_nsec)
                guard let current=info(dir,name),move.matches(current) else {break}
                if preview || renameatx_np(dir,name,target,output,UInt32(RENAME_EXCL))==0 {
                    moves.append(move);moved=true;break
                }
                if errno != EEXIST {break}
            }
            if !moved {errors+=1}
        }
        return (moves,errors)
    }
    func undo(_ moves:[SortMove])throws->[SortMove] {
        let dir=open(root.path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
        guard dir>=0 else {throw CocoaError(.fileReadNoPermission)}
        defer {close(dir)}
        let base=baseDirectory(dir,create:false)
        guard base>=0 else {throw CocoaError(.fileReadNoPermission)}
        defer {close(base)}
        return moves.filter { move in
            guard Self.categories.map(category).contains(move.category),
                  [move.source,move.destination].allSatisfy({!$0.isEmpty && !$0.contains("/") && !$0.hasPrefix(".")}) else {return true}
            let target=subfolder(base,move.category,create:false)
            guard target>=0 else {return true}
            defer {close(target)}
            guard let current=info(target,move.destination),move.matches(current) else {return true}
            return renameatx_np(target,move.destination,dir,move.source,UInt32(RENAME_EXCL)) != 0
        }
    }
}

final class DesktopSorter:NSObject {
    static let interval:TimeInterval=3*60*60
    private let defaults=UserDefaults.standard
    private var timer:Timer?
    private var running=false
    private var authorized=false
    private let downloads:Bool
    private let root:URL
    private var label:String {downloads ? "Загрузки":"Рабочий стол"}
    private var engine:FolderSort {FolderSort(root:root,downloads:downloads)}
    init(downloads:Bool=false){
        self.downloads=downloads
        root=URL(fileURLWithPath:String(cString:getpwuid(getuid()).pointee.pw_dir),isDirectory:true)
            .appendingPathComponent(downloads ? "Downloads":"Desktop",isDirectory:true)
        super.init()
    }
    private func key(_ name:String)->String { downloads ? "downloads."+name:name }
    private let menu=NSMenu()
    private let toggle=NSMenuItem(title:"Автоматически каждые 3 часа",action:#selector(change),keyEquivalent:"")
    private let status=NSMenuItem()
    private let last=NSMenuItem()
    private let undo=NSMenuItem(title:"Отменить последнюю сортировку",action:#selector(restore),keyEquivalent:"")
    private var enabled:Bool {defaults.object(forKey:key("sortEnabled")) as? Bool ?? true}
    private var next:Date {defaults.object(forKey:key("sortNext")) as? Date ?? Date().addingTimeInterval(Self.interval)}
    private lazy var hasHistory = !history.isEmpty
    private var history:[SortMove] {
        get {guard let data=defaults.data(forKey:key("sortHistory")) else {return []};return (try? JSONDecoder().decode([SortMove].self,from:data)) ?? []}
        set {hasHistory = !newValue.isEmpty;defaults.set(try? JSONEncoder().encode(newValue),forKey:key("sortHistory"))}
    }
    private var allowed=true
    private weak var parentRow:NSMenuItem?
    func setAllowed(_ value:Bool){
        allowed=value
        parentRow?.isHidden = !value
        if value && !authorized {authorized=resolve()}
        if value && !authorized && enabled {choose()}
        schedule()
    }
    func install(_ parent:NSMenu,allowed:Bool=true) {
        self.allowed=allowed
        let row=parent.addItem(withTitle:downloads ? "Порядок в загрузках":"Порядок на рабочем столе",action:nil,keyEquivalent:"")
        row.image=NSImage(systemSymbolName:"folder.badge.gearshape",accessibilityDescription:nil)
        parentRow=row
        row.isHidden = !allowed
        row.submenu=menu
        menu.autoenablesItems=false
        for item in [status,last] {item.isEnabled=false;menu.addItem(item)}
        menu.addItem(.separator())
        menu.addItem(toggle)
        menu.addItem(withTitle:"Разобрать сейчас",action:#selector(manual),keyEquivalent:"")
        menu.addItem(undo)
        menu.addItem(withTitle:downloads ? "Открыть «Загрузки»":"Открыть «Файлы»",action:#selector(reveal),keyEquivalent:"")
        menu.addItem(withTitle:"Разрешить доступ к папке…",action:#selector(choose),keyEquivalent:"")
        for item in menu.items where item.action != nil {item.target=self}
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(wake),name:NSWorkspace.didWakeNotification,object:nil)
        if defaults.object(forKey:key("sortNext"))==nil {
            if downloads,let date=defaults.object(forKey:"sortNext") as? Date,date>Date() {
                defaults.set(date,forKey:key("sortNext"))
            } else {resetDate()}
        }
        guard allowed else {return}
        authorized=resolve()
        if authorized && enabled {prepare()}
        schedule()
        if enabled && !authorized && !defaults.bool(forKey:key("sortAsked")) {
            defaults.set(true,forKey:key("sortAsked"))
            DispatchQueue.main.asyncAfter(deadline:.now()+2){self.choose()}
        }
    }
    private func resolve()->Bool {
        if downloads && FileManager.default.isReadableFile(atPath:root.path) && FileManager.default.isWritableFile(atPath:root.path) {return true}
        let saved=defaults.dictionary(forKey:"writableFolders") as? [String:Data]
        guard let data=defaults.data(forKey:key("sortBookmark")) ?? saved?[root.path] else {return false}
        var stale=false
        guard let url=try? URL(resolvingBookmarkData:data,options:[.withSecurityScope,.withoutUI,.withoutMounting],relativeTo:nil,bookmarkDataIsStale:&stale),
              url.standardizedFileURL.path==root.path,url.startAccessingSecurityScopedResource() else {return false}
        guard FileManager.default.isWritableFile(atPath:root.path) else {url.stopAccessingSecurityScopedResource();return false}
        accessURL=url
        if stale {saveAccess(url)}
        return true
    }
    private var accessURL:URL?
    private func saveAccess(_ url:URL) {
        if let data=try? url.bookmarkData(options:.withSecurityScope,includingResourceValuesForKeys:nil,relativeTo:nil) {
            defaults.set(data,forKey:key("sortBookmark"))
        }
    }
    private func prepare() {
        do {try engine.prepare()}
        catch {defaults.set("Не удалось создать папки категорий",forKey:key("sortReport"))}
    }
    @objc private func choose(){
        guard allowed,!running else {return}
        let p=NSOpenPanel()
        p.canChooseFiles=false;p.canChooseDirectories=true;p.allowsMultipleSelection=false
        p.directoryURL=root
        p.message="Выберите «"+label+"». Orbit каждые 3 часа будет раскладывать файлы по категориям. Вложенные папки останутся без изменений."
        p.prompt="Разрешить сортировку"
        NSApp.activate()
        guard p.runModal() == .OK,let url=p.url else {schedule();return}
        guard url.standardizedFileURL.path==root.path else {message("Выберите именно «"+label+"», а не вложенную папку.");return}
        saveAccess(url)
        accessURL?.stopAccessingSecurityScopedResource()
        accessURL=nil
        authorized=resolve()
        if authorized {prepare()} else {message("Не удалось получить доступ к папке.")}
        schedule()
    }
    private func message(_ text:String){
        let a=NSAlert();a.messageText="Orbit · "+label;a.informativeText=text
        NSApp.activate();a.runModal()
    }
    private func resetDate(){defaults.set(Date().addingTimeInterval(Self.interval),forKey:key("sortNext"))}
    private func schedule(){
        timer?.invalidate()
        guard allowed else {return}
        toggle.state=enabled ? .on:.off
        undo.isEnabled = !running && hasHistory
        last.title=defaults.string(forKey:key("sortReport")) ?? "Проверок пока не было"
        if running {status.title="Сортировка…";return}
        guard enabled else {status.title="На паузе";return}
        guard authorized else {status.title="Нужен доступ к папке";Logger(subsystem:"local.asger.Orbit",category:self.downloads ? "DownloadSort":"DesktopSort").notice("Waiting for folder access");return}
        status.title="Проверка: "+DateFormatter.localizedString(from:next,dateStyle:.short,timeStyle:.short)
        Logger(subsystem:"local.asger.Orbit",category:self.downloads ? "DownloadSort":"DesktopSort").notice("Enabled, access granted. Next check in \(Int(self.next.timeIntervalSinceNow),privacy:.public) seconds")
        let t=Timer(fire:next,interval:0,repeats:false){[weak self] _ in self?.wake()}
        timer=t;RunLoop.main.add(t,forMode:.common)
    }
    @objc private func wake(){
        guard allowed,enabled,authorized,!running else {return}
        if next<=Date() {run(false)} else {schedule()}
    }
    @objc private func change(){
        if running {return}
        defaults.set(!enabled,forKey:key("sortEnabled"))
        if enabled {resetDate();if !authorized {choose()}}
        schedule()
    }
    @objc private func manual(){run(false,interactive:true)}
    @objc private func restore(){run(true,interactive:true)}
    @objc private func reveal(){
        if !authorized {choose()}
        if authorized {prepare();NSWorkspace.shared.open(downloads ? root : root.appendingPathComponent("Файлы"))}
    }
    func sortNow(_ done:@escaping (Int,Int)->Void){
        guard allowed,authorized,!running else {done(0,1);return}
        run(false,completion:done)
    }
    private func run(_ reversing:Bool,interactive:Bool=false,completion:((Int,Int)->Void)?=nil){
        guard allowed,!running else {return}
        if !authorized && interactive {choose()}
        guard authorized else {return}
        running=true;schedule()
        let engine=self.engine,old=reversing ? history : []
        DispatchQueue.global(qos:completion == nil ? .utility : .userInitiated).async {
            let result=Result { ()throws->([SortMove],String,Int) in
                if reversing {
                    let pending=try engine.undo(old)
                    return (pending,"Возвращено: "+String(old.count-pending.count)+" · пропущено: "+String(pending.count),0)
                }
                let batch=try engine.sort(immediate:completion != nil)
                return (batch.moves,"Перемещено: "+String(batch.moves.count)+" · ошибок: "+String(batch.errors),batch.errors)
            }
            DispatchQueue.main.async {
                let report:String
                var count=0, failures=1
                switch result {
                case let .success((records,text,errors)):
                    if reversing || !records.isEmpty {self.history=records}
                    count=records.count;failures=errors;report=text
                case let .failure(error):report="Ошибка: "+error.localizedDescription
                }
                self.defaults.set(report,forKey:self.key("sortReport"))
                self.running=false
                if completion == nil {self.resetDate()}
                self.schedule()
                completion?(count,failures)
                if interactive {self.message(report)}
            }
        }
    }
}
