import Cocoa
import PDFKit
import zlib

private func xml(_ s:String)->String {
    String(s.unicodeScalars.filter{$0.value>=32 || $0.value==9 || $0.value==10}).replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;").replacingOccurrences(of:"\"",with:"&quot;")
}
private extension Data {
    mutating func field(_ n:Int,_ count:Int=2){
        for i in 0..<count {append(UInt8(truncatingIfNeeded:n >> (8*i)))}
    }
}
// Store compressed PNG assets directly in a standard OPC ZIP package.
private struct Package {
    var bytes=Data(),directory=Data(),count=0
    mutating func add(_ path:String,_ data:Data)throws {
        guard bytes.count+data.count<2_000_000_000,count<65534 else {throw CocoaError(.fileWriteOutOfSpace)}
        let crc=data.withUnsafeBytes {Int(crc32(0,$0.bindMemory(to:UInt8.self).baseAddress,UInt32(data.count)))}
        var fields=Data()
        for value in [20,0,0,0,33] {fields.field(value)}
        for value in [crc,data.count,data.count] {fields.field(value,4)}
        fields.field(path.utf8.count);fields.field(0)
        directory.field(0x02014b50,4);directory.field(20);directory.append(fields)
        directory.append(Data(repeating:0,count:10));directory.field(bytes.count,4);directory.append(contentsOf:path.utf8)
        bytes.field(0x04034b50,4);bytes.append(fields);bytes.append(contentsOf:path.utf8);bytes.append(data)
        count+=1
    }
    mutating func finish()->Data {
        let start=bytes.count
        bytes.append(directory);bytes.field(0x06054b50,4);bytes.field(0,4)
        bytes.field(count);bytes.field(count);bytes.field(directory.count,4);bytes.field(start,4);bytes.field(0)
        return bytes
    }
}
private struct Line {
    var box:CGRect
    var runs:String
}
private func runText(_ text:String,_ size:CGFloat,_ font:NSFont?=nil,_ color:NSColor?=nil)->String {
    let name=xml(font?.familyName ?? "Arial")
    var props=""
    if let f=font {
        let traits=NSFontManager.shared.traits(of:f)
        if traits.contains(.boldFontMask) {props+="<w:b/>"}
        if traits.contains(.italicFontMask) {props+="<w:i/>"}
    }
    if let c=color?.usingColorSpace(.sRGB) {
        let rgb=String(format:"%02X%02X%02X",Int(c.redComponent*255),Int(c.greenComponent*255),Int(c.blueComponent*255))
        props += "<w:color w:val=\"\(rgb)\"/>"
    }
    return #"<w:r><w:rPr><w:rFonts w:ascii="\#(name)" w:hAnsi="\#(name)" w:cs="\#(name)"/>\#(props)<w:sz w:val="\#(Int(max(4,size*2).rounded()))"/><w:lang w:val="ru-RU"/></w:rPr><w:t xml:space="preserve">\#(xml(text))</w:t></w:r>"#
}
private func pdfLines(_ page:PDFPage,_ bounds:CGRect)->[Line] {
    guard let selection=page.selection(for:bounds) else {return []}
    return selection.selectionsByLine().compactMap { part in
        let r=part.bounds(for:page).intersection(bounds)
        guard !r.isEmpty,let a=part.attributedString,a.length>0,!a.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return nil}
        var runs=""
        a.enumerateAttributes(in:NSRange(location:0,length:a.length)){ attrs,range,_ in
            let f=attrs[.font] as? NSFont
            runs+=runText((a.string as NSString).substring(with:range),f?.pointSize ?? r.height*0.82,f,attrs[.foregroundColor] as? NSColor)
        }
        return Line(box:CGRect(x:r.minX-bounds.minX,y:bounds.maxY-r.maxY,width:r.width,height:r.height),runs:runs)
    }
}
private func backdrop(_ image:CGImage,_ size:CGSize,_ lines:[Line])throws->Data {
    let w=image.width,h=image.height
    guard let c=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:4*w,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue),let ptr=c.data?.assumingMemoryBound(to:UInt8.self) else {throw CocoaError(.fileWriteUnknown)}
    c.setFillColor(gray:1,alpha:1);c.fill(CGRect(x:0,y:0,width:w,height:h))
    c.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
    for line in lines {
        let r=line.box.applying(CGAffineTransform(scaleX:CGFloat(w)/size.width,y:CGFloat(h)/size.height)).integral.intersection(CGRect(x:0,y:0,width:w,height:h))
        guard !r.isEmpty else {continue}
        let left=Int(r.minX),right=Int(r.maxX)
        for y in Int(r.minY)..<Int(r.maxY) {
            let start=y*w*4
            let a=start+max(0,left-2)*4,b=start+min(w-1,right+1)*4
            let sample=Int(ptr[a])+Int(ptr[a+1])+Int(ptr[a+2]) > Int(ptr[b])+Int(ptr[b+1])+Int(ptr[b+2]) ? a:b
            for x in left..<right {
                let p=start+x*4
                ptr[p]=ptr[sample];ptr[p+1]=ptr[sample+1];ptr[p+2]=ptr[sample+2]
            }
        }
    }
    guard let cg=c.makeImage(),let png=NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]) else {throw CocoaError(.fileWriteUnknown)}
    return png
}
func layoutWord(_ doc:PDFDocument,_ url:URL,exact:Bool,forceOCR:Bool)throws->URL {
    var zip=Package()
    let rel="http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    let root=#"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">"#
    try zip.add("[Content_Types].xml",Data(#"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="png" ContentType="image/png"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>"#.utf8))
    try zip.add("_rels/.rels",Data((root + #"<Relationship Id="main" Type="\#(rel)/officeDocument" Target="word/document.xml"/></Relationships>"#).utf8))
    var refs=root
    var body=#"<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="\#(rel)" xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office"><w:body>"#
    var id=1024
    for n in 0..<doc.pageCount {
        try autoreleasepool {
            guard let page=doc.page(at:n) else {throw CocoaError(.fileReadCorruptFile)}
            let bounds=page.bounds(for:.cropBox)
            let rotated=page.rotation%180 != 0
            let size=rotated ? CGSize(width:bounds.height,height:bounds.width):bounds.size
            let image=try render(page)
            var lines=[Line]()
            if !exact {
                if !forceOCR && page.rotation==0 {lines=pdfLines(page,bounds)}
                if lines.isEmpty {
                    let scanned=try readScan(image)
                    lines=scanned.map { entry in
                        let r=entry.box.applying(CGAffineTransform(scaleX:size.width,y:size.height))
                        let measured=(entry.text as NSString).size(withAttributes:[.font:NSFont(name:"Arial",size:12) ?? NSFont.systemFont(ofSize:12)]).width
                        return Line(box:r,runs:runText(entry.text,min(r.height,12*r.width/max(1,measured))))
                    }
                }
            }
            let name="page\(n).png"
            try zip.add("word/media/"+name,try backdrop(image,size,lines))
            refs += #"<Relationship Id="p\#(n)" Type="\#(rel)/image" Target="media/\#(name)"/>"#
            let scale=min(1,1580/max(size.width,size.height))
            let width=size.width*scale,height=size.height*scale
            let pos="position:absolute;mso-position-horizontal-relative:page;mso-position-vertical-relative:page;"
            let sect=#"<w:sectPr><w:type w:val="nextPage"/><w:pgSz w:w="\#(Int(width*20))" w:h="\#(Int(height*20))" w:orient="\#(width>height ? "landscape":"portrait")"/><w:pgMar w:top="0" w:left="0" w:right="0" w:bottom="0" w:header="0" w:footer="0" w:gutter="0"/></w:sectPr>"#
            let last=n==doc.pageCount-1
            id+=1
            body += #"<w:p><w:pPr><w:spacing w:before="0" w:after="0" w:line="20" w:lineRule="exact"/>\#(last ? "" : sect)</w:pPr><w:r><w:pict><v:rect id="_x0000_s\#(id)" style="\#(pos)margin-left:0pt;margin-top:0pt;width:\#(width)pt;height:\#(height)pt;z-index:-251658240" stroked="f"><v:imagedata r:id="p\#(n)" o:title=""/></v:rect></w:pict></w:r>"#
            for line in lines {
                id+=1
                let r=line.box.applying(CGAffineTransform(scaleX:scale,y:scale))
                let style=pos+"margin-left:\(r.minX)pt;margin-top:\(r.minY)pt;width:\(min(width-r.minX,r.width*1.12+5))pt;height:\(r.height*1.35+2)pt;z-index:\(id)"
                body += #"<w:r><w:pict><v:rect id="_x0000_s\#(id)" style="\#(style)" stroked="f" filled="f"><v:textbox inset="0,0,0,0" style="mso-wrap-style:none"><w:txbxContent><w:p><w:pPr><w:spacing w:before="0" w:after="0" w:line="\#(Int(max(1,r.height)*20))" w:lineRule="exact"/></w:pPr>\#(line.runs)</w:p></w:txbxContent></v:textbox></v:rect></w:pict></w:r>"#
            }
            body+="</w:p>"
            if last {body+=sect}
        }
    }
    try zip.add("word/_rels/document.xml.rels",Data((refs+"</Relationships>").utf8))
    try zip.add("word/document.xml",Data((body+"</w:body></w:document>").utf8))
    return try writeCopy(zip.finish(),url.deletingPathExtension().lastPathComponent,"docx",beside:url)
}
