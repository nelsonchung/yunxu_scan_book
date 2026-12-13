import Flutter
import ImageIO
import UIKit

final class BookPDF: NSObject, UIDocumentPickerDelegate {
  private var pending: FlutterResult?
  private var temporary: URL?

  func export(_ arguments: Any?, result: @escaping FlutterResult) {
    guard pending == nil else {
      result(FlutterError(code: "busy", message: "正在匯出 PDF", details: nil))
      return
    }
    guard let args = arguments as? [String: Any],
          let paths = args["paths"] as? [String], !paths.isEmpty,
          let split = args["split"] as? Double, split == 0 || (0.2...0.8).contains(split),
          let rtl = args["rtl"] as? Bool else {
      result(FlutterError(code: "arguments", message: "請確認分頁設定及照片", details: nil))
      return
    }

    pending = result
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("雲序掃書-\(Int(Date().timeIntervalSince1970)).pdf")
    temporary = url
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        try Self.write(paths: paths, split: split, rtl: rtl, to: url)
        DispatchQueue.main.async { self.present(url) }
      } catch {
        DispatchQueue.main.async {
          self.finish(FlutterError(code: "pdf", message: "無法產生 PDF", details: error.localizedDescription))
        }
      }
    }
  }

  private func present(_ url: URL) {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    guard let presenter = scene?.keyWindow?.rootViewController,
          presenter.presentedViewController == nil else {
      finish(FlutterError(code: "picker", message: "無法開啟儲存視窗，請重試", details: nil))
      return
    }
    let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
    picker.delegate = self
    presenter.present(picker, animated: true)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    finish(!urls.isEmpty)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finish(false)
  }

  private func finish(_ value: Any) {
    if let temporary { try? FileManager.default.removeItem(at: temporary) }
    temporary = nil
    let result = pending
    pending = nil
    result?(value)
  }

  static func write(paths: [String], split: Double, rtl: Bool, to url: URL) throws {
    let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
    var invalidPath: String?
    try renderer.writePDF(to: url) { pdf in
      for path in paths {
        // Keep decoded image buffers scoped to a single spread.
        autoreleasepool {
          guard let image = uprightImage(path) else {
            invalidPath = path
            return
          }
          let width = image.width
          var ranges = [0..<width]
          if split != 0 {
            let cut = Int((Double(width) * split).rounded())
            ranges = [0..<cut, cut..<width]
            if rtl { ranges.reverse() }
          }
          for range in ranges {
            let rect = CGRect(x: range.lowerBound, y: 0, width: range.count, height: image.height)
            // Encode each crop individually so the PDF does not embed two full spreads.
            guard !range.isEmpty, let crop = image.cropping(to: rect),
                  let bytes = UIImage(cgImage: crop).jpegData(compressionQuality: 0.92),
                  let page = UIImage(data: bytes) else {
              invalidPath = path
              return
            }
            let scale = 842 / max(rect.width, rect.height)
            let bounds = CGRect(x: 0, y: 0, width: rect.width * scale, height: rect.height * scale)
            pdf.beginPage(withBounds: bounds, pageInfo: [:])
            page.draw(in: bounds)
          }
        }
        if invalidPath != nil { return }
      }
    }
    if let invalidPath { throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: invalidPath]) }
  }

  // Apply EXIF rotation before calculating the split in the preview's coordinate system.
  private static func uprightImage(_ path: String) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: max(width, height)
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }
}
