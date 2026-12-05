import AVFoundation
import Foundation
import Observation
import Speech

enum SpeechLanguage: String, CaseIterable, Identifiable {
    case zhCN = "zh-CN"
    case enUS = "en-US"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .zhCN: return "中文"
        case .enUS: return "EN"
        }
    }

    var locale: Locale {
        Locale(identifier: rawValue)
    }
}

@MainActor
@Observable
final class SpeechRecognizerService {
    private(set) var isRecording = false
    private(set) var liveTranscript = ""
    private(set) var audioLevel: Float = 0
    private(set) var elapsedSeconds: Int = 0
    private(set) var errorMessage: String?
    private(set) var permissionDenied = false

    var language: SpeechLanguage = .zhCN

    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var timerTask: Task<Void, Never>?

    private var baseText = ""
    private var onTextUpdate: ((String) -> Void)?

    func clearError() {
        errorMessage = nil
        permissionDenied = false
    }

    /// Starts live speech-to-text recognition, appending recognized text onto `existingText`.
    func startRecording(existingText: String, onTextUpdate: @escaping (String) -> Void) async {
        if isRecording {
            stopRecording()
            return
        }

        errorMessage = nil
        permissionDenied = false

        let granted = await requestPermissions()
        guard granted else { return }

        guard let recognizer = SFSpeechRecognizer(locale: language.locale) else {
            errorMessage = "当前设备不支持 \(language.shortLabel) 语音识别"
            return
        }
        guard recognizer.isAvailable else {
            errorMessage = "语音识别服务暂不可用，请检查网络或系统听写设置"
            return
        }

        self.baseText = existingText
        self.onTextUpdate = onTextUpdate
        self.liveTranscript = ""
        self.audioLevel = 0
        self.elapsedSeconds = 0

        do {
            try startAudioAndRecognition(with: recognizer)
            isRecording = true
            startElapsedTimer()
        } catch {
            cleanupAudioPipeline()
            errorMessage = "启动麦克风失败：\(error.localizedDescription)"
        }
    }

    /// Stops recording and keeps the recognized text in place.
    func stopRecording() {
        guard isRecording || audioEngine != nil else { return }
        isRecording = false
        timerTask?.cancel()
        timerTask = nil

        recognitionRequest?.endAudio()
        cleanupAudioPipeline()
        audioLevel = 0
    }

    /// Cancels the active voice session and restores the original pre-recording text.
    func cancelRecording() {
        let original = baseText
        let callback = onTextUpdate
        stopRecording()
        liveTranscript = ""
        callback?(original)
    }

    // MARK: - Permissions

    private func requestPermissions() async -> Bool {
        let speechStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }

        switch speechStatus {
        case .authorized:
            break
        case .denied, .restricted:
            permissionDenied = true
            errorMessage = "请在系统「设置 → 轻阅」中开启语音识别权限"
            return false
        case .notDetermined:
            errorMessage = "未能获取语音识别权限"
            return false
        @unknown default:
            errorMessage = "无法使用语音识别权限"
            return false
        }

        let micGranted = await AVAudioApplication.requestRecordPermission()
        if !micGranted {
            permissionDenied = true
            errorMessage = "请在系统「设置 → 轻阅」中开启麦克风权限"
            return false
        }

        return true
    }

    // MARK: - Audio Pipeline

    private func startAudioAndRecognition(with recognizer: SFSpeechRecognizer) throws {
        cleanupAudioPipeline()

        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.record, mode: .measurement, options: .duckOthers)
        try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

        let engine = AVAudioEngine()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true

        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            throw NSError(
                domain: "SpeechRecognizerService",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "未检测到可用的麦克风输入设备"]
            )
        }

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            let level = SpeechRecognizerService.normalizedLevel(from: buffer)
            Task { @MainActor [weak self] in
                guard let self, self.isRecording else { return }
                self.audioLevel = self.audioLevel * 0.6 + level * 0.4
            }
        }

        engine.prepare()
        try engine.start()

        self.audioEngine = engine
        self.recognitionRequest = request

        self.recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let transcript = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let errorDescription = error?.localizedDescription

            Task { @MainActor [weak self] in
                guard let self else { return }

                if let transcript {
                    self.liveTranscript = transcript
                    let combined = Self.mergeText(base: self.baseText, addition: transcript)
                    self.onTextUpdate?(combined)
                }

                if let errorDescription {
                    if self.isRecording {
                        // Ignore expected cancellation when user stops manually
                        let nsErr = error as NSError?
                        let isCancelled = nsErr?.code == 216 || nsErr?.code == 203 || nsErr?.code == 1110
                        if !isCancelled {
                            self.errorMessage = "语音识别中断：\(errorDescription)"
                        }
                        self.stopRecording()
                    }
                } else if isFinal {
                    self.stopRecording()
                }
            }
        }
    }

    private func cleanupAudioPipeline() {
        if let engine = audioEngine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        audioEngine = nil

        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil

        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func startElapsedTimer() {
        timerTask?.cancel()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, self.isRecording else { break }
                self.elapsedSeconds += 1
                // Apple speech recognition single-request limit is ~60 seconds; auto-stop cleanly at 58s
                if self.elapsedSeconds >= 58 {
                    self.stopRecording()
                    break
                }
            }
        }
    }

    // MARK: - Helpers

    nonisolated static func mergeText(base: String, addition: String) -> String {
        let trimmedAddition = addition.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAddition.isEmpty else { return base }
        let trimmedBase = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBase.isEmpty else { return trimmedAddition }

        if base.hasSuffix("\n") || base.hasSuffix(" ") {
            return base + trimmedAddition
        }

        // For CJK text, join directly with a newline or punctuation-aware separator; for ASCII add space
        if let lastScalar = trimmedBase.unicodeScalars.last,
           let firstScalar = trimmedAddition.unicodeScalars.first,
           lastScalar.isASCII, firstScalar.isASCII {
            return base + " " + trimmedAddition
        }
        return base + "\n" + trimmedAddition
    }

    nonisolated private static func normalizedLevel(from buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData?[0] else { return 0 }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return 0 }

        var sum: Float = 0
        for i in 0..<frameLength {
            let sample = channelData[i]
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(frameLength))
        let db = 20 * log10(max(rms, 0.00001))
        // Map [-50 dB, -8 dB] to [0, 1]
        let clamped = max(-50, min(-8, db))
        return (clamped + 50) / 42
    }

    static func formatDuration(_ seconds: Int) -> String {
        let mins = seconds / 60
        let secs = seconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
