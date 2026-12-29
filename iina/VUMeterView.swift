//
//  VUMeterView.swift
//  iina
//
//  Copyright © 2026 lhc. All rights reserved.
//

import Cocoa

/// Live audio level meters shown beside the video in the player window.
///
/// Levels come from mpv's `af-metadata` for a passthrough FFmpeg `astats` filter.
/// Stereo audio uses independent left and right meters. Other layouts use a
/// single meter driven by the overall level, or by channel 1 when overall
/// metadata is unavailable.
class VUMeterView: NSView {

  private static let meterWidth: CGFloat = 10
  private static let meterSpacing: CGFloat = 6
  private static let horizontalPadding: CGFloat = 8
  private static let verticalPadding: CGFloat = 10
  private static let labelHeight: CGFloat = 14
  private static let refreshInterval: TimeInterval = 1.0 / 30.0

  private weak var mainWindow: MainWindowController?
  private weak var player: PlayerCore?

  private var refreshTimer: Timer?
  private var leftLevel: CGFloat = 0
  private var rightLevel: CGFloat = 0
  private var leftPeak: CGFloat = 0
  private var rightPeak: CGFloat = 0
  private var showsStereoMeters = false

  init(mainWindow: MainWindowController) {
    self.mainWindow = mainWindow
    self.player = mainWindow.player
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    layer?.cornerRadius = 6
    layer?.backgroundColor = NSColor.black.withAlphaComponent(0.45).cgColor
    setContentHuggingPriority(.required, for: .horizontal)
    setContentCompressionResistancePriority(.required, for: .horizontal)
    isHidden = true
  }

  @MainActor required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  deinit {
    refreshTimer?.invalidate()
  }

  override var intrinsicContentSize: NSSize {
    let meterCount: CGFloat = showsStereoMeters ? 2 : 1
    let width = Self.horizontalPadding * 2
      + meterCount * Self.meterWidth
      + max(0, meterCount - 1) * Self.meterSpacing
    return NSSize(width: width, height: NSView.noIntrinsicMetric)
  }

  /// Pass mouse events through to the video so playback controls stay unchanged.
  override func hitTest(_ point: NSPoint) -> NSView? {
    return nil
  }

  /// Starts, stops, or resets the meters to match the current playback state.
  func playbackStateChanged() {
    guard let player, player.mainWindow.loaded else {
      stopRefreshing(resetLevels: true)
      isHidden = true
      return
    }

    let shouldShow = player.info.state.loaded
      && (player.info.aid ?? 0) != 0
      && !player.isInMiniPlayer
      && !player.disableUI
      && !Preference.bool(for: .hideVUMeters)

    isHidden = !shouldShow
    guard shouldShow else {
      stopRefreshing(resetLevels: true)
      return
    }

    player.ensureVUMeterFilter()
    updateChannelLayout()

    if player.info.state == .playing {
      startRefreshing()
    } else {
      stopRefreshing(resetLevels: true)
    }
  }

  private func startRefreshing() {
    guard refreshTimer == nil else { return }
    refreshTimer = Timer.scheduledTimerInCommonMode(
      timeInterval: Self.refreshInterval,
      target: self,
      selector: #selector(refreshLevels),
      repeats: true
    )
    refreshLevels()
  }

  private func stopRefreshing(resetLevels: Bool) {
    refreshTimer?.invalidate()
    refreshTimer = nil
    if resetLevels {
      leftLevel = 0
      rightLevel = 0
      leftPeak = 0
      rightPeak = 0
      needsDisplay = true
    }
  }

  @objc private func refreshLevels() {
    guard let player, player.info.state == .playing else {
      playbackStateChanged()
      return
    }

    player.ensureVUMeterFilter()
    updateChannelLayout()

    let reading = player.currentVUMeterLevels()
    leftLevel = Self.smoothed(current: leftLevel, target: reading.left)
    rightLevel = Self.smoothed(current: rightLevel, target: reading.right)
    leftPeak = max(reading.leftPeak, leftPeak * 0.92)
    rightPeak = max(reading.rightPeak, rightPeak * 0.92)
    needsDisplay = true
  }

  private func updateChannelLayout() {
    guard let player else { return }
    let stereo = player.vuMeterUsesStereoChannels()
    if stereo != showsStereoMeters {
      showsStereoMeters = stereo
      invalidateIntrinsicContentSize()
      needsLayout = true
      needsDisplay = true
    }
  }

  /// Fast attack and slower release so the bars behave like a VU meter.
  private static func smoothed(current: CGFloat, target: CGFloat) -> CGFloat {
    if target >= current {
      return current + (target - current) * 0.65
    }
    return current + (target - current) * 0.22
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)

    let meterCount = showsStereoMeters ? 2 : 1
    let totalMeterWidth = CGFloat(meterCount) * Self.meterWidth
      + CGFloat(max(0, meterCount - 1)) * Self.meterSpacing
    var x = (bounds.width - totalMeterWidth) / 2
    let meterBottom = Self.verticalPadding + Self.labelHeight
    let meterHeight = max(0, bounds.height - meterBottom - Self.verticalPadding)

    if showsStereoMeters {
      drawMeter(x: x, bottom: meterBottom, height: meterHeight, level: leftLevel, peak: leftPeak,
                label: NSLocalizedString("vu_meter.left", comment: "Left channel VU meter"))
      x += Self.meterWidth + Self.meterSpacing
      drawMeter(x: x, bottom: meterBottom, height: meterHeight, level: rightLevel, peak: rightPeak,
                label: NSLocalizedString("vu_meter.right", comment: "Right channel VU meter"))
    } else {
      drawMeter(x: x, bottom: meterBottom, height: meterHeight, level: leftLevel, peak: leftPeak,
                label: NSLocalizedString("vu_meter.mono", comment: "Mono VU meter"))
    }
  }

  private func drawMeter(x: CGFloat, bottom: CGFloat, height: CGFloat, level: CGFloat, peak: CGFloat, label: String) {
    let track = NSRect(x: x, y: bottom, width: Self.meterWidth, height: height)
    NSColor.white.withAlphaComponent(0.12).setFill()
    NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).fill()

    let fillHeight = height * min(max(level, 0), 1)
    if fillHeight > 0 {
      let fill = NSRect(x: x, y: bottom, width: Self.meterWidth, height: fillHeight)
      color(forLevel: level).setFill()
      NSBezierPath(roundedRect: fill, xRadius: 2, yRadius: 2).fill()
    }

    if peak > 0.01 {
      let peakY = bottom + height * min(max(peak, 0), 1)
      NSColor.white.withAlphaComponent(0.9).setFill()
      NSRect(x: x, y: peakY - 1, width: Self.meterWidth, height: 2).fill()
    }

    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium),
      .foregroundColor: NSColor.white.withAlphaComponent(0.85)
    ]
    let text = NSAttributedString(string: label, attributes: attributes)
    let textSize = text.size()
    text.draw(at: NSPoint(x: x + (Self.meterWidth - textSize.width) / 2, y: Self.verticalPadding - 2))
  }

  private func color(forLevel level: CGFloat) -> NSColor {
    if level >= 0.9 {
      return NSColor.systemRed
    }
    if level >= 0.7 {
      return NSColor.systemYellow
    }
    return NSColor.systemGreen
  }
}

/// Instantaneous audio levels used by `VUMeterView`.
struct VUMeterLevels {
  var left: CGFloat = 0
  var right: CGFloat = 0
  var leftPeak: CGFloat = 0
  var rightPeak: CGFloat = 0

  /// Maps a dBFS value onto a 0...1 meter range with a -60 dB floor.
  static func normalize(_ db: Double) -> CGFloat {
    guard db.isFinite else { return 0 }
    let floor = -60.0
    if db <= floor { return 0 }
    if db >= 0 { return 1 }
    return CGFloat((db - floor) / -floor)
  }
}
