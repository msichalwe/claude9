// Makes the invented files for mediatest.py: film.swift <folder> <voice.aiff>
// film.mp4 (a large number that counts the seconds, with the voice), chart.png, pages.pdf (3 pages), secret.pdf (password).
import AppKit
import AVFoundation
import PDFKit

let dir = URL(fileURLWithPath: CommandLine.arguments[1]), voice = URL(fileURLWithPath: CommandLine.arguments[2])
func file(_ n: String) -> URL { let u = dir.appendingPathComponent(n); try? FileManager.default.removeItem(at: u); return u }

func draw(_ w: Int, _ h: Int, _ back: NSColor, _ body: () -> Void) -> CGImage {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
    back.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
    body()
    return c.makeImage()!
}
func write(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ c: NSColor = .white) {
    (s as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: c])
}

// A picture
let chart = draw(2400, 1200, .white) {
    write("Rain in Lisbon", 120, 980, 110, .black)
    for (i, v) in [220, 190, 110, 30, 5, 0].enumerated() { NSColor.systemBlue.setFill(); NSRect(x: 160 + i * 340, y: 160, width: 220, height: v * 3).fill() }
}
let png = NSBitmapImageRep(cgImage: chart).representation(using: .png, properties: [:])!
try! png.write(to: file("chart.png"))

// Pages
func pages(_ u: URL, _ options: CFDictionary?) {
    var box = CGRect(x: 0, y: 0, width: 595, height: 842)
    let c = CGContext(u as CFURL, mediaBox: &box, options)!
    for (i, t) in ["Harbour rules", "Opening hours", "Lost property"].enumerated() {
        c.beginPDFPage(nil)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        write(t, 70, 700, 42, .black); write("Sheet number \(i + 1)", 70, 640, 20, .black)
        c.endPDFPage()
    }
    c.closePDF()
}
pages(file("pages.pdf"), nil)
pages(file("secret.pdf"), [kCGPDFContextUserPassword: "open", kCGPDFContextOwnerPassword: "open"] as CFDictionary)

// The film
let sound = AVURLAsset(url: voice), mute = file("mute.mov"), done = DispatchSemaphore(value: 0)
Task {
    let length = try! await sound.load(.duration).seconds
    let w = try! AVAssetWriter(outputURL: mute, fileType: .mov)
    let i = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 960, AVVideoHeightKey: 540])
    let a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 960, kCVPixelBufferHeightKey as String: 540])
    w.add(i); w.startWriting(); w.startSession(atSourceTime: .zero)
    let tints: [NSColor] = [.systemRed, .systemGreen, .systemBlue, .systemPurple, .systemOrange]
    for n in 0..<Int(length * 5) {
        while !i.isReadyForMoreMediaData { try! await Task.sleep(nanoseconds: 2_000_000) }
        let s = n / 5
        let p = draw(960, 540, tints[s % tints.count].blended(withFraction: 0.5, of: .black)!) { write("Second \(s)", 200, 200, 120) }
        var b: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, a.pixelBufferPool!, &b)
        CVPixelBufferLockBaseAddress(b!, [])
        let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: 960, height: 540, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        c.draw(p, in: CGRect(x: 0, y: 0, width: 960, height: 540))
        CVPixelBufferUnlockBaseAddress(b!, [])
        a.append(b!, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 5))
    }
    i.markAsFinished(); await w.finishWriting()
    let both = AVMutableComposition(), v = AVURLAsset(url: mute)
    let vt = try! await v.loadTracks(withMediaType: .video)[0], st = try! await sound.loadTracks(withMediaType: .audio)[0]
    let vl = try! await v.load(.duration)
    try! both.addMutableTrack(withMediaType: .video, preferredTrackID: 1)!.insertTimeRange(CMTimeRange(start: .zero, duration: vl), of: vt, at: .zero)
    try! both.addMutableTrack(withMediaType: .audio, preferredTrackID: 2)!.insertTimeRange(CMTimeRange(start: .zero, duration: try! await sound.load(.duration)), of: st, at: .zero)
    let e = AVAssetExportSession(asset: both, presetName: AVAssetExportPresetMediumQuality)!
    try! await e.export(to: file("film.mp4"), as: .mp4)
    try? FileManager.default.removeItem(at: mute)
    print("made, \(length) s")
    done.signal()
}
done.wait()
