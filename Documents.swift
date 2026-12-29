import Cocoa
import PDFKit
import Vision
import UniformTypeIdentifiers
import ImageIO

let officeExtensions=["doc","docx","xls","xlsx"]
func kind(_ u:URL)->String {
    let ext=u.pathExtension.lowercased()
    if ext=="pdf" {return "pdf"}
    if officeExtensions.contains(ext) {return "office"}
    return UTType(filenameExtension:ext)?.conforms(to:.image)==true ? "image" : ""
}
func photo(_ u:URL)throws->CGImage {
    guard let src=CGImageSourceCreateWithURL(u as CFURL,nil),CGImageSourceGetCount(src)==1,
          let img=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary) else {throw CocoaError(.fileReadCorruptFile)}
    return img
}
func render(_ page:PDFPage)throws->CGImage {
    let b=page.bounds(for:.cropBox)
    guard b.width>0,b.height>0 else {throw CocoaError(.fileReadCorruptFile)}
    let scale=min(2.5,4096/max(b.width,b.height))
    let size=NSSize(width:b.width*scale,height:b.height*scale)
    guard let image=page.thumbnail(of:size,for:.cropBox).cgImage(forProposedRect:nil,context:nil,hints:nil) else {throw CocoaError(.fileReadCorruptFile)}
    return image
}
func exportWord(_ text:String,_ u:URL)throws->URL {
    guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {throw CocoaError(.fileReadCorruptFile)}
    let a=NSAttributedString(string:text,attributes:[.font:NSFont.systemFont(ofSize:12)])
    let data=try a.data(from:NSRange(location:0,length:a.length),documentAttributes:[.documentType:NSAttributedString.DocumentType.officeOpenXML])
    return try writeCopy(data,u.deletingPathExtension().lastPathComponent,"docx",beside:u)
}
func mergePhotos(_ files:[URL])throws->URL {
    let first=files[0]
    let data=NSMutableData()
    var box=CGRect(x:0,y:0,width:595,height:842)
    guard let sink=CGDataConsumer(data:data),let pdf=CGContext(consumer:sink,mediaBox:&box,nil) else {throw CocoaError(.fileWriteUnknown)}
    for u in files {
        try autoreleasepool {
            let image=try photo(u)
            var rect=CGRect(x:0,y:0,width:image.width,height:image.height)
            let media=Data(bytes:&rect,count:MemoryLayout<CGRect>.size)
            pdf.beginPDFPage([kCGPDFContextMediaBox:media] as CFDictionary)
            pdf.draw(image,in:rect)
            pdf.endPDFPage()
        }
    }
    pdf.closePDF()
    return try writeCopy(data as Data,first.deletingPathExtension().lastPathComponent,"pdf",beside:first)
}
func processFile(_ u:URL,_ action:Int,into outputs:inout [URL])throws {
    switch kind(u) {
    case "office":
        let pdf=try officeData(u)
        outputs.append(try writeCopy(pdf,u.deletingPathExtension().lastPathComponent,"pdf",beside:u))
    case "pdf":
        guard let doc=PDFDocument(url:u), !doc.isLocked,doc.pageCount>0,doc.allowsCopying else {throw CocoaError(.fileReadNoPermission)}
        if action==11 {
            var paragraphs=[String]()
            for n in 0..<doc.pageCount {
                try autoreleasepool {
                    guard let page=doc.page(at:n) else {throw CocoaError(.fileReadCorruptFile)}
                    var text=page.string?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
                    if text.isEmpty {text=try recognize(render(page))}
                    paragraphs.append(text)
                }
            }
            outputs.append(try exportWord(paragraphs.joined(separator:"\n\n"),u));return
        }
        if [7,9,10].contains(action) {outputs.append(try layoutWord(doc,u,exact:action==10,forceOCR:action==9));return}
        for n in 0..<doc.pageCount {
            try autoreleasepool {
                guard let page=doc.page(at:n) else {throw CocoaError(.fileReadCorruptFile)}
                let suffix=doc.pageCount>1 ? String(format:" - %03d",n+1) : ""
                let out=try save(render(page),action,u.deletingPathExtension().lastPathComponent+suffix,beside:u)
                outputs.append(out)
            }
        }
    default:
        if action==9 {outputs.append(try exportWord(recognize(photo(u)),u));return}
        outputs.append(try save(photo(u),action,u.deletingPathExtension().lastPathComponent,beside:u))
    }
}
