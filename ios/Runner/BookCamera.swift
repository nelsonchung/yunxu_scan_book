import AVFoundation
import AudioToolbox
import Flutter
import UIKit

final class BookCamera: NSObject, FlutterPlugin {
  private let channel: FlutterMethodChannel
  private let textures: FlutterTextureRegistry
  private let queue = DispatchQueue(label: "book.camera.session", qos: .userInitiated)
  private let pdf = BookPDF()
  private var stream: BookStream?
  private var texture: Int64?
  private var pendingStart: FlutterResult?
  private var idleTimerWasDisabled = false

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "book/camera", binaryMessenger: registrar.messenger())
    let camera = BookCamera(channel: channel, textures: registrar.textures())
    registrar.addMethodCallDelegate(camera, channel: channel)
  }

  init(channel: FlutterMethodChannel, textures: FlutterTextureRegistry) {
    self.channel = channel
    self.textures = textures
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "exportPdf":
      pdf.export(call.arguments, result: result)
    case "directory":
      do {
        result(try FileManager.default.url(
          for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).path)
      } catch { result(failure(error.localizedDescription)) }
    case "beep":
      AudioServicesPlaySystemSound(1057)
      result(nil)
    case "start":
      stop()
      let next = BookStream(queue: queue)
      stream = next
      pendingStart = result
      AVCaptureDevice.requestAccess(for: .video) { granted in
        DispatchQueue.main.async {
          guard self.stream === next else { return }
          guard granted else {
            self.stop(FlutterError(code: "permission", message: "請在設定中允許相機權限", details: nil))
            return
          }
          self.start(next)
        }
      }
    case "stop":
      stop()
      result(nil)
    case "capture":
      guard let stream, texture != nil else { result(failure("相機尚未啟動")); return }
      queue.async { stream.capture(result) }
    default: result(FlutterMethodNotImplemented)
    }
  }

  private func start(_ next: BookStream) {
    next.onFrame = { [weak self, weak next] width, height, sample in
      guard let self, let next, self.stream === next else { return }
      if self.texture == nil {
        let id = self.textures.register(next)
        self.texture = id
        self.idleTimerWasDisabled = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        self.pendingStart?(["texture": id, "width": width, "height": height])
        self.pendingStart = nil
      }
      if let id = self.texture { self.textures.textureFrameAvailable(id) }
      if let sample { self.channel.invokeMethod("frame", arguments: FlutterStandardTypedData(bytes: sample)) }
    }
    next.onFailure = { [weak self, weak next] message in
      guard let self, let next, self.stream === next else { return }
      if self.pendingStart == nil { self.channel.invokeMethod("error", arguments: message) }
      self.stop(failure(message))
    }
    queue.async { next.start() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak next] in
      if let next, self.stream === next, self.pendingStart != nil {
        self.stop(failure("相機預覽逾時"))
      }
    }
  }

  private func stop(_ error: FlutterError = failure("掃描已停止")) {
    if let texture {
      textures.unregisterTexture(texture)
      self.texture = nil
      UIApplication.shared.isIdleTimerDisabled = idleTimerWasDisabled
    }
    if let stream { queue.async { stream.stop() } }
    stream = nil
    pendingStart?(error)
    pendingStart = nil
  }
}

private func failure(_ message: String) -> FlutterError {
  FlutterError(code: "camera", message: message, details: nil)
}

private final class BookStream: NSObject, FlutterTexture, AVCaptureVideoDataOutputSampleBufferDelegate,
  AVCapturePhotoCaptureDelegate {
  var onFrame: ((Int, Int, Data?) -> Void)?
  var onFailure: ((String) -> Void)?
  private let session = AVCaptureSession()
  private let photos = AVCapturePhotoOutput()
  private let video = AVCaptureVideoDataOutput()
  private let lock = NSLock()
  private var pixelBuffer: CVPixelBuffer?
  private var lastSample = -Double.infinity
  private var pendingCapture: FlutterResult?
  private let sessionQueue: DispatchQueue
  private var captureID: Int64?

  init(queue: DispatchQueue) {
    sessionQueue = queue
  }

  func start() {
    guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
      let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input)
    else { report("無法使用後置相機"); return }
    session.addInput(input)
    session.sessionPreset = .photo
    guard session.canAddOutput(photos) else { report("無法啟動拍照功能"); return }
    session.addOutput(photos)
    photos.isHighResolutionCaptureEnabled = true
    guard session.canAddOutput(video) else { report("無法啟動相機預覽"); return }
    session.addOutput(video)
    video.videoSettings = [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
    ]
    video.alwaysDiscardsLateVideoFrames = true
    video.setSampleBufferDelegate(self, queue: sessionQueue)
    video.connection(with: .video)?.videoOrientation = .portrait
    photos.connection(with: .video)?.videoOrientation = .portrait
    for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
      NotificationCenter.default.addObserver(self, selector: #selector(interrupted), name: name, object: session)
    }
    session.startRunning()
  }

  @objc private func interrupted(_ notification: Notification) { report("相機中斷，請重新開啟掃描") }

  private func report(_ message: String) {
    DispatchQueue.main.async { self.onFailure?(message) }
  }

  func stop() {
    NotificationCenter.default.removeObserver(self)
    video.setSampleBufferDelegate(nil, queue: nil)
    session.stopRunning()
    complete(failure("拍攝中斷"))
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    return pixelBuffer.map { Unmanaged.passRetained($0) }
  }

  func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer,
                     from connection: AVCaptureConnection) {
    guard let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
    lock.lock()
    pixelBuffer = pixels
    lock.unlock()
    let width = CVPixelBufferGetWidth(pixels)
    let height = CVPixelBufferGetHeight(pixels)
    let time = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
    let sample = time - lastSample >= 0.125 ? grayscale(pixels, width, height) : nil
    if sample != nil { lastSample = time }
    DispatchQueue.main.async { self.onFrame?(width, height, sample) }
  }

  // The first plane of 420f is full-range luma. Respect padding between rows.
  private func grayscale(_ pixels: CVPixelBuffer, _ width: Int, _ height: Int) -> Data? {
    guard CVPixelBufferLockBaseAddress(pixels, .readOnly) == kCVReturnSuccess else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddressOfPlane(pixels, 0) else { return nil }
    let stride = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
    var values = Data(count: 160 * 120)
    values.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
      for y in 0..<120 {
        let row = base.advanced(by: y * height / 120 * stride).assumingMemoryBound(to: UInt8.self)
        for x in 0..<160 { bytes[y * 160 + x] = row[x * width / 160] }
      }
    }
    return values
  }

  func capture(_ result: @escaping FlutterResult) {
    guard session.isRunning, pendingCapture == nil else {
      DispatchQueue.main.async { result(failure("目前無法拍攝")) }
      return
    }
    pendingCapture = result
    let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
    settings.isHighResolutionPhotoEnabled = true
    captureID = settings.uniqueID
    photos.capturePhoto(with: settings, delegate: self)
  }

  func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto,
                   error: Error?) {
    sessionQueue.async {
      guard self.captureID == photo.resolvedSettings.uniqueID else { return }
      guard error == nil, let data = photo.fileDataRepresentation() else {
        self.complete(failure(error?.localizedDescription ?? "無法讀取照片"))
        return
      }
      let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
      do {
        try data.write(to: url, options: .atomic)
        self.complete(url.path)
      } catch { self.complete(failure(error.localizedDescription)) }
    }
  }

  func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                   error: Error?) {
    if let error {
      sessionQueue.async {
        guard self.captureID == resolvedSettings.uniqueID else { return }
        self.complete(failure(error.localizedDescription))
      }
    }
  }

  private func complete(_ value: Any) {
    guard let result = pendingCapture else { return }
    captureID = nil
    pendingCapture = nil
    DispatchQueue.main.async { result(value) }
  }
}
