#if os(iOS)
import AVFoundation
import JiggleKit
import os
import SwiftUI
import UIKit

/// The photo the viewer is on, for a TV or another external display: as
/// large as it fits, on black, and nothing else.  It follows the viewer on
/// the device, and can't be touched.
///
/// This is drawn in a scene of its own, so what it follows is an object
/// that both scenes have.
struct Presentation: View {
  let library: Library
  let motion: ViewerMotion
  /// What's drawn, which is the last photo until the next one is here, so
  /// that the screen doesn't go black between them.
  @State private var shown: Shown?
  /// Whether the display can show what's brighter than white.
  @State private var highDynamicRange = false
  @Environment(\.displayScale) private var scale

  private struct Shown {
    var id: String
    var image: CGImage
    /// How the image is to be turned, if it isn't already.
    var orientation = Image.Orientation.up
  }

  var body: some View {
    GeometryReader { geometry in
      let pixels = CGSize(width: geometry.size.width * scale, height: geometry.size.height * scale)
      ZStack {
        Color.black
        if let shown {
          Image(decorative: shown.image, scale: 1, orientation: shown.orientation)
            .resizable()
            .allowedDynamicRange(.high)
            .scaledToFit()
            .frame(width: geometry.size.width, height: geometry.size.height)
            // A better image of the same photo just takes its place.
            .id(shown.id)
            .transition(.opacity)
        }
        if let player = motion.playback.player {
          PlayerScreen(player: player)
        }
      }
      .task(id: Wanted(photo: motion.photo, pixels: pixels, highDynamicRange: highDynamicRange)) { await load(filling: pixels) }
      .background(HeadroomReader { highDynamicRange = $0 > 1 })
    }
    .ignoresSafeArea()
    .statusBarHidden()
  }

  private struct Wanted: Equatable {
    var photo: Photo?
    var pixels: CGSize
    var highDynamicRange: Bool
  }

  /// Shows the photo's grid image, which is here already, then its largest
  /// rendition, and then its original.
  private func load(filling pixels: CGSize) async {
    let maxPixels = Int(max(pixels.width, pixels.height).rounded(.up))
    guard maxPixels > 0, let photo = motion.photo else { return }
    let large = photo.largestImage
    for rendition in [photo.renditions[Thumbnails.rendition], large].compactMap(\.self) {
      let fits = min(maxPixels, max(rendition.width, rendition.height))
      // If the large one is ready, the small one would only be a flicker.
      if rendition != large, let large, library.images.cached(large, maxPixels: min(maxPixels, max(large.width, large.height))) != nil { continue }
      guard let image = await library.images.image(rendition, maxPixels: fits) else { continue }
      if Task.isCancelled { return }
      withAnimation(shown?.id == photo.id ? nil : .easeInOut(duration: 0.3)) {
        shown = Shown(id: photo.id, image: image)
      }
    }
    guard let image = await library.originalImage(for: photo, filling: pixels, highDynamicRange: highDynamicRange),
          !Task.isCancelled else { return }
    withAnimation(shown?.id == photo.id ? nil : .easeInOut(duration: 0.3)) {
      shown = Shown(id: photo.id, image: image, orientation: photo.orientation)
    }
  }
}

extension Photo {
  /// Its `rotate`, as a way to draw its original.
  var orientation: Image.Orientation {
    switch rotate {
    case 90: .right
    case 180: .down
    case 270: .left
    default: .up
    }
  }
}

/// Reports how much brighter than white the display it's on can go, which
/// is 1 if it can't.
private struct HeadroomReader: UIViewRepresentable {
  let action: (CGFloat) -> Void

  final class Probe: UIView {
    var action: (CGFloat) -> Void = { _ in }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      guard let screen = window?.windowScene?.screen else { return }
      Logger(subsystem: "systems.semiotic.jiggle", category: "presentation")
        .notice("external display: headroom \(screen.potentialEDRHeadroom), \(screen.nativeBounds.width) by \(screen.nativeBounds.height)")
      // Not during the update that put this in the window.
      Task { action(screen.potentialEDRHeadroom) }
    }
  }

  func makeUIView(context: Context) -> Probe {
    let probe = Probe()
    probe.action = action
    return probe
  }

  func updateUIView(_ probe: Probe, context: Context) { probe.action = action }
}

/// A video with no controls, drawn by a player that's controlled elsewhere.
private struct PlayerScreen: UIViewRepresentable {
  let player: AVPlayer

  final class Screen: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
  }

  func makeUIView(context: Context) -> Screen { Screen() }

  func updateUIView(_ screen: Screen, context: Context) {
    if screen.playerLayer.player != player { screen.playerLayer.player = player }
  }
}

extension View {
  /// Puts the viewer's photo on an external display, while there is one and
  /// this view is on the screen.  Otherwise the display mirrors the device,
  /// as it would for any app.
  func presentsExternally(library: Library, motion: ViewerMotion) -> some View {
    sceneAccessory {
      ExternalNonInteractiveAccessory {
        Presentation(library: library, motion: motion)
      }
      .onAvailabilityChange { motion.presenting = $0 }
    }
    // Whoever is watching the TV isn't touching the phone, and if the phone
    // slept, the photo would go.
    .onChange(of: motion.presenting) { _, presenting in
      UIApplication.shared.isIdleTimerDisabled = presenting
      motion.playback.presenting = presenting
    }
    .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
  }
}
#endif
