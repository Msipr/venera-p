import Flutter
import UIKit
import UniformTypeIdentifiers
import Foundation // 添加此行
import Vision
import ImageIO
import PhotosUI

@main
@objc class AppDelegate: FlutterAppDelegate, UIDocumentPickerDelegate, PHPickerViewControllerDelegate {
  var photoPickerResult: FlutterResult?
  var flutterResult: FlutterResult?
  var directoryPath: URL!

  // 定义插件通道名称
  private var directoryPicker: DirectoryPicker?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    guard let controller = window?.rootViewController as? FlutterViewController else {
          fatalError("rootViewController is not of type FlutterViewController")
    }

    let methodChannel = FlutterMethodChannel(name: "venera/method_channel", binaryMessenger: controller.binaryMessenger)
    methodChannel.setMethodCallHandler { (call, result) in
      if call.method == "getProxy" {
        if let proxySettings = CFNetworkCopySystemProxySettings()?.takeUnretainedValue() as NSDictionary?,
          let dict = proxySettings.object(forKey: kCFNetworkProxiesHTTPProxy) as? NSDictionary,
          let host = dict.object(forKey: kCFNetworkProxiesHTTPProxy) as? String,
          let port = dict.object(forKey: kCFNetworkProxiesHTTPPort) as? Int {
          let proxyConfig = "\(host):\(port)"
          result(proxyConfig)
        } else {
          result("")
        }
      } else if call.method == "setScreenOn" {
        if let arguments = call.arguments as? Bool {
          let screenOn = arguments
          UIApplication.shared.isIdleTimerDisabled = screenOn
        }
        result(nil)
      } else if call.method == "getDirectoryPath" {
        self.flutterResult = result
        self.getDirectoryPath()
      } else if call.method == "stopAccessingSecurityScopedResource" {
        self.directoryPath?.stopAccessingSecurityScopedResource()
        self.directoryPath = nil
        result(nil)
      } else if call.method == "pickPhotos" {
        self.photoPickerResult = result
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.selectionLimit = 0
        config.filter = .images
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        controller.present(picker, animated: true)
      } else if call.method == "selectDirectory" {
        self.directoryPicker = DirectoryPicker()
        self.directoryPicker?.selectDirectory(result: result)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    let ocrChannel = FlutterMethodChannel(name: "venera/ocr", binaryMessenger: controller.binaryMessenger)
    ocrChannel.setMethodCallHandler { (call, result) in
      guard call.method == "recognizeText" else {
        result(FlutterMethodNotImplemented)
        return
      }

      guard let arguments = call.arguments as? [String: Any],
            let typedData = arguments["bytes"] as? FlutterStandardTypedData,
            let recognitionLevel = arguments["recognitionLevel"] as? String,
            let usesLanguageCorrection = arguments["usesLanguageCorrection"] as? Bool else {
        result(FlutterError(code: "INVALID_ARGUMENT",
                            message: "bytes, recognitionLevel and usesLanguageCorrection are required",
                            details: nil))
        return
      }

      let rawLanguages = (arguments["languages"] as? [String]) ?? []
      let languages = rawLanguages
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      let debugMode = (arguments["debugMode"] as? Bool) ?? false
      let includeDebugText = (arguments["includeDebugText"] as? Bool) ?? false
      let automaticallyDetectsLanguage = (arguments["automaticallyDetectsLanguage"] as? Bool) ?? false
      let minimumTextHeight = arguments["minimumTextHeight"] as? Double
      let regionArguments = arguments["regionOfInterest"] as? [String: Double]
      let requestedRevision = arguments["revision"] as? Int
      let requestedOrientationOverride = arguments["orientationOverride"] as? Int
      let customWords = ((arguments["customWords"] as? [String]) ?? [])
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      let diagnosticLanguages = ((arguments["diagnosticLanguages"] as? [String]) ?? [])
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      let requestId = UUID().uuidString

      DispatchQueue.global(qos: .userInitiated).async {
        let started = Date()

        guard let source = CGImageSourceCreateWithData(typedData.data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
          DispatchQueue.main.async {
            result(FlutterError(code: "IMAGE_DECODE_FAILED",
                                message: "Unable to decode the image bytes",
                                details: nil))
          }
          return
        }

        let sourceProperties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let rawOrientationValue = (sourceProperties?[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        let exifOrientation = rawOrientationValue
        var requestedOrientation: Int? = nil
        if let requestedOrientationOverride = requestedOrientationOverride,
           requestedOrientationOverride >= 1,
           requestedOrientationOverride <= 8 {
          requestedOrientation = requestedOrientationOverride
        }
        let visionOrientationValue = requestedOrientation ?? Int(exifOrientation)
        let cgOrientation = CGImagePropertyOrientation(rawValue: UInt32(visionOrientationValue)) ?? .up
        let sourcePixelWidth = (sourceProperties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
        let sourcePixelHeight = (sourceProperties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
        let sourceType = CGImageSourceGetType(source).map { $0 as String } ?? "unknown"

        let request = VNRecognizeTextRequest()
        let effectiveRecognitionLevel: VNRequestTextRecognitionLevel = recognitionLevel.lowercased() == "fast" ? .fast : .accurate
        request.recognitionLevel = effectiveRecognitionLevel
        request.usesLanguageCorrection = usesLanguageCorrection

        if #available(iOS 16.0, *) {
          request.automaticallyDetectsLanguage = automaticallyDetectsLanguage
        }
        let effectiveMinimumTextHeight: Float?
        if let minimumTextHeight = minimumTextHeight,
           minimumTextHeight.isFinite,
           minimumTextHeight >= 0.0,
           minimumTextHeight <= 1.0 {
          effectiveMinimumTextHeight = Float(minimumTextHeight)
        } else {
          effectiveMinimumTextHeight = nil
        }

        var validRegionArguments: [String: Double]? = nil
        if let regionArguments = regionArguments,
           let x = regionArguments["x"], let y = regionArguments["y"],
           let width = regionArguments["width"], let height = regionArguments["height"],
           x.isFinite, y.isFinite, width.isFinite, height.isFinite,
           x >= 0, y >= 0, width > 0, height > 0,
           x + width <= 1.0, y + height <= 1.0 {
          validRegionArguments = ["x": x, "y": y, "width": width, "height": height]
        }

        let effectiveRegionOfInterest: CGRect?
        if let validRegionArguments = validRegionArguments,
           let x = validRegionArguments["x"], let y = validRegionArguments["y"],
           let width = validRegionArguments["width"], let height = validRegionArguments["height"] {
          effectiveRegionOfInterest = CGRect(x: x, y: y, width: width, height: height)
        } else {
          effectiveRegionOfInterest = nil
        }

        let effectiveCustomWords = customWords

        if #available(iOS 16.0, *) {
          request.automaticallyDetectsLanguage = automaticallyDetectsLanguage
        }
        if let effectiveMinimumTextHeight = effectiveMinimumTextHeight {
          request.minimumTextHeight = effectiveMinimumTextHeight
        }
        if let effectiveRegionOfInterest = effectiveRegionOfInterest {
          request.regionOfInterest = effectiveRegionOfInterest
        }
        if !effectiveCustomWords.isEmpty {
          request.customWords = effectiveCustomWords
        }

        let supportedRevisions = VNRecognizeTextRequest.supportedRevisions.sorted()
        var effectiveRevision = request.revision
        var revisionFallbackReason: String? = nil
        if let requestedRevision = requestedRevision {
          if VNRecognizeTextRequest.supportedRevisions.contains(requestedRevision) {
            request.revision = requestedRevision
            effectiveRevision = requestedRevision
          } else {
            revisionFallbackReason = "requestedRevisionNotSupported"
          }
        }

        var supportedLanguages: [String] = []
        var supportedLanguageQuerySucceeded = true
        var supportedLanguageError: String?

        let shouldQuerySupportedLanguages = !languages.isEmpty || debugMode
        if shouldQuerySupportedLanguages {
          do {
            if #available(iOS 15.0, *) {
              supportedLanguages = try request.supportedRecognitionLanguages()
            } else {
              supportedLanguages = try VNRecognizeTextRequest.supportedRecognitionLanguages(
                for: request.recognitionLevel,
                revision: request.revision
              )
            }
          } catch {
            supportedLanguageQuerySucceeded = false
            supportedLanguageError = error.localizedDescription
            if !debugMode {
              DispatchQueue.main.async {
                result(FlutterError(code: "LANGUAGE_CHECK_FAILED",
                                    message: "Failed to validate recognition languages",
                                    details: error.localizedDescription))
              }
              return
            }
          }
        }

        let unsupportedLanguages = languages.filter { !supportedLanguages.contains($0) }
        if !debugMode, let first = unsupportedLanguages.first {
          DispatchQueue.main.async {
            result(FlutterError(code: "UNSUPPORTED_LANGUAGE",
                                message: "Apple Vision does not support language: \(first)",
                                details: nil))
          }
          return
        }


        var effectiveLanguages = languages
        if supportedLanguageError == nil && !supportedLanguages.isEmpty {
          effectiveLanguages = languages.filter { supportedLanguages.contains($0) }
        } else if !supportedLanguages.isEmpty {
          effectiveLanguages = languages
        }
        if !effectiveLanguages.isEmpty {
          request.recognitionLanguages = effectiveLanguages
        }
        let languageMode: String
        if automaticallyDetectsLanguage {
          languageMode = effectiveLanguages.isEmpty ? "autoDetectAll" : "autoDetectWithHints"
        } else {
          languageMode = "explicitLanguages"
        }

        if !customWords.isEmpty {
          request.customWords = customWords
        }

        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: cgOrientation, options: [:])
        do {
          try handler.perform([request])
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "VISION_RECOGNIZE_FAILED",
                                message: "Apple Vision text recognition failed",
                                details: error.localizedDescription))
          }
          return
        }

        let observations = request.results ?? []
        var lines: [[String: Any]] = []
        lines.reserveCapacity(observations.count)

        var observationDiagnostics: [[String: Any]]?
        if debugMode {
          observationDiagnostics = []
          observationDiagnostics?.reserveCapacity(observations.count)
        }

        for observation in observations {
          let candidates = observation.topCandidates(1)
          let box = observation.boundingBox

          let left = min(max(box.origin.x, 0.0), 1.0)
          let top = min(max(1.0 - (box.origin.y + box.size.height), 0.0), 1.0)
          let right = min(max(box.origin.x + box.size.width, 0.0), 1.0)
          let bottom = min(max(1.0 - box.origin.y, 0.0), 1.0)

          func normalizedPoint(_ point: CGPoint) -> [Double] {
            [Double(min(max(point.x, 0.0), 1.0)),
             Double(min(max(1.0 - point.y, 0.0), 1.0))]
          }

          let quad: [[Double]] = [
            normalizedPoint(observation.topLeft),
            normalizedPoint(observation.topRight),
            normalizedPoint(observation.bottomRight),
            normalizedPoint(observation.bottomLeft)
          ]

          if let candidate = candidates.first {
            lines.append([
              "text": candidate.string,
              "confidence": Double(candidate.confidence),
              "bounds": [
                "left": Double(left),
                "top": Double(top),
                "right": Double(right),
                "bottom": Double(bottom)
              ],
              "quad": quad
            ])
          }

          if debugMode {
            var observationDebug: [String: Any] = [
              "rawBoundingBox": [
                "x": Double(box.origin.x), "y": Double(box.origin.y),
                "width": Double(box.size.width), "height": Double(box.size.height)
              ],
              "finalBounds": [
                "left": Double(left), "top": Double(top),
                "right": Double(right), "bottom": Double(bottom)
              ],
              "quad": quad,
              "topCandidatesCount": candidates.count
            ]
            if includeDebugText, let candidate = candidates.first {
              observationDebug["candidateText"] = candidate.string
            }
            if let candidate = candidates.first {
              observationDebug["confidence"] = Double(candidate.confidence)
            }
            observationDiagnostics?.append(observationDebug)
          }
        }

        let shouldSwapDimensions: Bool
        switch visionOrientationValue {
        case 5, 6, 7, 8:
          shouldSwapDimensions = true
        default:
          shouldSwapDimensions = false
        }
        let imageWidth = shouldSwapDimensions ? cgImage.height : cgImage.width
        let imageHeight = shouldSwapDimensions ? cgImage.width : cgImage.height
        let elapsedMs = Int(-started.timeIntervalSinceNow * 1000.0)

        var debugPayload: [String: Any]?
        if debugMode {
          var diagnosticResults: [[String: Any]] = []
          if !diagnosticLanguages.isEmpty {
            for language in diagnosticLanguages {
              let languageRequest = VNRecognizeTextRequest()
              languageRequest.recognitionLevel = effectiveRecognitionLevel
              languageRequest.usesLanguageCorrection = usesLanguageCorrection
              if #available(iOS 16.0, *) {
                languageRequest.automaticallyDetectsLanguage = false
              }
              languageRequest.revision = effectiveRevision
              if let effectiveMinimumTextHeight = effectiveMinimumTextHeight {
                languageRequest.minimumTextHeight = effectiveMinimumTextHeight
              }
              if let effectiveRegionOfInterest = effectiveRegionOfInterest {
                languageRequest.regionOfInterest = effectiveRegionOfInterest
              }
              if !effectiveCustomWords.isEmpty {
                languageRequest.customWords = effectiveCustomWords
              }

              let isSupported = supportedLanguages.isEmpty ? false : supportedLanguages.contains(language)
              var languageSucceeded = true
              var languageError: String?
              var languageObservations: [[String: Any]] = []
              var languageObservationCount = 0

              if isSupported {
                languageRequest.recognitionLanguages = [language]
                do {
                  try handler.perform([languageRequest])
                  let languageResults = languageRequest.results ?? []
                  languageObservationCount = languageResults.count
                  for languageObservation in languageResults {
                    let languageCandidates = languageObservation.topCandidates(1)
                    let languageBox = languageObservation.boundingBox
                    let languageTop = min(max(1.0 - (languageBox.origin.y + languageBox.size.height), 0.0), 1.0)
                    let languageLeft = min(max(languageBox.origin.x, 0.0), 1.0)
                    let languageRight = min(max(languageBox.origin.x + languageBox.size.width, 0.0), 1.0)
                    let languageBottom = min(max(1.0 - languageBox.origin.y, 0.0), 1.0)
                    var item: [String: Any] = [
                      "rawBoundingBox": [
                        "x": Double(languageBox.origin.x), "y": Double(languageBox.origin.y),
                        "width": Double(languageBox.size.width), "height": Double(languageBox.size.height)
                      ],
                      "finalBounds": [
                        "left": Double(languageLeft), "top": Double(languageTop),
                        "right": Double(languageRight), "bottom": Double(languageBottom)
                      ],
                      "topCandidatesCount": languageCandidates.count
                    ]
                    if includeDebugText, let candidate = languageCandidates.first {
                      item["candidateText"] = candidate.string
                    }
                    if let candidate = languageCandidates.first {
                      item["confidence"] = Double(candidate.confidence)
                    }
                    languageObservations.append(item)
                  }
                } catch {
                  languageSucceeded = false
                  languageError = error.localizedDescription
                }
              }

              diagnosticResults.append([
                "language": language,
                "supported": isSupported,
                "supportedLanguageQuerySucceeded": supportedLanguageQuerySucceeded,
                "supportedLanguageError": bridgeNullable(supportedLanguageError),
                "revision": Int(languageRequest.revision),
                "handlerPerformSucceeded": languageSucceeded,
                "handlerError": bridgeNullable(languageError),
                "observationCount": languageObservationCount,
                "observations": languageObservations
              ])
            }
          }

          debugPayload = [
            "requestId": requestId,
            "sourcePixelWidth": bridgeNullable(sourcePixelWidth),
            "sourcePixelHeight": bridgeNullable(sourcePixelHeight),
            "cgImageType": sourceType,
            "cgImageWidth": cgImage.width,
            "cgImageHeight": cgImage.height,
            "exifOrientation": Int(exifOrientation),
            "visionOrientation": visionOrientationValue,
            "recognitionLevel": recognitionLevel.lowercased(),
            "requestedRevision": bridgeNullable(requestedRevision),
            "effectiveRevision": effectiveRevision,
            "supportedRevisions": supportedRevisions,
            "revisionFallbackReason": bridgeNullable(revisionFallbackReason),
            "requestedOrientationOverride": bridgeNullable(requestedOrientationOverride),
            "requestedLanguages": languages,
            "supportedLanguages": supportedLanguages,
            "supportedLanguageQuerySucceeded": supportedLanguageQuerySucceeded,
            "supportedLanguagesError": bridgeNullable(supportedLanguageError),
            "effectiveLanguages": effectiveLanguages,
            "languageMode": languageMode,
            "usesLanguageCorrection": usesLanguageCorrection,
            "automaticallyDetectsLanguage": automaticallyDetectsLanguage,
            "minimumTextHeight": bridgeNullable(minimumTextHeight),
            "regionOfInterest": bridgeNullable(validRegionArguments),
            "customWords": customWords,
            "handlerPerformSucceeded": true,
            "handlerError": NSNull(),
            "observationsCount": observations.count,
            "observations": bridgeNullable(observationDiagnostics),
            "visionOutputWidth": imageWidth,
            "visionOutputHeight": imageHeight,
            "elapsedMs": elapsedMs,
            "diagnosticResults": diagnosticResults,
            "includeDebugText": includeDebugText,
            "debugMode": debugMode
          ]

          if let debugPayload = debugPayload {
            NSLog("OCR_DEBUG requestId=%@ payload=%@", requestId as NSString, debugPayload as NSDictionary)
          }
        }

        var payload: [String: Any] = [
          "imageWidth": imageWidth,
          "imageHeight": imageHeight,
          "ocrRevision": Int(request.revision),
          "elapsedMs": elapsedMs,
          "lines": lines
        ]
        if debugMode, let debugPayload = debugPayload {
          payload["debug"] = debugPayload
        }

        DispatchQueue.main.async {
          result(payload)
        }
      }
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func getDirectoryPath() {
    let documentPicker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.folder], asCopy: false)
    documentPicker.delegate = self
    documentPicker.allowsMultipleSelection = false
    documentPicker.directoryURL = nil
    documentPicker.modalPresentationStyle = .formSheet

    if let rootViewController = window?.rootViewController {
      rootViewController.present(documentPicker, animated: true, completion: nil)
    }
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    self.directoryPath = urls.first
    if self.directoryPath == nil {
      flutterResult?(nil)
      return
    }

    let success = self.directoryPath.startAccessingSecurityScopedResource()

    if success {
      flutterResult?(self.directoryPath.path)
    } else {
      flutterResult?(nil)
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    flutterResult?(nil)
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    guard let result = photoPickerResult else { return }
    photoPickerResult = nil
    if results.isEmpty { result(["paths": [String](), "failed": 0]); return }
    let group = DispatchGroup()
    var paths = [Int: String]()
    var failed = 0
    let lock = NSLock()
    for (index, item) in results.enumerated() {
      group.enter()
      let provider = item.itemProvider
      // GIF keeps original animation; everything else (incl. HEIC)
      // is transcoded to JPEG so Flutter can always decode it.
      let isGif = provider.hasItemConformingToTypeIdentifier(UTType.gif.identifier)
      let typeId = isGif ? UTType.gif.identifier : UTType.jpeg.identifier
      provider.loadFileRepresentation(forTypeIdentifier: typeId) { url, _ in
        defer { group.leave() }
        guard let url = url else {
          lock.lock(); failed += 1; lock.unlock(); return
        }
        let ext = isGif ? "gif" : "jpg"
        let dest = FileManager.default.temporaryDirectory
          .appendingPathComponent("venera_pick_\(UUID().uuidString).\(ext)")
        if (try? FileManager.default.copyItem(at: url, to: dest)) != nil {
          lock.lock(); paths[index] = dest.path; lock.unlock()
        } else {
          lock.lock(); failed += 1; lock.unlock()
        }
      }
    }
    group.notify(queue: .main) {
      result(["paths": paths.sorted { $0.key < $1.key }.map { $0.value },
              "failed": failed])
    }
  }
}


private func bridgeNullable<T>(_ value: T?) -> Any {
  if let value = value { return value }
  return NSNull()
}
