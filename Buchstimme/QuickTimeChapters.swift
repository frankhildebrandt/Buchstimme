import AudioToolbox
import Foundation

/// Adds a text track referenced by `chap` and iTunes audiobook metadata to Apple's AAC container.
enum QuickTimeChapters {
    private static let timescale: UInt32 = 1_000
    private static let invalid = StudioError.localized("Der AAC-Container konnte nicht als Hörbuch fertiggestellt werden.")

    static func install(_ marks: [ChapterMark], frames: Int64, metadata: BookMetadata, cover: Data?,
                        language: VoiceLanguage, in url: URL) throws {
        let delay = try aacDelay(in: url, frames: frames)
        let file = try FileHandle(forUpdating: url)
        defer { try? file.close() }
        let end = try file.seekToEnd()
        let (offset, movie) = try readMovie(in: file, end: end)
        var children = try boxes(movie)
        guard let headerIndex = children.firstIndex(where: { $0.tag == "mvhd" }),
              let audioIndex = children.firstIndex(where: { $0.tag == "trak" }) else { throw invalid }

        let duration = try ticks(frames)
        var header = children[headerIndex].payload
        let version = try headerVersion(header)
        let scaleOffset = version == 0 ? 12 : 20
        try header.set(timescale, at: scaleOffset)
        try setDuration(duration, in: &header, at: scaleOffset + 4, version: version)

        let audio = try audioTrack(children[audioIndex], duration: duration, delay: delay, language: language.iso639)
        let chapterID = audio.id + 1
        try header.set(chapterID + 1, at: header.count - 4)
        children[headerIndex].payload = header
        children[audioIndex] = audio.track

        let chapterText = try marks.map { mark -> Data in
            let title = Data(mark.title.utf8)
            guard title.count <= Int(UInt16.max) else {
                throw StudioError.localized("Ein Kapiteltitel ist zu lang für das M4B-Format.")
            }
            let encoding = Box("encd", word(0x100)).data // QuickTime Unicode UTF-8 text encoding.
            return bytes(UInt16(title.count)) + title + encoding
        }
        let startTimes = try marks.map { try ticks($0.frame) }
        let endTimes = Array(startTimes.dropFirst()) + [duration]
        let sampleDurations = try zip(startTimes, endTimes).map { start, end -> UInt32 in
            guard start < end else { throw invalid }
            return end - start
        }
        guard !chapterText.isEmpty, startTimes.first == 0 else { throw invalid }
        children.append(chapterTrack(id: chapterID, lengths: chapterText.map { UInt32($0.count) },
                                     durations: sampleDurations, total: duration, offset: end + 8, language: language.iso639))

        let oldUserData = children.first(where: { $0.tag == "udta" })
        children.removeAll { $0.tag == "udta" }
        children.append(try userData(oldUserData, metadata: metadata, cover: cover, language: language))
        let newMovie = Box("moov", children.data).data
        let chapterMedia = Box("mdat", chapterText.reduce(into: Data()) { $0.append($1) }).data

        // Keep Apple's original AAC chunk offsets. The old movie atom becomes padding.
        try file.seek(toOffset: end)
        try file.write(contentsOf: chapterMedia)
        try file.write(contentsOf: newMovie)
        try file.seek(toOffset: offset + 4)
        try file.write(contentsOf: Data("free".utf8))
        try file.synchronize()
    }

    private static func aacDelay(in url: URL, frames: Int64) throws -> UInt32 {
        var audioFile: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, kAudioFileM4AType, &audioFile) == noErr,
              let audioFile else { throw invalid }
        defer { AudioFileClose(audioFile) }
        var info = AudioFilePacketTableInfo()
        var size = UInt32(MemoryLayout.size(ofValue: info))
        let status = AudioFileGetProperty(audioFile, kAudioFilePropertyPacketTableInfo, &size, &info)
        guard status == noErr, info.mPrimingFrames >= 0, info.mNumberValidFrames == frames else { throw invalid }
        return UInt32(info.mPrimingFrames)
    }

    private static func ticks(_ frames: Int64) throws -> UInt32 {
        let value = (Double(frames) * Double(timescale) / Double(AudiobookExport.sampleRate)).rounded()
        guard value >= 0, value <= Double(UInt32.max) else { throw invalid }
        return UInt32(value)
    }

    private static func audioTrack(_ box: Box, duration: UInt32, delay: UInt32, language: String) throws -> (id: UInt32, track: Box) {
        var children = try boxes(box.payload)
        guard let index = children.firstIndex(where: { $0.tag == "tkhd" }),
              let mediaIndex = children.firstIndex(where: { $0.tag == "mdia" }) else { throw invalid }
        var header = children[index].payload
        let version = try headerVersion(header)
        let idOffset = version == 0 ? 12 : 20
        let id = UInt32(try header.integer(at: idOffset, length: 4))
        guard id > 0, id < UInt32.max - 2 else { throw invalid }
        try setDuration(duration, in: &header, at: idOffset + 8, version: version)
        children[index].payload = header

        var media = try boxes(children[mediaIndex].payload)
        guard let mediaHeader = media.firstIndex(where: { $0.tag == "mdhd" }),
              let handler = media.first(where: { $0.tag == "hdlr" }), handler.payload.count >= 12,
              handler.payload[8..<12].elementsEqual("soun".utf8) else { throw invalid }
        let mediaVersion = try headerVersion(media[mediaHeader].payload)
        try media[mediaHeader].payload.set(languageBits(language), at: mediaVersion == 0 ? 20 : 32)
        children[mediaIndex].payload = media.data

        children.removeAll { $0.tag == "edts" || $0.tag == "tref" }
        let edit = Box("elst", word(0, 1, duration, delay, 0x0001_0000))
        children.insert(Box("edts", edit.data), at: index + 1)
        let reference = Box("chap", word(id + 1))
        children.insert(Box("tref", reference.data), at: index + 2)
        return (id, Box("trak", children.data))
    }

    private static func chapterTrack(id: UInt32, lengths: [UInt32], durations: [UInt32],
                                     total: UInt32, offset: UInt64, language: String) -> Box {
        let matrix = word(0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x4000_0000)
        // Disabled for presentation. The audio track supplies the chapter association.
        let trackHeader = Box("tkhd", word(2, 0, 0, id, 0, total, 0, 0, 0, 0) + matrix + word(0, 0))
        let mediaHeader = Box("mdhd", word(0, 0, 0, timescale, total) + bytes(languageBits(language)) + bytes(UInt16(0)))
        let handler = Box("hdlr", word(0, 0) + Data("text".utf8) + word(0, 0, 0) + Data("ChapterHandler\0".utf8))
        let graphics = Box("gmin", word(0) + bytes(UInt16(0x40)) + word(0x8000_8000, 0x8000_0000) + bytes(UInt16(0)))
        let general = Box("gmhd", [graphics, Box("text", matrix)].data)
        let reference = Box("dinf", Box("dref", word(0, 1) + Box("url ", word(1)).data).data)

        let textStyle = Data(count: 6) + bytes(UInt16(1)) + word(1) + Data(count: 26)
        let font = Box("ftab", bytes(UInt16(1)) + bytes(UInt16(1)) + Data([0]))
        let sampleDescription = Box("stsd", word(0, 1) + Box("text", textStyle + font.data).data)
        let count = UInt32(lengths.count)
        var timing = word(0, count)
        var sizes = word(0, 0, count)
        for (length, duration) in zip(lengths, durations) {
            timing.append(word(1, duration))
            sizes.append(word(length))
        }
        let sampleTable = Box("stbl", [
            sampleDescription,
            Box("stts", timing),
            Box("stsc", word(0, 1, 1, count, 1)),
            Box("stsz", sizes),
            Box("co64", word(0, 1) + bytes(offset))
        ].data)
        let media = Box("mdia", [mediaHeader, handler, Box("minf", [general, reference, sampleTable].data)].data)
        return Box("trak", [trackHeader, media].data)
    }

    private static func userData(_ existing: Box?, metadata: BookMetadata, cover: Data?, language: VoiceLanguage) throws -> Box {
        let existingMeta = try existing.map { try boxes($0.payload).first { $0.tag == "meta" } } ?? nil
        let tags = try existingMeta.map { try boxes(Data($0.payload.dropFirst(4))).first { $0.tag == "ilst" } } ?? nil
        var items = try tags.map { try boxes($0.payload) } ?? []
        let grouping = [metadata.series.trimmed, metadata.volume.trimmed.isEmpty ? "" : "#" + metadata.volume.trimmed]
            .filter { !$0.isEmpty }.joined(separator: " ")
        let fields = [
            ("©nam", metadata.title), ("©alb", metadata.title), ("©ART", metadata.author), ("aART", metadata.author),
            ("©wrt", metadata.narrator), ("©nrt", metadata.narrator), ("©gen", metadata.genre), ("©day", metadata.year),
            ("©grp", grouping), ("desc", String(metadata.summary.prefix(255))), ("ldes", metadata.summary)
        ]
        for (tag, value) in fields where !value.trimmed.isEmpty {
            items.append(Box(tag, metadataValue(Data(value.trimmed.utf8), type: 1).data))
        }
        for (name, value) in [
            ("NARRATOR", metadata.narrator), ("SERIES", metadata.series), ("SERIES-PART", metadata.volume),
            ("PUBLISHER", metadata.publisher), ("LANGUAGE", language == .auto ? metadata.languageCode : language.rawValue)
        ] where !value.trimmed.isEmpty {
            items.append(Box("----", [
                Box("mean", word(0) + Data("com.apple.iTunes".utf8)),
                Box("name", word(0) + Data(name.utf8)),
                metadataValue(Data(value.trimmed.utf8), type: 1)
            ].data))
        }
        items.append(Box("stik", metadataValue(Data([2]), type: 21).data))
        if let cover { items.append(Box("covr", metadataValue(cover, type: 13).data)) }
        let handler = Box("hdlr", word(0, 0) + Data("mdirappl".utf8) + word(0, 0) + Data([0]))
        let meta = Box("meta", word(0) + [handler, Box("ilst", items.data)].data)
        return Box("udta", meta.data)
    }

    private static func metadataValue(_ data: Data, type: UInt32) -> Box {
        Box("data", word(type, 0) + data)
    }

    private static func languageBits(_ code: String) -> UInt16 {
        code.utf8.reduce(0) { ($0 << 5) | UInt16($1 - 0x60) }
    }

    private static func headerVersion(_ data: Data) throws -> UInt8 {
        guard let version = data.first, version == 0 || version == 1 else { throw invalid }
        return version
    }

    private static func setDuration(_ duration: UInt32, in data: inout Data, at offset: Int, version: UInt8) throws {
        if version == 0 { try data.set(duration, at: offset) }
        else { try data.set(UInt64(duration), at: offset) }
    }

    private static func readMovie(in file: FileHandle, end: UInt64) throws -> (UInt64, Data) {
        var movie: (UInt64, Data)?
        var offset: UInt64 = 0
        while offset < end {
            try file.seek(toOffset: offset)
            guard let header = try file.read(upToCount: 8), header.count == 8 else { throw invalid }
            var length = try header.integer(at: 0, length: 4)
            var headerSize: UInt64 = 8
            if length == 1 {
                guard let extended = try file.read(upToCount: 8) else { throw invalid }
                length = try extended.integer(at: 0, length: 8)
                headerSize = 16
            }
            guard length >= headerSize, length <= end - offset else { throw invalid }
            if header[4..<8].elementsEqual("moov".utf8) {
                let count = length - headerSize
                guard movie == nil, count < 64 * 1_024 * 1_024,
                      let data = try file.read(upToCount: Int(count)), data.count == count else { throw invalid }
                movie = (offset, data)
            }
            offset += length
        }
        guard let movie else { throw invalid }
        return movie
    }

    private static func boxes(_ data: Data) throws -> [Box] {
        var result: [Box] = []
        var offset = 0
        while offset < data.count {
            let length = Int(try data.integer(at: offset, length: 4))
            guard length >= 8, length <= data.count - offset,
                  let tag = String(data: data[(offset + 4)..<(offset + 8)], encoding: .isoLatin1) else { throw invalid }
            result.append(Box(tag, Data(data[(offset + 8)..<(offset + length)])))
            offset += length
        }
        return result
    }

    fileprivate struct Box {
        let tag: String
        var payload: Data

        init(_ tag: String, _ payload: Data) {
            self.tag = tag
            self.payload = payload
        }

        var data: Data {
            word(UInt32(payload.count + 8)) + (tag.data(using: .isoLatin1) ?? Data()) + payload
        }
    }

    fileprivate static func bytes<T: FixedWidthInteger>(_ value: T) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    fileprivate static func word(_ values: UInt32...) -> Data {
        values.reduce(into: Data()) { $0.append(bytes($1)) }
    }
}

private extension Array where Element == QuickTimeChapters.Box {
    var data: Data { reduce(into: Data()) { $0.append($1.data) } }
}

private extension Data {
    func integer(at offset: Int, length: Int) throws -> UInt64 {
        guard offset >= 0, offset <= count - length else {
            throw StudioError.localized("Die Struktur des AAC-Containers ist unvollständig.")
        }
        return self[offset..<(offset + length)].reduce(0) { ($0 << 8) | UInt64($1) }
    }

    mutating func set<T: FixedWidthInteger>(_ value: T, at offset: Int) throws {
        let data = QuickTimeChapters.bytes(value)
        guard offset >= 0, offset <= count - data.count else {
            throw StudioError.localized("Ein AAC-Containerfeld konnte nicht geschrieben werden.")
        }
        replaceSubrange(offset..<(offset + data.count), with: data)
    }
}
