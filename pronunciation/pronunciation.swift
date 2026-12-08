// ForceTouchTranslator: modern, local Mandarin synthesis into a verified audio file.
import Foundation
import AVFoundation

func report(_ value: [String: Any]) {
    if let data = try? JSONSerialization.data(withJSONObject: value) { FileHandle.standardOutput.write(data) }
}
final class Renderer {
    let synth = AVSpeechSynthesizer()
    var file: AVAudioFile?
    var frames: AVAudioFramePosition = 0
    var peak: Float = 0
    var finished = false
    let output: URL
    let voice: AVSpeechSynthesisVoice
    init(output: URL, voice: AVSpeechSynthesisVoice) { self.output = output; self.voice = voice }
    func finish(_ error: String? = nil) {
        DispatchQueue.main.async {
            guard !self.finished else { return }
            self.finished = true
            self.file = nil
            if let error = error {
                try? FileManager.default.removeItem(at: self.output)
                report(["ok":false,"error":error])
            } else if self.frames == 0 || self.peak < 0.00001 {
                try? FileManager.default.removeItem(at: self.output)
                report(["ok":false,"error":"The Mandarin voice produced no audio. Try downloading the voice again in Read & Speak settings."])
            } else {
                report(["ok":true,"voice":self.voice.name,"quality":self.voice.quality.rawValue,"frames":self.frames,"peak":self.peak])
            }
            CFRunLoopStop(CFRunLoopGetMain())
        }
    }
    func render(text: String, slow: Bool) {
        let utterance = AVSpeechUtterance(string:text)
        utterance.voice = voice
        utterance.rate = slow ? 0.36 : AVSpeechUtteranceDefaultSpeechRate
        utterance.volume = 1.0
        synth.write(utterance) { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { self.finish("Speech returned an unsupported audio format."); return }
            if pcm.frameLength == 0 { self.finish(); return }
            do {
                if self.file == nil { self.file = try AVAudioFile(forWriting:self.output,settings:pcm.format.settings) }
                try self.file?.write(from:pcm)
                self.frames += AVAudioFramePosition(pcm.frameLength)
                if let channels = pcm.floatChannelData {
                    for channel in 0..<Int(pcm.format.channelCount) {
                        for index in 0..<Int(pcm.frameLength) { self.peak = max(self.peak, abs(channels[channel][index])) }
                    }
                }
            } catch { self.finish("Pronunciation audio could not be created. Please try again.") }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+45) {
            if !self.finished { self.synth.stopSpeaking(at:.immediate); self.finish("Speech took too long to start. Please try again.") }
        }
    }
}
func score(_ voice: AVSpeechSynthesisVoice) -> Int {
    let locale = voice.language.lowercased()
    guard locale == "zh-cn" || locale == "zh-tw" else { return -1 }
    if voice.identifier.contains("eloquence") { return -1 }
    return voice.quality.rawValue * 100 + (locale == "zh-cn" ? 20 : 0) + (voice.name.lowercased().contains("lili") ? 2 : 0)
}
do {
    guard CommandLine.arguments.count == 2 else { throw NSError(domain:"request",code:1) }
    let data = FileHandle.standardInput.readDataToEndOfFile()
    guard data.count <= 100000,
          let request = try JSONSerialization.jsonObject(with:data) as? [String:Any],
          let text = request["text"] as? String, !text.isEmpty, text.count <= 8000 else { throw NSError(domain:"request",code:1) }
    let voices = AVSpeechSynthesisVoice.speechVoices().filter { score($0) >= 0 }
    guard let voice = voices.max(by:{score($0)<score($1)}) else {
        report(["ok":false,"error":"Install a Mandarin voice in macOS Read & Speak settings."]); exit(1)
    }
    let renderer = Renderer(output:URL(fileURLWithPath:CommandLine.arguments[1]),voice:voice)
    renderer.render(text:text,slow:request["slow"] as? Bool ?? false)
    CFRunLoopRun()
    withExtendedLifetime(renderer) {}
} catch { report(["ok":false,"error":"The pronunciation request could not be read."]); exit(1) }
