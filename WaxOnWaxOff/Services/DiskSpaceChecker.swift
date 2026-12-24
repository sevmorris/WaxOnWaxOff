import AVFoundation
import Foundation

enum DiskSpaceChecker {
    /// Scratch headroom beyond the estimated temp footprint.
    private static let tempHeadroomBytes: Int64 = 200 * 1024 * 1024
    /// Per-output-directory headroom when writing finished files.
    private static let outputHeadroomBytes: Int64 = 100 * 1024 * 1024

    /// WaxOn keeps up to four full-size intermediate files per concurrent job in app temp:
    /// (1) midURL — HPF/channel output, (2) leveledURL — optional Loud Spots output,
    /// (3) dynLevelURL — optional dynamic leveling output, (4) tmpURL — final limiter
    /// output awaiting move. Loud Spots' 1 kHz gain signal is small enough to ignore.
    /// The first three are 32-bit float, 4/3 the size of the 24-bit estimate this
    /// multiplies, so the four come to 5 of it.
    /// If stages are added to AudioProcessor, update this multiplier to match.
    private static let waxOnTempMultiplier: Int64 = 5

    /// WaxOff holds at most two temp files per concurrent job: (1) wavTempURL — the
    /// normalized WAV before it is moved to the final location, and (2) mp3TempURL — the
    /// encoded MP3 temp (only present when MP3 output is requested). If stages are added
    /// to DeliveryProcessor, update this multiplier to match.
    private static let waxOffTempMultiplier: Int64 = 2

    /// `stereoOutputs` says, per input, whether it is written in stereo. A mono
    /// source is then counted at two channels, since every file made from it has
    /// two. A source with more channels than its output keeps its own size.
    static func waxOnBatchBlockedReason(
        inputURLs: [URL],
        stereoOutputs: [Bool],
        outputDirectories: [URL],
        concurrentJobs: Int
    ) -> String? {
        guard !inputURLs.isEmpty else { return nil }

        let decodedSizes = zip(inputURLs, stereoOutputs).map { url, stereo in
            decodedPCMBytes(for: url, minimumChannels: stereo ? 2 : 1)
        }
        guard decodedSizes.contains(where: { $0 > 0 }) else { return nil }

        let largestDecoded = decodedSizes.max() ?? 0
        let workers = max(1, min(concurrentJobs, inputURLs.count))

        let tempRequired = largestDecoded * waxOnTempMultiplier * Int64(workers) + tempHeadroomBytes
        if let reason = insufficientSpaceReason(
            requiredBytes: tempRequired,
            at: FileManager.waxonTempDirectory,
            context: "temporary processing files"
        ) {
            return reason
        }

        var requiredPerDirectory: [String: Int64] = [:]
        for (decoded, dir) in zip(decodedSizes, outputDirectories) {
            let bytes = decoded > 0 ? decoded : largestDecoded
            let key = dir.path
            requiredPerDirectory[key, default: outputHeadroomBytes] += bytes
        }

        for (path, required) in requiredPerDirectory {
            if let reason = insufficientSpaceReason(
                requiredBytes: required,
                at: URL(fileURLWithPath: path, isDirectory: true),
                context: "processed output files"
            ) {
                return reason
            }
        }

        return nil
    }

    static func waxOffBatchBlockedReason(
        inputURLs: [URL],
        outputDirectories: [URL],
        concurrentJobs: Int
    ) -> String? {
        guard !inputURLs.isEmpty else { return nil }

        let decodedSizes = inputURLs.map { decodedPCMBytes(for: $0) }
        guard decodedSizes.contains(where: { $0 > 0 }) else { return nil }

        let largestDecoded = decodedSizes.max() ?? 0
        let workers = max(1, min(concurrentJobs, inputURLs.count))

        // The temp WAV is stereo even for a mono source — the dual-mono upmix runs
        // before loudnorm — so the temp estimate counts every source at stereo size
        // or more. The output estimate below keeps the source's own size.
        let largestTemp = inputURLs.map { decodedPCMBytes(for: $0, minimumChannels: 2) }.max() ?? 0
        let tempRequired = largestTemp * waxOffTempMultiplier * Int64(workers) + tempHeadroomBytes
        if let reason = insufficientSpaceReason(
            requiredBytes: tempRequired,
            at: FileManager.waxonTempDirectory,
            context: "temporary processing files"
        ) {
            return reason
        }

        var requiredPerDirectory: [String: Int64] = [:]
        for (decoded, dir) in zip(decodedSizes, outputDirectories) {
            let bytes = decoded > 0 ? decoded : largestDecoded
            let key = dir.path
            // WAV + MP3 "Both" can exceed 2× decoded size (PCM + compressed);
            // multiply by 3 for a conservative upper bound on output footprint.
            requiredPerDirectory[key, default: outputHeadroomBytes] += bytes * 3
        }

        for (path, required) in requiredPerDirectory {
            if let reason = insufficientSpaceReason(
                requiredBytes: required,
                at: URL(fileURLWithPath: path, isDirectory: true),
                context: "delivery output files"
            ) {
                return reason
            }
        }

        return nil
    }

    private static func insufficientSpaceReason(
        requiredBytes: Int64,
        at directory: URL,
        context: String
    ) -> String? {
        guard let available = availableBytes(at: directory) else { return nil }
        guard available < requiredBytes else { return nil }

        let needMB = max(1, requiredBytes / (1024 * 1024))
        let haveMB = max(0, available / (1024 * 1024))
        let volume = directory.path
        return "Not enough disk space for \(context) on “\(volume)” (\(haveMB) MB free, about \(needMB) MB needed). Free space and try again."
    }

    private static func availableBytes(at url: URL) -> Int64? {
        let directory = url.hasDirectoryPath ? url : url.deletingLastPathComponent()
        guard let values = try? directory.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]) else {
            return nil
        }
        return freeBytes(
            importantUsage: values.volumeAvailableCapacityForImportantUsage,
            plain: values.volumeAvailableCapacity.map(Int64.init)
        )
    }

    /// The free space to go by, from the two figures macOS gives for a volume.
    ///
    /// The important-usage figure is the better one where it exists, since it
    /// counts what macOS would purge to make room. On volumes other than the
    /// startup disk it can be 0 however much is free (seen on ExFAT, FAT32,
    /// HFS+ and APFS disk images), so a 0 is not believed without the plain
    /// figure. A volume that is really full has 0 for both.
    static func freeBytes(importantUsage: Int64?, plain: Int64?) -> Int64? {
        if let importantUsage, importantUsage > 0 { return importantUsage }
        return plain ?? importantUsage
    }

    /// Estimate the decoded 24-bit PCM footprint of `url` by opening the file
    /// with AVAudioFile and computing `frameCount × 3 bytes × channelCount`.
    /// This gives an accurate size regardless of input container/codec (e.g., a
    /// 64 kbps MP3 decodes to ~17× its container size). Falls back to the
    /// container file size if AVAudioFile cannot open the URL.
    ///
    /// `minimumChannels` counts a source with fewer channels as having that many,
    /// for an estimate of what gets written rather than of the source itself.
    private static func decodedPCMBytes(for url: URL, minimumChannels: Int64 = 1) -> Int64 {
        if let file = try? AVAudioFile(forReading: url) {
            let channels = max(minimumChannels, Int64(file.processingFormat.channelCount))
            let frames = file.length
            if frames > 0 {
                return frames * 3 * channels
            }
        }
        return fileSize(at: url) ?? 0
    }

    private static func fileSize(at url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .totalFileAllocatedSizeKey]) else {
            return nil
        }
        if let allocated = values.totalFileAllocatedSize {
            return Int64(allocated)
        }
        if let size = values.fileSize {
            return Int64(size)
        }
        return nil
    }
}
