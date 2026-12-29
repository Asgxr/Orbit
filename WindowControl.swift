import os
import Cocoa
import Carbon.HIToolbox

final class DesktopKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var lastPress = -1.0
    var action: (() -> Void)?
    func register() -> Bool {
        var events = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                      EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        let target = GetApplicationEventTarget()
        let status = InstallEventHandler(target, { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                  key.signature == 0x4F524254, key.id == 1 else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<DesktopKey>.fromOpaque(context).takeUnretainedValue()
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            let now=ProcessInfo.processInfo.systemUptime
            if !pressed { owner.lastPress = -1 }
            else {
                let elapsed=now-owner.lastPress
                owner.lastPress=now
                if elapsed>0.28 { DispatchQueue.main.async { owner.action?() } }
            }
            return noErr
        }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return false }
        let key = EventHotKeyID(signature: 0x4F524254, id: 1)
        return RegisterEventHotKey(UInt32(kVK_ANSI_D), UInt32(controlKey | optionKey), key, target, 0, &ref) == noErr
    }
    deinit {unregister()}
    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
        ref=nil;handler=nil;lastPress = -1
    }
}

final class WindowToggle {
    var previousApp: NSRunningApplication?
    private var saved=[AXUIElement]()
    private var fallback=false
    private func attr(_ window:AXUIElement,_ key:String)->AnyObject? {
        var value:CFTypeRef?
        guard AXUIElementCopyAttributeValue(window,key as CFString,&value) == .success else {return nil}
        return value
    }
    private func set(_ window:AXUIElement,_ value:Bool)->Bool {
        AXUIElementSetAttributeValue(window,kAXMinimizedAttribute as CFString,value ? kCFBooleanTrue:kCFBooleanFalse) == .success
    }
    var restoring:Bool { !saved.isEmpty || fallback }
    func toggle() throws -> Int {
        if !saved.isEmpty {
            var done=0
            saved=saved.filter { w in
                guard attr(w,kAXMinimizedAttribute) as? Bool == true else {return false}
                if set(w,false) {done+=1;return false}
                return true
            }
            return done
        }
        if !fallback {
            let pids=NSWorkspace.shared.runningApplications.filter {
                $0.activationPolicy == .regular && !$0.isHidden && !$0.isTerminated
            }.map(\.processIdentifier)
            var found=false
            for pid in pids {
                let app=AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app,0.5)
                guard let windows=attr(app,kAXWindowsAttribute) as? [AXUIElement],!windows.isEmpty else {continue}
                found=true
                for win in windows.reversed() {
                    guard attr(win,kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
                          attr(win,"AXFullScreen") as? Bool != true,
                          attr(win,kAXMinimizedAttribute) as? Bool == false else {continue}
                    if set(win,true) {saved.append(win)}
                }
            }
            if found {return saved.count}
        }
        var error:NSDictionary?
        guard let result=script?.executeAndReturnError(&error),error==nil else {
            throw NSError(domain:"Orbit.Windows",code:(error?["NSAppleScriptErrorNumber"] as? NSNumber)?.intValue ?? 0,userInfo:[NSLocalizedDescriptionKey:error?["NSAppleScriptErrorMessage"] as? String ?? "Проверьте доступ к управлению окнами."])
        }
        fallback=result.atIndex(3)?.booleanValue ?? false
        return Int(result.atIndex(1)?.int32Value ?? 0)
    }
    private lazy var script=NSAppleScript(source: """
        property savedWindows : {}
        on run
            set restoring to (count of savedWindows) > 0
            set countDone to 0
            set blocked to 0
            with timeout of 8 seconds
                tell application "System Events"
                    set apps to every application process whose background only is false and visible is true
                    repeat with proc in apps
                        try
                            set procID to unix id of proc
                            set winList to windows of proc
                            repeat with win in reverse of winList
                                try
                                    -- Dock can expose minimized standard windows as AXDialog.
                                    if restoring or subrole of win is "AXStandardWindow" then
                                        set orbitFullScreen to false
                                        try
                                            set orbitFullScreen to value of attribute "AXFullScreen" of win
                                        end try
                                        if orbitFullScreen is not true and (value of attribute "AXMinimized" of win) is restoring then
                                            set labelText to name of win
                                            set windowKey to {procID, labelText}
                                            if not restoring or savedWindows contains {windowKey} then
                                                set value of attribute "AXMinimized" of win to (not restoring)
                                                if not restoring then set end of savedWindows to windowKey
                                                set countDone to countDone + 1
                                            end if
                                        end if
                                    end if
                                on error msg number code
                                    if code is -25211 or code is -1743 then error msg number code
                                    set blocked to blocked + 1
                                end try
                            end repeat
                        on error msg number code
                            if code is -25211 or code is -1743 then error msg number code
                            set blocked to blocked + 1
                        end try
                    end repeat
                end tell
            end timeout
            if restoring then set savedWindows to {}
            return {countDone, blocked, (count of savedWindows) > 0, restoring}
        end run
        """)
}
extension App {
    func minimizeWindows() {
        guard !busy,!visible,region?.isVisible != true else {return}
        busy=true
        defer { busy=false }
        let restored=windowToggle.restoring
        if !restored {windowToggle.previousApp=NSWorkspace.shared.frontmostApplication}
        do {
            let done=try windowToggle.toggle()
            state.restoring=windowToggle.restoring
            if let row=item.menu?.item(withTag:12) {
                row.title=(state.restoring ? "Вернуть окна":"Свернуть все окна")+(shortcutReady ? "    ⌃⌥D":"")
                row.image=NSImage(systemSymbolName:state.restoring ? "arrow.up.left.and.arrow.down.right":icons[12],accessibilityDescription:nil)
            }
            if restored && !state.restoring {
                if done>0,let previous=windowToggle.previousApp,!previous.isTerminated,!previous.isHidden { previous.activate() }
                windowToggle.previousApp=nil
            }
            Logger(subsystem:"local.asger.Orbit",category:"WindowControl").notice("Restore: \(restored,privacy:.public) changed: \(done,privacy:.public)")
            status(done>0 ? (restored ? "Возвращено: ":"Свёрнуто: ")+String(done) : "Нет доступных окон")
        } catch {alert(error.localizedDescription)}
    }
    func checkWindowControl() {
        let first = !UserDefaults.standard.bool(forKey:"windowControlSetupV1")
        if first {UserDefaults.standard.set(true,forKey:"windowControlSetupV1")}
        let ax = AXIsProcessTrusted()
        if first && !ax {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt":true] as CFDictionary)
        }
        let probe = NSAppleScript(source: """
        tell application "System Events"
            set visibleApps to every application process whose background only is false and visible is true
            set orbitCount to 0
            repeat with proc in visibleApps
                set orbitCount to orbitCount + (count of windows of proc)
            end repeat
            return orbitCount
        end tell
        """)
        if !UserDefaults.standard.bool(forKey:"orbitWindowTest") {
            var failure: NSDictionary?
            let count=probe?.executeAndReturnError(&failure).int32Value ?? -1
            let code=(failure?["NSAppleScriptErrorNumber"] as? NSNumber)?.intValue ?? 0
            if code==0 {UserDefaults.standard.set(true,forKey:"orbitWindowTest")}
            Logger(subsystem:"local.asger.Orbit",category:"WindowControl").notice("Check windows: \(count,privacy:.public) code: \(code,privacy:.public)")
        }
    }
}
