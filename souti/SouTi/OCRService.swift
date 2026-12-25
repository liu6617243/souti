import Foundation
import Vision
import UIKit

struct OCRLine {
    let text: String
    let top: CGFloat
    let left: CGFloat
    let width: CGFloat
    let height: CGFloat
    let confidence: Float
}

private final class OnceFlag {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

enum OCRService {
    static func recognize(image: UIImage) async throws -> [OCRLine] {
        guard let cg = image.cgImage else { return [] }
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<[OCRLine], Error>) in
            let once = OnceFlag()
            let request = VNRecognizeTextRequest { req, err in
                guard once.claim() else { return }
                if let err = err {
                    cont.resume(throwing: err)
                    return
                }
                var lines: [OCRLine] = []
                let obs = (req.results as? [VNRecognizedTextObservation]) ?? []
                for o in obs {
                    guard let cand = o.topCandidates(1).first else { continue }
                    if cand.confidence < 0.25 { continue }
                    let box = o.boundingBox
                    let top = 1.0 - box.maxY
                    lines.append(OCRLine(text: cand.string, top: top, left: box.minX, width: box.width, height: box.height, confidence: cand.confidence))
                }
                cont.resume(returning: lines)
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
            do {
                try handler.perform([request])
            } catch {
                if once.claim() {
                    cont.resume(throwing: error)
                }
            }
        }
    }
}
