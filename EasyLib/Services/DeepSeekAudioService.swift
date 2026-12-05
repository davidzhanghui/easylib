import AVFoundation
import Foundation
import Observation

enum DeepSeekAudioError: LocalizedError {
    case missingAPIKey
    case invalidEndpoint
    case microphonePermissionDenied
    case emptyAudio
    case audioTooLarge
    case httpError(Int, String)
    case emptyTranscript

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "未配置 DeepSeek Tools API Key，请先在「模型配置 → DeepSeek 增强工具」中填写"
        case .invalidEndpoint:
            return "DeepSeek Base URL 无效"
        case .microphonePermissionDenied:
            return "请在系统设置中允许 EasyLib 访问麦克风"
        case .emptyAudio:
            return "未录制到有效音频"
        case .audioTooLarge:
            return "音频文件超过 8 MiB 上限，请分段录制"
        case .httpError(let code, let msg):
            let clean = msg.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? "DeepSeek 语音接口错误（HTTP \(code)）" : "HTTP \(code)：\(clean)"
        case .emptyTranscript:
            return "未能识别出有效语音内容"
        }
    }
}

@Observable
final class DeepSeekAudioService: NSObject, AVAudioPlayerDelegate {
    // MARK: - TTS State
    private(set) var loadingTTSMessageID: UUID?
    private(set) var playingTTSMessageID: UUID?
    private(set) var ttsErrorMessage: String?

    // MARK: - ASR State
    private(set) var isRecordingASR = false
    private(set) var isTranscribingASR = false
    private(set) var asrElapsedSeconds = 0
    private(set) var asrErrorMessage: String?

    private var audioPlayer: AVAudioPlayer?
    private var streamEngine: AVAudioEngine?
    private var streamPlayerNode: AVAudioPlayerNode?
    private var streamPlaybackSessionID = UUID()
    private var streamScheduledBuffers = 0
    private var streamNetworkFinished = false
    private var ttsTask: Task<Void, Never>?
    private var cacheCleanupTask: Task<Void, Never>?

    private var audioRecorder: AVAudioRecorder?
    private var recordingFileURL: URL?
    private var asrTimer: Timer?
    private var asrUploadTask: Task<String?, Never>?

    static let maxASRSeconds = 118
    static let maxASRBytes = 8 * 1024 * 1024
    static let maxTTSBillingChars = 9_600
    static let ttsCacheTTLSeconds: TimeInterval = 30 * 60 // 30 minutes
    static let ttsPCMSampleRate: Double = 24_000
    private static let ttsStreamChunkBytes = 12_000 // 0.25s at 24kHz 16-bit mono PCM

    // MARK: - Endpoint & Request Builders (Testable)

    static func normalizedRootBase(_ baseURL: String) -> String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let noSlash = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        let root = noSlash.hasSuffix("/v1") ? String(noSlash.dropLast(3)) : noSlash
        return root.isEmpty ? "https://api.deepseek.com" : root
    }

    /// Truncates text to fit DeepSeek TTS's 10,000 billing-char limit (CJK/non-ASCII = 2, ASCII = 1) and < 64 KiB JSON body.
    static func truncateForTTS(_ raw: String, maxBillingChars: Int = maxTTSBillingChars) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }
        var billing = 0
        var utf8Bytes = 0
        var endIdx = cleaned.startIndex
        for idx in cleaned.indices {
            let ch = cleaned[idx]
            let chCost = ch.unicodeScalars.reduce(0) { $0 + ($1.value > 0x7F ? 2 : 1) }
            let chBytes = String(ch).utf8.count
            if billing + chCost > maxBillingChars || utf8Bytes + chBytes > 56_000 {
                break
            }
            billing += chCost
            utf8Bytes += chBytes
            endIdx = cleaned.index(after: idx)
        }
        return String(cleaned[..<endIdx])
    }

    static func buildTTSRequest(
        text: String,
        voice: DeepSeekTTSVoice,
        apiKey: String,
        baseURL: String,
        format: String = "pcm"
    ) throws -> URLRequest {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw DeepSeekAudioError.missingAPIKey }
        let root = normalizedRootBase(baseURL)
        guard let url = URL(string: "\(root)/v1/tools/tts") else {
            throw DeepSeekAudioError.invalidEndpoint
        }

        let safeText = truncateForTTS(text)
        guard !safeText.isEmpty else { throw DeepSeekAudioError.emptyAudio }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 90)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "text": safeText,
            "voice_id": voice.rawValue,
            "format": format,
            "filter_markdown": true
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    /// Wraps raw 24 kHz 16-bit signed LE mono PCM bytes in a standard 44-byte RIFF/WAVE header for local caching.
    static func makeWAVData(fromPCM24kMono pcmData: Data) -> Data {
        let sampleRate: UInt32 = 24_000
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate: UInt32 = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign: UInt16 = channels * (bitsPerSample / 8)
        let dataSize = UInt32(pcmData.count)
        let chunkSize = 36 &+ dataSize

        var wav = Data(capacity: 44 + pcmData.count)
        wav.append(contentsOf: "RIFF".utf8)
        wav.append(withUnsafeBytes(of: chunkSize.littleEndian) { Data($0) })
        wav.append(contentsOf: "WAVE".utf8)
        wav.append(contentsOf: "fmt ".utf8)
        wav.append(withUnsafeBytes(of: UInt32(16).littleEndian) { Data($0) }) // Subchunk1Size
        wav.append(withUnsafeBytes(of: UInt16(1).littleEndian) { Data($0) })  // AudioFormat = PCM
        wav.append(withUnsafeBytes(of: channels.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: sampleRate.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: byteRate.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: blockAlign.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: bitsPerSample.littleEndian) { Data($0) })
        wav.append(contentsOf: "data".utf8)
        wav.append(withUnsafeBytes(of: dataSize.littleEndian) { Data($0) })
        wav.append(pcmData)
        return wav
    }

    /// Removes cached TTS audio files older than `ttl` (default 30 minutes).
    @discardableResult
    static func purgeExpiredTTSCache(
        in directory: URL,
        ttl: TimeInterval = ttsCacheTTLSeconds,
        now: Date = Date()
    ) -> Int {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey]
        ) else {
            return 0
        }
        var removed = 0
        for url in urls where url.pathExtension.lowercased() == "wav" {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
            let fileDate = values?.contentModificationDate ?? values?.creationDate
            if let fileDate, now.timeIntervalSince(fileDate) >= ttl {
                try? FileManager.default.removeItem(at: url)
                removed += 1
            }
        }
        return removed
    }

    @discardableResult
    static func clearAllTTSCache(in directory: URL) -> Int {
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return 0
        }
        var removed = 0
        for url in urls where url.pathExtension.lowercased() == "wav" {
            try? FileManager.default.removeItem(at: url)
            removed += 1
        }
        return removed
    }

    static func buildASRMultipartRequest(
        wavData: Data,
        fileName: String = "speech.wav",
        apiKey: String,
        baseURL: String
    ) throws -> URLRequest {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw DeepSeekAudioError.missingAPIKey }
        guard !wavData.isEmpty else { throw DeepSeekAudioError.emptyAudio }
        guard wavData.count <= maxASRBytes else { throw DeepSeekAudioError.audioTooLarge }

        let root = normalizedRootBase(baseURL)
        guard let url = URL(string: "\(root)/v1/tools/asr") else {
            throw DeepSeekAudioError.invalidEndpoint
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\n".utf8))
        body.append(Data("Content-Type: audio/wav\r\n\r\n".utf8))
        body.append(wavData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        return req
    }

    // MARK: - Streaming PCM TTS Playback & 30-Min Local Caching

    @MainActor
    func toggleSpeak(
        messageID: UUID,
        text: String,
        voice: DeepSeekTTSVoice,
        apiKey: String?,
        baseURL: String,
        cacheDirectory: URL,
        onError: @escaping (String) -> Void
    ) {
        // Always sweep expired (>30 min) cached audio first
        Self.purgeExpiredTTSCache(in: cacheDirectory)

        // Tap again on currently playing/loading message -> stop immediately
        if playingTTSMessageID == messageID || loadingTTSMessageID == messageID {
            stopTTS()
            return
        }

        stopTTS()
        ttsErrorMessage = nil

        let cacheURL = cacheDirectory.appendingPathComponent("\(messageID.uuidString)_\(voice.rawValue).wav")
        if FileManager.default.fileExists(atPath: cacheURL.path),
           let cachedData = try? Data(contentsOf: cacheURL),
           cachedData.count > 44 {
            playWAVData(cachedData, for: messageID, onError: onError)
            return
        }

        guard let apiKey, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            let msg = DeepSeekAudioError.missingAPIKey.localizedDescription
            ttsErrorMessage = msg
            onError(msg)
            return
        }

        let sessionID = UUID()
        streamPlaybackSessionID = sessionID
        streamScheduledBuffers = 0
        streamNetworkFinished = false
        loadingTTSMessageID = messageID

        ttsTask = Task {
            do {
                let req = try Self.buildTTSRequest(
                    text: text,
                    voice: voice,
                    apiKey: apiKey,
                    baseURL: baseURL,
                    format: "pcm"
                )
                let (bytes, resp) = try await URLSession.shared.bytes(for: req)
                if Task.isCancelled { return }

                guard let http = resp as? HTTPURLResponse else {
                    throw DeepSeekAudioError.emptyAudio
                }
                guard (200...299).contains(http.statusCode) else {
                    var errData = Data()
                    for try await b in bytes {
                        errData.append(b)
                        if errData.count > 4096 { break }
                    }
                    throw DeepSeekAudioError.httpError(http.statusCode, LLMChatService.extractAPIErrorMessage(from: errData))
                }

                let pcmFormat = try await MainActor.run { () -> AVAudioFormat in
                    try self.prepareStreamingAudioEngine()
                }

                var fullPCM = Data()
                var pendingChunk = Data()
                pendingChunk.reserveCapacity(Self.ttsStreamChunkBytes + 64)
                var hasStartedPlayback = false

                for try await byte in bytes {
                    if Task.isCancelled { return }
                    pendingChunk.append(byte)
                    if pendingChunk.count >= Self.ttsStreamChunkBytes {
                        let evenCount = (pendingChunk.count / 2) * 2
                        let slice = Data(pendingChunk.prefix(evenCount))
                        pendingChunk = Data(pendingChunk.dropFirst(evenCount))
                        fullPCM.append(slice)

                        await MainActor.run {
                            guard self.streamPlaybackSessionID == sessionID else { return }
                            self.enqueuePCMChunk(slice, format: pcmFormat, sessionID: sessionID, messageID: messageID)
                            if !hasStartedPlayback {
                                hasStartedPlayback = true
                                self.loadingTTSMessageID = nil
                                self.playingTTSMessageID = messageID
                            }
                        }
                    }
                }

                if Task.isCancelled { return }

                // Flush trailing aligned samples
                let trailingEven = (pendingChunk.count / 2) * 2
                if trailingEven > 0 {
                    let tailSlice = Data(pendingChunk.prefix(trailingEven))
                    fullPCM.append(tailSlice)
                    await MainActor.run {
                        guard self.streamPlaybackSessionID == sessionID else { return }
                        self.enqueuePCMChunk(tailSlice, format: pcmFormat, sessionID: sessionID, messageID: messageID)
                        if !hasStartedPlayback {
                            hasStartedPlayback = true
                            self.loadingTTSMessageID = nil
                            self.playingTTSMessageID = messageID
                        }
                    }
                }

                guard fullPCM.count >= 64 else {
                    throw DeepSeekAudioError.emptyAudio
                }

                // Cache complete audio as WAV (auto-purged after 30 minutes)
                try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
                let wavData = Self.makeWAVData(fromPCM24kMono: fullPCM)
                try? wavData.write(to: cacheURL, options: .atomic)

                await MainActor.run {
                    guard self.streamPlaybackSessionID == sessionID else { return }
                    self.streamNetworkFinished = true
                    self.scheduleDeferredCachePurge(in: cacheDirectory)
                    if self.streamScheduledBuffers <= 0 {
                        self.teardownStreamingEngine()
                        self.loadingTTSMessageID = nil
                        self.playingTTSMessageID = nil
                    }
                }
            } catch is CancellationError {
                await MainActor.run {
                    if self.streamPlaybackSessionID == sessionID {
                        self.stopTTS()
                    }
                }
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                await MainActor.run {
                    if self.streamPlaybackSessionID == sessionID {
                        self.stopTTS()
                    }
                }
            } catch {
                await MainActor.run {
                    guard self.streamPlaybackSessionID == sessionID else { return }
                    self.teardownStreamingEngine()
                    self.loadingTTSMessageID = nil
                    self.playingTTSMessageID = nil
                    self.ttsErrorMessage = error.localizedDescription
                    onError(error.localizedDescription)
                }
            }
        }
    }

    @MainActor
    private func prepareStreamingAudioEngine() throws -> AVAudioFormat {
        teardownStreamingEngine()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [.duckOthers])
        try session.setActive(true)

        guard let format = AVAudioFormat(standardFormatWithSampleRate: Self.ttsPCMSampleRate, channels: 1) else {
            throw DeepSeekAudioError.emptyAudio
        }
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.prepare()
        try engine.start()
        node.play()

        streamEngine = engine
        streamPlayerNode = node
        return format
    }

    @MainActor
    private func enqueuePCMChunk(_ pcmChunk: Data, format: AVAudioFormat, sessionID: UUID, messageID: UUID) {
        guard let node = streamPlayerNode else { return }
        let frameCount = AVAudioFrameCount(pcmChunk.count / 2)
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0] else {
            return
        }
        buffer.frameLength = frameCount
        pcmChunk.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            let scale: Float = 1.0 / 32768.0
            for i in 0..<Int(frameCount) {
                channel[i] = Float(Int16(littleEndian: samples[i])) * scale
            }
        }

        streamScheduledBuffers += 1
        node.scheduleBuffer(buffer) { [weak self] in
            Task { @MainActor in
                guard let self, self.streamPlaybackSessionID == sessionID else { return }
                self.streamScheduledBuffers = max(0, self.streamScheduledBuffers - 1)
                if self.streamNetworkFinished && self.streamScheduledBuffers == 0 {
                    self.teardownStreamingEngine()
                    if self.playingTTSMessageID == messageID {
                        self.playingTTSMessageID = nil
                    }
                }
            }
        }
        if !node.isPlaying {
            node.play()
        }
    }

    @MainActor
    private func teardownStreamingEngine() {
        streamPlayerNode?.stop()
        streamEngine?.stop()
        streamPlayerNode = nil
        streamEngine = nil
        streamScheduledBuffers = 0
        streamNetworkFinished = false
    }

    @MainActor
    private func scheduleDeferredCachePurge(in directory: URL) {
        cacheCleanupTask?.cancel()
        cacheCleanupTask = Task {
            try? await Task.sleep(for: .seconds(Self.ttsCacheTTLSeconds + 2))
            if Task.isCancelled { return }
            Self.purgeExpiredTTSCache(in: directory)
        }
    }

    @MainActor
    func stopTTS() {
        streamPlaybackSessionID = UUID()
        ttsTask?.cancel()
        ttsTask = nil
        teardownStreamingEngine()
        audioPlayer?.stop()
        audioPlayer = nil
        loadingTTSMessageID = nil
        playingTTSMessageID = nil
    }

    @MainActor
    private func playWAVData(_ data: Data, for messageID: UUID, onError: (String) -> Void) {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.duckOthers])
            try session.setActive(true)

            let player = try AVAudioPlayer(data: data)
            player.delegate = self
            player.prepareToPlay()
            player.play()
            audioPlayer = player
            playingTTSMessageID = messageID
        } catch {
            playingTTSMessageID = nil
            ttsErrorMessage = "音频播放失败：\(error.localizedDescription)"
            onError(ttsErrorMessage!)
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            self.playingTTSMessageID = nil
            self.audioPlayer = nil
        }
    }

    // MARK: - DeepSeek ASR Recording (16kHz 16-bit Mono PCM WAV) & Upload

    @MainActor
    func startASRRecording(onAutoLimitReached: @escaping () -> Void) async -> Bool {
        stopTTS()
        asrErrorMessage = nil

        let granted: Bool = await withCheckedContinuation { cont in
            AVAudioApplication.requestRecordPermission { ok in
                cont.resume(returning: ok)
            }
        }
        guard granted else {
            asrErrorMessage = DeepSeekAudioError.microphonePermissionDenied.localizedDescription
            return false
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)

            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("deepseek_asr_\(UUID().uuidString).wav")

            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatLinearPCM),
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsFloatKey: false
            ]

            let recorder = try AVAudioRecorder(url: tempURL, settings: settings)
            recorder.prepareToRecord()
            guard recorder.record() else {
                asrErrorMessage = "无法启动麦克风录音"
                return false
            }

            audioRecorder = recorder
            recordingFileURL = tempURL
            isRecordingASR = true
            asrElapsedSeconds = 0

            asrTimer?.invalidate()
            asrTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.isRecordingASR else { return }
                    self.asrElapsedSeconds += 1
                    if self.asrElapsedSeconds >= Self.maxASRSeconds {
                        onAutoLimitReached()
                    }
                }
            }
            return true
        } catch {
            asrErrorMessage = "录音启动失败：\(error.localizedDescription)"
            return false
        }
    }

    @MainActor
    func cancelASRRecording() {
        asrTimer?.invalidate()
        asrTimer = nil
        asrUploadTask?.cancel()
        asrUploadTask = nil
        audioRecorder?.stop()
        audioRecorder = nil
        if let url = recordingFileURL {
            try? FileManager.default.removeItem(at: url)
            recordingFileURL = nil
        }
        isRecordingASR = false
        isTranscribingASR = false
        asrElapsedSeconds = 0
    }

    @MainActor
    func stopAndTranscribeASR(
        apiKey: String?,
        baseURL: String,
        onResult: @escaping (String) -> Void,
        onError: @escaping (String) -> Void
    ) {
        asrTimer?.invalidate()
        asrTimer = nil
        audioRecorder?.stop()
        audioRecorder = nil
        isRecordingASR = false

        guard let fileURL = recordingFileURL else {
            onError(DeepSeekAudioError.emptyAudio.localizedDescription)
            return
        }
        recordingFileURL = nil

        guard let apiKey, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            try? FileManager.default.removeItem(at: fileURL)
            let err = DeepSeekAudioError.missingAPIKey.localizedDescription
            asrErrorMessage = err
            onError(err)
            return
        }

        isTranscribingASR = true
        asrUploadTask = Task {
            defer {
                try? FileManager.default.removeItem(at: fileURL)
            }
            do {
                let wavData = try Data(contentsOf: fileURL)
                let req = try Self.buildASRMultipartRequest(wavData: wavData, apiKey: apiKey, baseURL: baseURL)
                let (data, resp) = try await URLSession.shared.data(for: req)
                if Task.isCancelled { return nil }
                guard let http = resp as? HTTPURLResponse else {
                    throw DeepSeekAudioError.emptyTranscript
                }
                guard (200...299).contains(http.statusCode) else {
                    throw DeepSeekAudioError.httpError(http.statusCode, LLMChatService.extractAPIErrorMessage(from: data))
                }
                guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let text = (obj["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty else {
                    throw DeepSeekAudioError.emptyTranscript
                }
                await MainActor.run {
                    self.isTranscribingASR = false
                    self.asrUploadTask = nil
                    onResult(text)
                }
                return text
            } catch is CancellationError {
                await MainActor.run {
                    self.isTranscribingASR = false
                    self.asrUploadTask = nil
                }
                return nil
            } catch {
                await MainActor.run {
                    self.isTranscribingASR = false
                    self.asrUploadTask = nil
                    self.asrErrorMessage = error.localizedDescription
                    onError(error.localizedDescription)
                }
                return nil
            }
        }
    }

    @MainActor
    func clearASRError() {
        asrErrorMessage = nil
    }
}
