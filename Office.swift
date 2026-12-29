import Foundation
import PDFKit

enum OfficeError:LocalizedError {
    case unavailable, failed, timeout
    var errorDescription:String? {
        switch self {
        case .unavailable:return "Не найден локальный модуль LibreOffice."
        case .failed:return "Не удалось создать PDF. Проверьте формат и защиту исходного документа."
        case .timeout:return "Превышено время ожидания экспорта PDF."
        }
    }
}

func officeData(_ input:URL)throws->Data {
    let fm=FileManager.default
    let binary=Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Office.app/Contents/MacOS/soffice")
    guard fm.isExecutableFile(atPath:binary.path) else {throw OfficeError.unavailable}
    let temp=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
    let profile=temp.appendingPathComponent("profile",isDirectory:true)
    let user=profile.appendingPathComponent("user",isDirectory:true)
    try fm.createDirectory(at:user,withIntermediateDirectories:true)
    defer {try? fm.removeItem(at:temp)}
    let settings = """
    <oor:items xmlns:oor="http://openoffice.org/2001/registry">
    <item oor:path="/org.openoffice.Office.Common/Security/Scripting"><prop oor:name="MacroSecurityLevel" oor:op="fuse"><value>3</value></prop></item>
    <item oor:path="/org.openoffice.Office.Calc/Content/Update"><prop oor:name="Link" oor:op="fuse"><value>2</value></prop></item>
    </oor:items>
    """
    try settings.write(to:user.appendingPathComponent("registrymodifications.xcu"),atomically:true,encoding:.utf8)
    let file=temp.appendingPathComponent("source."+input.pathExtension.lowercased())
    try Data(contentsOf:input,options:.mappedIfSafe).write(to:file)
    let process=Process()
    process.executableURL=binary
    process.currentDirectoryURL=temp
    process.arguments=["-env:UserInstallation="+profile.absoluteString,"--headless","--nologo","--nodefault","--norestore","--nofirststartwizard","--convert-to","pdf","--outdir",temp.path,file.path]
    let done=DispatchSemaphore(value:0)
    process.terminationHandler={_ in done.signal()}
    try process.run()
    if done.wait(timeout:.now()+120) == .timedOut {
        process.terminate()
        throw OfficeError.timeout
    }
    guard process.terminationStatus==0,
          let data=try? Data(contentsOf:temp.appendingPathComponent("source.pdf")),
          let doc=PDFDocument(data:data),doc.pageCount>0 else {throw OfficeError.failed}
    return data
}
