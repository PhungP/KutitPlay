import AVFoundation
import AudioToolbox

public enum MetadataReader {
    public struct Result: Sendable {
        public var metadata = TrackMetadata()
        public var picture: Data?
        /// False when Core Audio cannot open the file as audio.
        public var isReadable = false
    }

    public static func read(_ url: URL) async -> Result {
        var result = Result()
        readFormat(url, into: &result)
        guard result.isReadable else { return result }
        if url.pathExtension.lowercased() == "flac" {
            if let tags = try? FLACTags.read(url) { apply(tags, to: &result) }
        } else {
            await readAssetTags(url, into: &result)
        }
        return result
    }

    private static func readFormat(_ url: URL, into result: inout Result) {
        var ref: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &ref) == noErr, let file = ref else { return }
        defer { AudioFileClose(file) }

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioFileGetProperty(file, kAudioFilePropertyDataFormat, &size, &format) == noErr,
              format.mSampleRate > 0, format.mChannelsPerFrame > 0 else { return }
        result.isReadable = true
        result.metadata.sampleRate = format.mSampleRate
        switch format.mFormatID {
        case kAudioFormatLinearPCM where format.mFormatFlags & kAudioFormatFlagIsFloat == 0:
            result.metadata.bitDepth = Int(format.mBitsPerChannel)
        case kAudioFormatAppleLossless, kAudioFormatFLAC:
            result.metadata.bitDepth = [1: 16, 2: 20, 3: 24, 4: 32][format.mFormatFlags]
        default:
            break
        }

        var duration = 0.0
        var durationSize = UInt32(MemoryLayout<Double>.size)
        if AudioFileGetProperty(file, kAudioFilePropertyEstimatedDuration, &durationSize, &duration) == noErr {
            result.metadata.duration = duration
        }
    }

    private static func apply(_ tags: FLACTags.Result, to result: inout Result) {
        let c = tags.comments
        result.metadata.title = c["TITLE"]
        result.metadata.artist = c["ARTIST"]
        result.metadata.albumArtist = c["ALBUMARTIST"] ?? c["ALBUM ARTIST"]
        result.metadata.album = c["ALBUM"]
        result.metadata.genre = c["GENRE"]
        result.metadata.year = year(c["DATE"] ?? c["YEAR"])
        result.metadata.trackNumber = leadingNumber(c["TRACKNUMBER"])
        result.metadata.discNumber = leadingNumber(c["DISCNUMBER"])
        result.picture = tags.picture
    }

    /// ID3 and MPEG-4 tags.
    private static func readAssetTags(_ url: URL, into result: inout Result) async {
        let asset = AVURLAsset(url: url)
        guard let formats = try? await asset.load(.availableMetadataFormats) else { return }
        var items: [AVMetadataItem] = []
        for format in formats {
            items += (try? await asset.loadMetadata(for: format)) ?? []
        }

        func first(_ identifiers: [AVMetadataIdentifier]) -> AVMetadataItem? {
            identifiers.lazy.compactMap {
                AVMetadataItem.metadataItems(from: items, filteredByIdentifier: $0).first
            }.first
        }
        func text(_ identifiers: AVMetadataIdentifier...) async -> String? {
            guard let item = first(identifiers),
                  let value = try? await item.load(.stringValue), !value.isEmpty else { return nil }
            return value
        }
        /// ID3 stores "3/12" as text; MPEG-4 stores it as big-endian 16-bit words.
        func number(_ identifiers: AVMetadataIdentifier...) async -> Int? {
            guard let item = first(identifiers) else { return nil }
            if let value = leadingNumber(try? await item.load(.stringValue)) { return value }
            guard let data = try? await item.load(.dataValue), data.count >= 4 else { return nil }
            let value = Int(data[data.startIndex + 2]) << 8 | Int(data[data.startIndex + 3])
            return value > 0 ? value : nil
        }

        result.metadata.title = await text(.commonIdentifierTitle, .iTunesMetadataSongName,
                                           .id3MetadataTitleDescription)
        result.metadata.artist = await text(.commonIdentifierArtist, .iTunesMetadataArtist,
                                            .id3MetadataLeadPerformer)
        result.metadata.albumArtist = await text(.iTunesMetadataAlbumArtist, .id3MetadataBand)
        result.metadata.album = await text(.commonIdentifierAlbumName, .iTunesMetadataAlbum,
                                           .id3MetadataAlbumTitle)
        result.metadata.genre = await text(.iTunesMetadataUserGenre, .id3MetadataContentType)
        result.metadata.year = year(await text(.commonIdentifierCreationDate, .iTunesMetadataReleaseDate,
                                               .id3MetadataRecordingTime, .id3MetadataYear))
        result.metadata.trackNumber = await number(.iTunesMetadataTrackNumber, .id3MetadataTrackNumber)
        result.metadata.discNumber = await number(.iTunesMetadataDiscNumber, .id3MetadataPartOfASet)
        if let item = first([.commonIdentifierArtwork]) {
            result.picture = try? await item.load(.dataValue)
        }
    }

    static func leadingNumber(_ text: String?) -> Int? {
        guard let text, let value = Int(text.prefix { $0.isNumber }), value > 0 else { return nil }
        return value
    }

    static func year(_ text: String?) -> Int? {
        leadingNumber(text.map { String($0.prefix(4)) })
    }
}
