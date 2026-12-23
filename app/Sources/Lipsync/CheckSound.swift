import AVFoundation

/// 점검 옵션이 소리 파일을 통째로 읽을 때만 쓴다. 앱이 마이크로 듣는 길은 여기를 지나지 않는다.
enum CheckSound {
    /// 소리 파일을 16kHz 한 채널 표본으로 읽는다.
    static func samples(_ path: String) throws -> [Float] {
        let f = try AVAudioFile(forReading: URL(filePath: path))
        let to = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
        guard let src = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)),
              let dst = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(Double(f.length) * 16000 / f.processingFormat.sampleRate) + 1024),
              let conv = AVAudioConverter(from: f.processingFormat, to: to) else { return [] }
        // 한 번의 읽기가 달라는 만큼 다 주지 않을 때가 있다. 끝에 닿을 때까지 덩이로 읽어 한 버퍼에 모은다.
        guard let part = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 16384),
              let from = part.floatChannelData, let into = src.floatChannelData else { return [] }
        let channels = Int(f.processingFormat.channelCount)
        while f.framePosition < f.length, src.frameLength < src.frameCapacity {
            try f.read(into: part)
            let n = min(Int(part.frameLength), Int(src.frameCapacity - src.frameLength))
            guard n > 0 else { break }
            for c in 0..<channels { (into[c] + Int(src.frameLength)).update(from: from[c], count: n) }
            src.frameLength += AVAudioFrameCount(n)
        }
        var fed = false
        conv.convert(to: dst, error: nil) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true; status.pointee = .haveData; return src
        }
        return Array(UnsafeBufferPointer(start: dst.floatChannelData![0], count: Int(dst.frameLength)))
    }
}
