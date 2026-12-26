import CoreGraphics
import Foundation
import ImageIO

extension Photo {
  /// Whether its original is worth fetching to show on a large display.  A
  /// video's isn't a picture, and an enormous scan would take too long.
  public var hasShowableOriginal: Bool {
    kind == .photo && blobId != nil && (original?.size ?? 0) <= 50_000_000
  }

  /// The longest side, in pixels, that the original needs to fill a display
  /// of this size as far as it fits, once it's been turned.  It's never
  /// larger than it is.  Nil if its size isn't known.
  public func originalPixels(filling display: CGSize) -> Int? {
    guard let width = original?.width, let height = original?.height, width > 0, height > 0 else { return nil }
    let (w, h) = rotate % 180 == 0 ? (Double(width), Double(height)) : (Double(height), Double(width))
    let scale = min(1, display.width / w, display.height / h)
    return Int((max(w, h) * scale).rounded(.up))
  }
}

// A photo's renditions are sized for a page, and have only the colors and
// the brightness that every browser can show.  Its original has all it was
// taken with, which for an iPhone's photo includes highlights several times
// brighter than white, so that's what a large display is given.
extension Library {
  /// A photo's original, decoded to fill a display of this size.  It's
  /// upright by its own orientation, but `rotate` is still to be applied.
  /// It's in high dynamic range if that's asked for and the photo has it.
  ///
  /// The file is cached as a large rendition is.  Nil if it can't be had, or
  /// is of a kind that can't be decoded here.
  public func originalImage(for photo: Photo, filling display: CGSize, highDynamicRange: Bool) async -> CGImage? {
    guard let file = try? await originalFile(for: photo) else { return nil }
    let pixels = photo.originalPixels(filling: display) ?? Int(max(display.width, display.height))
    return await Self.decodeOriginal(file, maxPixels: pixels, highDynamicRange: highDynamicRange)
  }

  /// Starts fetching a photo's original, if it isn't here.
  public func prefetchOriginal(of photo: Photo) {
    Task { _ = try? await originalFile(for: photo) }
  }

  private func originalFile(for photo: Photo) async throws -> URL? {
    guard photo.hasShowableOriginal, let blobId = photo.blobId else { return nil }
    if let here = try await blobs.url(for: blobId) { return here }
    return try await blobs.download(blobId)
  }

  @concurrent nonisolated static func decodeOriginal(_ file: URL, maxPixels: Int, highDynamicRange: Bool) async -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: maxPixels,
      kCGImageSourceDecodeRequest: highDynamicRange ? kCGImageSourceDecodeToHDR : kCGImageSourceDecodeToSDR,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }
}
