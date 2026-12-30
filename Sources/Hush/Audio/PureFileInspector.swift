import AVFoundation
import AudioToolbox
import Foundation

/// Reads true audio stream parameters directly from disk/stream headers
/// without trusting filenames or cached library metadata.
public enum PureFileInspector {
    public static func inspect(url: URL, audioFile: AVAudioFile) -> SourceAudioFormat {
        let ext = url.pathExtension.lowercased()
        let fileFormat = audioFile.fileFormat
        let asbd = fileFormat.streamDescription.pointee
        let settings = fileFormat.settings

        let fallbackSampleRate = asbd.mSampleRate > 0 ? asbd.mSampleRate : fileFormat.sampleRate
        let fallbackChannels = asbd.mChannelsPerFrame > 0
            ? Int(asbd.mChannelsPerFrame)
            : Int(fileFormat.channelCount)

        // Trust stream header `mFormatID` before filename extension so a renamed non-FLAC file
        // (e.g. 32-bit float WAV named `.flac`) never spoofs integer FLAC or `isFloatingPoint: false`.
        if asbd.mFormatID == kAudioFormatFLAC {
            if let meta = FLACMetadataParser.parse(url: url) {
                let sampleRate = meta.sampleRate > 0 ? Double(meta.sampleRate) : fallbackSampleRate
                let channels = meta.channels > 0 ? meta.channels : fallbackChannels
                let bitDepth = meta.bitDepth > 0
                    ? meta.bitDepth
                    : pcmBitDepth(settings: settings, asbd: asbd)
                return SourceAudioFormat(
                    codec: "FLAC",
                    sampleRate: sampleRate,
                    bitDepth: bitDepth,
                    channels: channels,
                    isFloatingPoint: false
                )
            }
            return SourceAudioFormat(
                codec: "FLAC",
                sampleRate: fallbackSampleRate,
                bitDepth: pcmBitDepth(settings: settings, asbd: asbd),
                channels: fallbackChannels,
                isFloatingPoint: false
            )
        }

        let isFloat = isFloatingPoint(settings: settings, asbd: asbd)

        switch asbd.mFormatID {
        case kAudioFormatAppleLossless:
            return SourceAudioFormat(
                codec: "ALAC",
                sampleRate: fallbackSampleRate,
                bitDepth: alacBitDepth(settings: settings, asbd: asbd),
                channels: fallbackChannels,
                isFloatingPoint: false
            )

        case kAudioFormatLinearPCM:
            let codec: String
            switch ext {
            case "aif", "aiff", "aifc":
                codec = "AIFF"
            case "wav", "wave", "rf64", "bwf":
                codec = "WAV"
            case "caf":
                codec = "CAF"
            default:
                codec = "PCM"
            }
            return SourceAudioFormat(
                codec: codec,
                sampleRate: fallbackSampleRate,
                bitDepth: pcmBitDepth(settings: settings, asbd: asbd),
                channels: fallbackChannels,
                isFloatingPoint: isFloat
            )

        case kAudioFormatMPEGLayer3:
            return SourceAudioFormat(
                codec: "MP3",
                sampleRate: fallbackSampleRate,
                bitDepth: 0,
                channels: fallbackChannels,
                isFloatingPoint: false
            )

        case kAudioFormatMPEG4AAC,
             kAudioFormatMPEG4AAC_HE,
             kAudioFormatMPEG4AAC_HE_V2,
             kAudioFormatMPEG4AAC_LD,
             kAudioFormatMPEG4AAC_ELD:
            return SourceAudioFormat(
                codec: "AAC",
                sampleRate: fallbackSampleRate,
                bitDepth: 0,
                channels: fallbackChannels,
                isFloatingPoint: false
            )

        case kAudioFormatOpus:
            return SourceAudioFormat(
                codec: "Opus",
                sampleRate: fallbackSampleRate,
                bitDepth: 0,
                channels: fallbackChannels,
                isFloatingPoint: false
            )

        default:
            let codec = ext.isEmpty ? "Audio" : ext.uppercased()
            let inferredLossy = ["mp3", "aac", "m4a", "ogg", "opus"].contains(ext)
            return SourceAudioFormat(
                codec: codec,
                sampleRate: fallbackSampleRate,
                bitDepth: inferredLossy ? 0 : pcmBitDepth(settings: settings, asbd: asbd),
                channels: fallbackChannels,
                isFloatingPoint: inferredLossy ? false : isFloat
            )
        }
    }

    private static func isFloatingPoint(
        settings: [String: Any],
        asbd: AudioStreamBasicDescription
    ) -> Bool {
        if let setting = settings[AVLinearPCMIsFloatKey] as? Bool {
            return setting
        }
        if let number = settings[AVLinearPCMIsFloatKey] as? NSNumber {
            return number.boolValue
        }
        if asbd.mFormatID == kAudioFormatLinearPCM {
            return (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        }
        return false
    }

    private static func pcmBitDepth(
        settings: [String: Any],
        asbd: AudioStreamBasicDescription
    ) -> Int {
        if let depth = settings[AVLinearPCMBitDepthKey] as? Int, depth > 0 {
            return depth
        }
        if let number = settings[AVLinearPCMBitDepthKey] as? NSNumber, number.intValue > 0 {
            return number.intValue
        }
        if asbd.mBitsPerChannel > 0 {
            return Int(asbd.mBitsPerChannel)
        }
        return 0
    }

    internal static func alacBitDepth(
        settings: [String: Any],
        asbd: AudioStreamBasicDescription
    ) -> Int {
        if let depth = settings[AVLinearPCMBitDepthKey] as? Int, depth > 0 {
            return depth
        }
        if let number = settings[AVLinearPCMBitDepthKey] as? NSNumber, number.intValue > 0 {
            return number.intValue
        }
        switch asbd.mFormatFlags {
        case kAppleLosslessFormatFlag_16BitSourceData:
            return 16
        case kAppleLosslessFormatFlag_20BitSourceData:
            return 20
        case kAppleLosslessFormatFlag_24BitSourceData:
            return 24
        case kAppleLosslessFormatFlag_32BitSourceData:
            return 32
        default:
            // Unknown ALAC source bit depth must report 0 (unknown) rather than guessing 16-bit
            // and falsely qualifying a 32-bit stream for Bit-Perfect.
            return asbd.mBitsPerChannel > 0 ? Int(asbd.mBitsPerChannel) : 0
        }
    }
}
