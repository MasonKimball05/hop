import AVFoundation
import HopCore
import Speech

/// Speech to text for asking out loud and dictating, on this Mac (Apple's on-device recognizer when
/// the language has one), so the audio isn't sent anywhere. Asks for microphone and
/// speech recognition permission the first time.
@MainActor
final class Dictation {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    private let recognizer = SFSpeechRecognizer()
    private var session: Session?
    /// Counts starts and stops, so a start that's no longer wanted ends itself.
    private var starts = 0

    /// One press of the keys: what it has heard, and whether the recognizer is through.
    @MainActor private final class Listen {
        var transcript = Transcript()
        var isDone = false
    }
    private var listen: Listen?

    var isListening: Bool { session != nil }

    /// Starts listening; `heard` gets the whole transcript so far each time it changes.
    func start(heard: @escaping @MainActor (String) -> Void) async throws(Failure) {
        stop()
        let number = starts
        guard await Self.allowed() else {
            throw Failure(errorDescription: "Hop needs Microphone and Speech Recognition permission to listen. Allow Hop in System Settings \u{25B8} Privacy & Security, then try again.")
        }
        guard let recognizer, recognizer.isAvailable else {
            throw Failure(errorDescription: "Speech recognition isn\u{2019}t available for your language right now.")
        }
        // Stopped while macOS was asking: the microphone stays off.
        guard number == starts else { return }
        let listen = Listen()
        // Off the main thread: finding the speech model and starting the microphone take up
        // to a second or two, and Hop has to notice the keys being let go meanwhile.
        nonisolated(unsafe) let shared = recognizer
        let begun: Result<Session, Failure> = await Task.detached(priority: .userInitiated) {
            Self.begin(shared, listen: listen, heard: heard)
        }.value
        let session = try begun.get()
        // Stopped, or started again, before it was ready.
        guard number == starts else { return session.stop() }
        self.session = session
        self.listen = listen
    }

    /// What's running while it listens. Made on one thread and handed over whole.
    private struct Session: @unchecked Sendable {
        let engine: AVAudioEngine
        let request: SFSpeechAudioBufferRecognitionRequest
        let task: SFSpeechRecognitionTask

        func stop() {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            request.endAudio()
            task.finish()
        }
    }

    private nonisolated static func begin(_ recognizer: SFSpeechRecognizer, listen: Listen,
                                          heard: @escaping @MainActor (String) -> Void) -> Result<Session, Failure> {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }

        let engine = AVAudioEngine()
        let input = engine.inputNode
        // The tap runs on an audio thread; the request takes buffers from any thread.
        // @Sendable here and below: without it Swift can take these callbacks for main-actor
        // code, and stops Hop the moment one arrives on another thread.
        nonisolated(unsafe) let feed = request
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { @Sendable buffer, _ in
            feed.append(buffer)
        }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            return .failure(Failure(errorDescription: "Couldn\u{2019}t start the microphone: \(error.localizedDescription)"))
        }
        let task = recognizer.recognitionTask(with: request) { @Sendable result, error in
            let text = result?.bestTranscription.formattedString
            // Set on the last result of a stretch of speech, before it starts over.
            let ends = result?.speechRecognitionMetadata != nil, isDone = result?.isFinal == true || error != nil
            Task { @MainActor in
                if isDone { listen.isDone = true }
                guard let text else { return }
                listen.transcript.hear(text, ends: ends || isDone)
                heard(listen.transcript.text)
            }
        }
        return .success(Session(engine: engine, request: request, task: task))
    }

    /// Stops listening and waits for the last words (up to 1.5 seconds): all that was said.
    func finish() async -> String {
        stop()
        guard let listen else { return "" }
        for _ in 0..<30 where !listen.isDone { try? await Task.sleep(for: .milliseconds(50)) }
        return listen.transcript.text
    }

    /// Stops listening. The last words can still arrive through `heard` just after.
    func stop() {
        starts += 1
        session?.stop()
        session = nil
    }

    /// Asks for both permissions, the first time; after that it's the saved answer.
    static func allowed() async -> Bool {
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { @Sendable status in continuation.resume(returning: status == .authorized) }
        }
        let microphone = await AVCaptureDevice.requestAccess(for: .audio)
        return speech && microphone
    }
}
