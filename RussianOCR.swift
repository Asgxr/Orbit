import Cocoa
import Vision

struct Reading {
    let text:String
    let box:CGRect // top-left origin, normalised
}

func readScan(_ image:CGImage)throws->[Reading] {
    let scale=min(1.0,Double(3000)/Double(image.width),Double(6000)/Double(image.height))
    let w=max(1,Int(Double(image.width)*scale)),h=max(1,Int(Double(image.height)*scale))
    guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0),
          let pixels=ctx.data?.assumingMemoryBound(to:UInt8.self) else {throw CocoaError(.fileReadCorruptFile)}
    let bounds=CGRect(x:0,y:0,width:w,height:h)
    ctx.setFillColor(gray:1,alpha:1)
    ctx.fill(bounds)
    ctx.interpolationQuality = .high
    ctx.draw(image,in:bounds)
    var rows=[Int](repeating:0,count:h),cols=[Int](repeating:0,count:w)
    for y in 0..<h {
        for x in 0..<w where pixels[y*w+x]<195 {rows[y]+=1;cols[x]+=1}
    }
    guard let top=rows.firstIndex(where:{$0>1}),let bottom=rows.lastIndex(where:{$0>1}),
          let left=cols.firstIndex(where:{$0>1}),let right=cols.lastIndex(where:{$0>1}),let gray=ctx.makeImage() else {return []}
    let x=max(0,left-22),width=min(w,right+23)-x
    var y=max(0,top-18)
    let end=min(h,bottom+19)
    var lines=[Reading]()
    while y<end {
        var cut=min(end,y+max(320,min(640,750000/width)))
        if cut<end {
            let ideal=cut
            cut=(max(y+100,ideal-120)...ideal).min{
                rows[$0]*200+ideal-$0 < rows[$1]*200+ideal-$1
            } ?? ideal
        }
        let start=max(0,y-18),stop=min(h,cut+18)
        let rect=CGRect(x:x,y:start,width:width,height:stop-start)
        try autoreleasepool {
            guard let part=gray.cropping(to:rect) else {throw CocoaError(.fileReadCorruptFile)}
            let request=VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages=["ru-RU","en-US"]
            request.usesLanguageCorrection=true
            request.minimumTextHeight=0.005
            try VNImageRequestHandler(cgImage:part).perform([request])
            for item in request.results ?? [] {
                guard let text=item.topCandidates(1).first?.string,!text.isEmpty else {continue}
                let b=item.boundingBox
                let t=rect.minY+(1-b.maxY)*rect.height
                let middle=t+b.height*rect.height/2
                guard middle>=CGFloat(y),middle<CGFloat(cut) else {continue}
                let box=CGRect(x:(rect.minX+b.minX*rect.width)/CGFloat(w),y:t/CGFloat(h),width:b.width*rect.width/CGFloat(w),height:b.height*rect.height/CGFloat(h))
                lines.append(Reading(text:text,box:box))
            }
        }
        y=cut
    }
    return lines
}
func recognize(_ image:CGImage)throws->String {
    try readScan(image).map(\.text).joined(separator:"\n")
}
