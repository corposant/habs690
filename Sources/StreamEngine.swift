import Foundation
import AVFoundation
import AudioToolbox

// MARK: - Native stream engine
//
// Downloads the AAC stream itself, decodes it, and plays it through
// AVAudioEngine. Because the decoded audio passes through our own hands, the
// spectrum analyzer always has something to read (AVPlayer keeps live-stream
// audio to itself).

let streamPropertyProc: AudioFileStream_PropertyListenerProc = { clientData, _, propertyID, _ in
    let engine = Unmanaged<StreamEngine>.fromOpaque(clientData).takeUnretainedValue()
    engine.handleProperty(propertyID)
}
let streamPacketsProc: AudioFileStream_PacketsProc = { clientData, numberBytes, numberPackets, inputData, packetDescriptions in
    let engine = Unmanaged<StreamEngine>.fromOpaque(clientData).takeUnretainedValue()
    engine.handlePackets(numberBytes, numberPackets, inputData, packetDescriptions)
}

final class StreamEngine: NSObject, URLSessionDataDelegate {
    enum State {
        case buffering
        case playing
        case failed(String, Bool)   // reason, had it produced any audio?
    }

    // Main-thread side
    var onState: ((State) -> Void)?
    private(set) var active = false
    private(set) var formatInfo = "no format yet"
    var volume: Float = 0.8 { didSet { node.volume = volume } }
    private var mainRun = 0

    private let analyzer: SpectrumAnalyzer
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let queue = DispatchQueue(label: "local.gadget.just690.stream")

    // Everything below is only touched on `queue`.
    private var run = 0
    private var dead = true
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var streamID: AudioFileStreamID?
    private var converter: AVAudioConverter?
    private var srcFormat: AVAudioFormat?
    private var pcmFormat: AVAudioFormat?
    private var tapInstalled = false
    private var scheduledFrames: Int64 = 0
    private var waiting = true
    private var userPaused = false
    private var prebuffer = 1.0
    private var producedAudio = false
    private var convertErrors = 0
    private var startedAt = Date()
    private var lastDataAt = Date()
    private var timer: DispatchSourceTimer?

    init(analyzer: SpectrumAnalyzer) {
        self.analyzer = analyzer
        super.init()
        engine.attach(node)
    }

    // MARK: Control (call on the main thread)

    func start(url: URL) {
        mainRun += 1
        let r = mainRun
        active = true
        queue.async { [weak self] in
            guard let self = self else { return }
            self.run = r
            self.begin(url: url)
        }
    }

    func stop() {
        mainRun += 1
        let r = mainRun
        active = false
        queue.async { [weak self] in
            guard let self = self else { return }
            self.run = r
            self.cleanup()
        }
    }

    func pause() {
        queue.async { [weak self] in
            guard let self = self, !self.dead else { return }
            self.userPaused = true
            self.node.pause()
        }
    }

    func resume() {
        queue.async { [weak self] in
            guard let self = self, !self.dead else { return }
            self.userPaused = false
            if self.waiting { self.maybeStartPlayback() } else { self.node.play() }
        }
    }

    // MARK: Internals (on `queue`)

    private func notify(_ state: State) {
        let r = run
        DispatchQueue.main.async { [weak self] in
            guard let self = self, r == self.mainRun else { return }
            if case .failed = state { self.active = false }
            self.onState?(state)
        }
    }

    private func begin(url: URL) {
        cleanup()
        dead = false
        waiting = true
        userPaused = false
        prebuffer = 1.0
        producedAudio = false
        convertErrors = 0
        scheduledFrames = 0
        startedAt = Date()
        lastDataAt = Date()

        var id: AudioFileStreamID?
        let me = Unmanaged.passUnretained(self).toOpaque()
        let err = AudioFileStreamOpen(me, streamPropertyProc, streamPacketsProc, kAudioFileAAC_ADTSType, &id)
        guard err == noErr, let sid = id else {
            fail("could not open stream parser (\(err))")
            return
        }
        streamID = sid

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        let opq = OperationQueue()
        opq.maxConcurrentOperationCount = 1
        opq.underlyingQueue = queue
        let s = URLSession(configuration: cfg, delegate: self, delegateQueue: opq)
        session = s
        let t = s.dataTask(with: url)
        task = t
        t.resume()

        let tm = DispatchSource.makeTimerSource(queue: queue)
        tm.schedule(deadline: .now() + 0.5, repeating: 0.5, leeway: .milliseconds(100))
        tm.setEventHandler { [weak self] in self?.housekeeping() }
        tm.resume()
        timer = tm

        notify(.buffering)
    }

    private func cleanup() {
        dead = true
        timer?.cancel()
        timer = nil
        task?.cancel()
        task = nil
        session?.invalidateAndCancel()
        session = nil
        if let id = streamID {
            AudioFileStreamClose(id)
            streamID = nil
        }
        node.stop()
        if tapInstalled {
            node.removeTap(onBus: 0)
            tapInstalled = false
        }
        if engine.isRunning { engine.stop() }
        converter = nil
        srcFormat = nil
        pcmFormat = nil
    }

    private func fail(_ reason: String) {
        guard !dead else { return }
        dead = true
        let had = producedAudio
        let r = run
        // Clean up on a later turn of the queue: we may be inside a parser
        // callback right now, and the parser can't be closed from within itself.
        queue.async { [weak self] in
            guard let self = self, self.run == r else { return }
            self.cleanup()
        }
        notify(.failed(reason, had))
    }

    private func housekeeping() {
        guard !dead else { return }
        let now = Date()
        if now.timeIntervalSince(lastDataAt) > 12 {
            fail("no data from the station for 12 s")
            return
        }
        if !producedAudio && now.timeIntervalSince(startedAt) > 10 {
            fail("no decodable audio after 10 s")
            return
        }
        // macOS stops the engine when the sound output changes to one with a
        // different format (headphones plugged in, AirPods connected). It
        // doesn't restart itself, so reconnect.
        if producedAudio && !engine.isRunning {
            fail("the sound output changed")
            return
        }
        // Ran out of buffered audio? Stop, rebuild a cushion, then carry on.
        if !waiting, !userPaused, let pcm = pcmFormat,
           let rt = node.lastRenderTime, rt.isSampleTimeValid,
           let pt = node.playerTime(forNodeTime: rt) {
            if scheduledFrames - pt.sampleTime < Int64(pcm.sampleRate * 0.05) {
                node.stop()
                scheduledFrames = 0
                waiting = true
                prebuffer = 2.0
                notify(.buffering)
            }
        }
    }

    private func maybeStartPlayback() {
        guard waiting, !userPaused, let pcm = pcmFormat else { return }
        if Double(scheduledFrames) / pcm.sampleRate >= prebuffer {
            node.play()
            waiting = false
            notify(.playing)
        }
    }

    // MARK: URLSession

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard !dead, dataTask === task else { completionHandler(.cancel); return }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            completionHandler(.cancel)
            fail("station answered HTTP \(http.statusCode)")
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !dead, dataTask === task, let id = streamID, !data.isEmpty else { return }
        lastDataAt = Date()
        let err: OSStatus = data.withUnsafeBytes { raw in
            AudioFileStreamParseBytes(id, UInt32(raw.count), raw.baseAddress, [])
        }
        if err != noErr { fail("stream parse error (\(err))") }
    }

    func urlSession(_ session: URLSession, task finished: URLSessionTask, didCompleteWithError error: Error?) {
        guard !dead, finished === task else { return }
        fail(error?.localizedDescription ?? "the station closed the stream")
    }

    // MARK: Parsing and decoding

    func handleProperty(_ propertyID: AudioFileStreamPropertyID) {
        guard !dead, propertyID == kAudioFileStreamProperty_ReadyToProducePackets else { return }
        setupFormat()
    }

    private func setupFormat() {
        guard let id = streamID, converter == nil else { return }

        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioFileStreamGetProperty(id, kAudioFileStreamProperty_DataFormat, &size, &asbd) == noErr else {
            fail("could not read the stream's audio format")
            return
        }

        // HE-AAC streams announce themselves as plain AAC at half the sample
        // rate; the format list carries the real (better-sounding) layer.
        var isHE = false
        var listSize: UInt32 = 0
        if AudioFileStreamGetPropertyInfo(id, kAudioFileStreamProperty_FormatList, &listSize, nil) == noErr,
           listSize > 0 {
            let n = Int(listSize) / MemoryLayout<AudioFormatListItem>.size
            var items = [AudioFormatListItem](repeating: AudioFormatListItem(), count: n)
            if n > 0, AudioFileStreamGetProperty(id, kAudioFileStreamProperty_FormatList, &listSize, &items) == noErr {
                for item in items {
                    let fid = item.mASBD.mFormatID
                    if fid == kAudioFormatMPEG4AAC_HE || fid == kAudioFormatMPEG4AAC_HE_V2 {
                        asbd = item.mASBD
                        isHE = true
                        break
                    }
                }
            }
        }

        guard asbd.mSampleRate > 0, asbd.mChannelsPerFrame > 0,
              let src = AVAudioFormat(streamDescription: &asbd),
              let pcm = AVAudioFormat(standardFormatWithSampleRate: asbd.mSampleRate,
                                      channels: AVAudioChannelCount(asbd.mChannelsPerFrame)),
              let conv = AVAudioConverter(from: src, to: pcm) else {
            fail("could not set up the AAC decoder")
            return
        }

        if !isHE {
            var cookieSize: UInt32 = 0
            if AudioFileStreamGetPropertyInfo(id, kAudioFileStreamProperty_MagicCookieData, &cookieSize, nil) == noErr,
               cookieSize > 0 {
                var cookie = [UInt8](repeating: 0, count: Int(cookieSize))
                if AudioFileStreamGetProperty(id, kAudioFileStreamProperty_MagicCookieData, &cookieSize, &cookie) == noErr {
                    conv.magicCookie = Data(cookie)
                }
            }
        }

        srcFormat = src
        pcmFormat = pcm
        converter = conv

        engine.connect(node, to: engine.mainMixerNode, format: pcm)
        let analyzer = self.analyzer
        node.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
            guard let channels = buffer.floatChannelData else { return }
            analyzer.process(channels[0], count: Int(buffer.frameLength),
                             sampleRate: Float(buffer.format.sampleRate))
        }
        tapInstalled = true
        engine.prepare()
        do {
            try engine.start()
        } catch {
            fail("audio engine would not start: \(error.localizedDescription)")
            return
        }
        node.volume = volume

        let info = "\(isHE ? "HE-AAC" : "AAC") \(Int(asbd.mSampleRate)) Hz \(asbd.mChannelsPerFrame)ch"
        DispatchQueue.main.async { [weak self] in self?.formatInfo = info }
    }

    func handlePackets(_ numberBytes: UInt32, _ numberPackets: UInt32, _ inputData: UnsafeRawPointer,
                       _ descriptions: UnsafeMutablePointer<AudioStreamPacketDescription>?) {
        guard !dead, numberBytes > 0, numberPackets > 0,
              let conv = converter, let src = srcFormat, let pcm = pcmFormat,
              let descs = descriptions else { return }

        let compressed = AVAudioCompressedBuffer(format: src,
                                                 packetCapacity: AVAudioPacketCount(numberPackets),
                                                 maximumPacketSize: Int(numberBytes))
        guard compressed.byteCapacity >= numberBytes, let dst = compressed.packetDescriptions else { return }
        compressed.data.copyMemory(from: inputData, byteCount: Int(numberBytes))
        for i in 0..<Int(numberPackets) { dst[i] = descs[i] }
        compressed.byteLength = numberBytes
        compressed.packetCount = AVAudioPacketCount(numberPackets)

        let capacity = AVAudioFrameCount(Int(numberPackets) * 2048 + 2048)
        guard let out = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: capacity) else { return }

        var fed = false
        var convError: NSError?
        let status = conv.convert(to: out, error: &convError) { _, outStatus in
            if fed {
                outStatus.pointee = .noDataNow
                return nil
            }
            fed = true
            outStatus.pointee = .haveData
            return compressed
        }

        if status == .error {
            convertErrors += 1
            if convertErrors > 20 && !producedAudio {
                fail("decode error: \(convError?.localizedDescription ?? "unknown")")
            }
            return
        }
        convertErrors = 0
        guard out.frameLength > 0 else { return }

        node.scheduleBuffer(out, completionHandler: nil)
        scheduledFrames += Int64(out.frameLength)
        producedAudio = true
        maybeStartPlayback()
    }
}
