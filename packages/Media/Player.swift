#if os(iOS)
  import AVFoundation
  import MediaPlayer
  @MainActor final class Player: NSObject, ObservableObject {
    var audio: AVAudioPlayer?
    let speech = AVSpeechSynthesizer()
    @Published var rate: Float = 1
    @Published var loop = false
    var timer: Timer?
    var recorder: AVAudioRecorder?
    @Published var recording = false
    @Published var clip: URL?
    @Published var paused = false
    var step: ((Int) -> Void)?

    var repeatCount = 1
    override init() {
      super.init()
      let center = NotificationCenter.default
      center.addObserver(
        self, selector: #selector(interruption), name: AVAudioSession.interruptionNotification,
        object: nil)
      center.addObserver(
        self, selector: #selector(route), name: AVAudioSession.routeChangeNotification, object: nil)
      let remote = MPRemoteCommandCenter.shared()
      remote.pauseCommand.addTarget { [weak self] _ in
        Task { @MainActor in self?.pause() }
        return .success
      }
      remote.playCommand.addTarget { [weak self] _ in
        Task { @MainActor in self?.resume() }
        return .success
      }
      remote.nextTrackCommand.addTarget { [weak self] _ in
        Task { @MainActor in self?.step?(1) }
        return .success
      }
      remote.previousTrackCommand.addTarget { [weak self] _ in
        Task { @MainActor in self?.step?(-1) }
        return .success
      }
    }
    @objc func interruption(_ n: Notification) {
      if n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        == AVAudioSession.InterruptionType.began.rawValue
      {
        pause()
      }
    }
    @objc func route(_ n: Notification) {
      if n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
      {
        pause()
      }
    }
    func pause() {
      paused = true
      audio?.pause()
      speech.pauseSpeaking(at: .immediate)
      finish()
      MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] = 0
    }
    func resume() {
      guard paused else { return }
      try? AVAudioSession.sharedInstance().setActive(true)
      paused = false
      if speech.isPaused { speech.continueSpeaking() } else { audio?.play() }
      MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] = rate
    }
    func begin(_ url: URL) async throws {
      stop()
      guard await AVAudioApplication.requestRecordPermission() else {
        throw Invalid("未授权麦克风，可继续听写和自评")
      }
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playAndRecord, options: [.defaultToSpeaker])
      try session.setActive(true)
      let r = try AVAudioRecorder(
        url: url,
        settings: [
          AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24000, AVNumberOfChannelsKey: 1,
        ])
      try check(r.record(), "录音启动失败")
      recorder = r
      recording = true
      clip = url
    }
    func finish() {
      recorder?.stop()
      recorder = nil
      recording = false
    }

    func stop() {
      finish()
      MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
      paused = false
      timer?.invalidate()
      audio?.stop()
      audio = nil
      speech.stopSpeaking(at: .immediate)
    }
    func play(_ data: Data?, _ line: Line, times: Int = 1) throws {
      stop()
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .spokenAudio)
      try session.setActive(true)
      guard let data else {
        for _ in 0..<times {
          let u = AVSpeechUtterance(string: line.text)
          u.voice = AVSpeechSynthesisVoice(language: "en-US")
          u.rate = 0.45 * rate
          speech.speak(u)
        }
        return
      }
      repeatCount = times
      let a = try AVAudioPlayer(data: data)
      audio = a
      a.enableRate = true
      a.rate = rate
      let start = Double(line.startMs ?? 0) / 1000
      let end = line.endMs.map { Double($0) / 1000 } ?? a.duration
      a.currentTime = start
      try check(a.play(), "无法播放")
      MPNowPlayingInfoCenter.default().nowPlayingInfo = [
        MPMediaItemPropertyTitle: "EnglishLex · 精听",
        MPMediaItemPropertyPlaybackDuration: end - start,
        MPNowPlayingInfoPropertyPlaybackRate: rate,
      ]
      timer = Timer(timeInterval: 0.025, repeats: true) { [weak self] t in
        MainActor.assumeIsolated {
          guard let self, !self.paused else { return }
          if a.currentTime >= end || !a.isPlaying {
            if self.loop || self.repeatCount > 1 {
              self.repeatCount -= 1
              a.currentTime = start
              a.play()
            } else {
              t.invalidate()
              a.pause()
              MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            }
          }
        }
      }
      if let timer { RunLoop.main.add(timer, forMode: .common) }
    }
  }
#endif
