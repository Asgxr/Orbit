import Cocoa
import PDFKit
import Vision
import UniformTypeIdentifiers
import ImageIO

func kind(_ u:URL)->String {
    let ext=u.pathExtension.lowercased()
    if ext=="pdf" {return "pdf"}
    if ["doc","docx"].contains(ext) {return "word"}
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
    return try writeCopy(data,u.deletingPathExtension().lastPathComponent,"docx")
}
func makePDF(_ files:[URL],word:Bool)throws->URL {
    let first=files[0]
    let data=NSMutableData()
    var box=CGRect(x:0,y:0,width:595,height:842)
    guard let sink=CGDataConsumer(data:data),let pdf=CGContext(consumer:sink,mediaBox:&box,nil) else {throw CocoaError(.fileWriteUnknown)}
    if word {
        let type:NSAttributedString.DocumentType=first.pathExtension.lowercased()=="doc" ? .docFormat : .officeOpenXML
        let text=try NSAttributedString(data:Data(contentsOf:first),options:[.documentType:type],documentAttributes:nil)
        guard text.length>0 else {throw CocoaError(.fileReadCorruptFile)}
        let storage=NSTextStorage(attributedString:text)
        let layout=NSLayoutManager()
        storage.addLayoutManager(layout)
        let count=layout.numberOfGlyphs
        var position=0
        while position<count {
            let frame=NSTextContainer(size:box.insetBy(dx:48,dy:48).size)
            layout.addTextContainer(frame)
            let range=layout.glyphRange(for:frame)
            guard NSMaxRange(range)>position else {throw CocoaError(.fileReadCorruptFile)}
            position=NSMaxRange(range)
            pdf.beginPDFPage(nil)
            pdf.saveGState()
            pdf.translateBy(x:0,y:box.height)
            pdf.scaleBy(x:1,y:-1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current=NSGraphicsContext(cgContext:pdf,flipped:true)
            let origin=NSPoint(x:48,y:48)
            layout.drawBackground(forGlyphRange:range,at:origin)
            layout.drawGlyphs(forGlyphRange:range,at:origin)
            NSGraphicsContext.restoreGraphicsState()
            pdf.restoreGState()
            pdf.endPDFPage()
        }
    } else {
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
    }
    pdf.closePDF()
    return try writeCopy(data as Data,first.deletingPathExtension().lastPathComponent,"pdf")
}
func processFile(_ u:URL,_ action:Int)throws->URL {
    switch kind(u) {
    case "word": return try makePDF([u],word:true)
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
            return try exportWord(paragraphs.joined(separator:"\n\n"),u)
        }
        if [7,9,10].contains(action) {return try layoutWord(doc,u,exact:action==10,forceOCR:action==9)}
        var first:URL?
        for n in 0..<doc.pageCount {
            try autoreleasepool {
                guard let page=doc.page(at:n) else {throw CocoaError(.fileReadCorruptFile)}
                let suffix=doc.pageCount>1 ? String(format:" - %03d",n+1) : ""
                let out=try save(render(page),action,u.deletingPathExtension().lastPathComponent+suffix)
                if first==nil {first=out}
            }
        }
        guard let result=first else {throw CocoaError(.fileReadCorruptFile)}
        return result
    default:
        if action==9 {return try exportWord(recognize(photo(u)),u)}
        return try save(photo(u),action,u.deletingPathExtension().lastPathComponent)
    }
}
