// The words on a still, where they stand and how large, read by the system's own text recogniser: the same way for any build, asking nothing
// of the app. ocr IMAGE...: one line a word, FILE <tab> TEXT <tab> X Y W H (fractions of the picture, from its top left) <tab> LINE, where LINE
// is the number of the line of text it stands in.
import Foundation
import Vision
import ImageIO

for path in CommandLine.arguments.dropFirst() {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { print("\(path)\tUNREAD\t0 0 0 0\t0"); continue }
    let ask = VNRecognizeTextRequest()
    ask.recognitionLevel = .accurate
    ask.usesLanguageCorrection = false
    ask.recognitionLanguages = ["en-US"]
    ask.minimumTextHeight = 0.006
    do { try VNImageRequestHandler(cgImage: img).perform([ask]) } catch { print("\(path)\tUNREAD \(error)\t0 0 0 0\t0"); continue }
    for (n, line) in (ask.results ?? []).enumerated() {
        guard let t = line.topCandidates(1).first else { continue }
        let s = t.string
        var i = s.startIndex
        while i < s.endIndex {
            while i < s.endIndex, s[i] == " " { i = s.index(after: i) }
            guard i < s.endIndex else { break }
            let j = s[i...].firstIndex(of: " ") ?? s.endIndex
            let box = ((try? t.boundingBox(for: i..<j)) ?? nil)?.boundingBox ?? line.boundingBox
            print(String(format: "%@\t%@\t%.4f %.4f %.4f %.4f\t%d", path, String(s[i..<j]), box.minX, 1 - box.maxY, box.width, line.boundingBox.height, n))
            i = j
        }
    }
}
