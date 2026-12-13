import Testing
import UIKit
@testable import Runner

struct RunnerTests {
  @Test func exportPreservesOrientationAndPageOrder() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    // EXIF rotation turns the red bottom quarter into the left quarter of a spread.
    let raw = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 200)).image { canvas in
      UIColor.blue.setFill()
      canvas.fill(CGRect(x: 0, y: 0, width: 100, height: 200))
      UIColor.red.setFill()
      canvas.fill(CGRect(x: 0, y: 150, width: 100, height: 50))
    }
    let rotated = UIImage(cgImage: try #require(raw.cgImage), scale: 1, orientation: .right)
    let jpeg = folder.appendingPathComponent("spread.jpg")
    try #require(rotated.jpegData(compressionQuality: 1)).write(to: jpeg)

    for (split, rtl, widths, red) in [
      (0.25, false, [0.5, 1.5], [true, false]),
      (0.25, true, [1.5, 0.5], [false, true]),
      (0.0, false, [2.0], [false])
    ] {
      let url = folder.appendingPathComponent("output.pdf")
      try BookPDF.write(paths: [jpeg.path], split: split, rtl: rtl, to: url)
      let document = try #require(CGPDFDocument(url as CFURL))
      #expect(document.numberOfPages == widths.count)
      for i in widths.indices {
        let page = try #require(document.page(at: i + 1))
        let bounds = page.getBoxRect(.mediaBox)
        #expect(abs(bounds.width / bounds.height - widths[i]) < 0.01)
        let bitmap = try #require(CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8,
          bytesPerRow: 80, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.scaleBy(x: 20 / bounds.width, y: 20 / bounds.height)
        bitmap.drawPDFPage(page)
        let pixels = try #require(bitmap.data).assumingMemoryBound(to: UInt8.self)
        let center = 10 * 80 + 10 * 4
        #expect(pixels[center + (red[i] ? 0 : 2)] > 200)
      }
    }
  }
}
