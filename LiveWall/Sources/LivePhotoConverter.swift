import AVFoundation
import CoreImage
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

/// 動画を Live Photo（JPG + MOV のペア）に変換して写真アプリに保存する。
///
/// Live Photo の成立条件:
/// - JPG と MOV に同じ content identifier（UUID）を埋め込む
///   - MOV: QuickTime メタデータ `com.apple.quicktime.content.identifier`
///   - MOV: `com.apple.quicktime.still-image-time` の timed metadata（値 0 = 先頭フレーム）
///   - JPG: MakerApple ディクショナリのキー 17 と XMP の ContentIdentifier
/// - PHAssetCreationRequest で .photo と .pairedVideo を一緒に登録する
enum LivePhotoConverter {

    enum ConverterError: LocalizedError {
        case noVideoTrack
        case exportFailed(String)
        case writerFailed(String)
        case imageGenerationFailed
        case saveFailed(String)

        var errorDescription: String? {
            switch self {
            case .noVideoTrack:
                return "動画トラックが見つかりませんでした。"
            case .exportFailed(let detail):
                return "動画の書き出しに失敗しました（\(detail)）。"
            case .writerFailed(let detail):
                return "Live Photo用MOVの作成に失敗しました（\(detail)）。"
            case .imageGenerationFailed:
                return "カバー画像の作成に失敗しました。"
            case .saveFailed(let detail):
                return "写真アプリへの保存に失敗しました（\(detail)）。設定で写真へのアクセスが許可されているか確認してください。"
            }
        }
    }

    /// 出力サイズ: 9:19.5（iPhoneの縦長画面比）
    private static let renderSize = CGSize(width: 1080, height: 2340)

    // MARK: - 公開API

    /// 動画の先頭から maxDuration 秒を切り出し、中央クロップして Live Photo として保存する。
    static func convert(videoURL: URL, maxDuration: Double) async throws {
        let identifier = UUID().uuidString
        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("livewall-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let croppedURL = workDir.appendingPathComponent("cropped.mov")
        let finalMovURL = workDir.appendingPathComponent("livephoto.mov")
        let finalJpgURL = workDir.appendingPathComponent("livephoto.jpg")

        // 1) 中央クロップ＋長さ切り出し（中間MOV）
        try await exportCroppedVideo(sourceURL: videoURL, maxDuration: maxDuration, outputURL: croppedURL)

        // 2) content identifier と still-image-time を付けた最終MOVを作成
        try addLivePhotoMetadata(sourceURL: croppedURL, outputURL: finalMovURL, identifier: identifier)

        // 3) カバー画像（先頭フレーム）を作成し、identifier を埋め込む
        try makeCoverImage(sourceURL: croppedURL, outputURL: finalJpgURL, identifier: identifier)

        // 4) 写真アプリに Live Photo として保存
        try await saveLivePhoto(imageURL: finalJpgURL, videoURL: finalMovURL)
    }

    // MARK: - 1) クロップ＋トリミング書き出し

    private static func exportCroppedVideo(sourceURL: URL, maxDuration: Double, outputURL: URL) async throws {
        let asset = AVURLAsset(url: sourceURL)
        let duration = try await asset.load(.duration)
        let trimDuration = min(duration, CMTime(seconds: maxDuration, preferredTimescale: 600))

        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ConverterError.noVideoTrack
        }
        let naturalSize = try await track.load(.naturalSize)
        let preferredTransform = try await track.load(.preferredTransform)

        // 表示上のサイズ（preferredTransform 適用後）
        let transformedRect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        let displaySize = CGSize(width: abs(transformedRect.width), height: abs(transformedRect.height))
        guard displaySize.width > 0, displaySize.height > 0 else {
            throw ConverterError.exportFailed("invalid size")
        }

        // renderSize を埋めるように拡大し、中央に配置する変換を作る
        let scale = max(renderSize.width / displaySize.width, renderSize.height / displaySize.height)
        let centerX = (renderSize.width - displaySize.width * scale) / 2
        let centerY = (renderSize.height - displaySize.height * scale) / 2

        let transform = preferredTransform
            .concatenating(CGAffineTransform(translationX: -transformedRect.origin.x,
                                             y: -transformedRect.origin.y))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: centerX, y: centerY))

        let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layerInstruction.setTransform(transform, at: .zero)

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: trimDuration)
        instruction.layerInstructions = [layerInstruction]

        let composition = AVMutableVideoComposition()
        composition.instructions = [instruction]
        composition.renderSize = renderSize
        composition.frameDuration = CMTime(value: 1, timescale: 30)

        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw ConverterError.exportFailed("export session unavailable")
        }
        session.videoComposition = composition
        session.timeRange = CMTimeRange(start: .zero, duration: trimDuration)
        session.outputURL = outputURL
        session.outputFileType = .mov

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            session.exportAsynchronously {
                if session.status == .completed {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: ConverterError.exportFailed(
                        session.error?.localizedDescription ?? "status \(session.status.rawValue)"))
                }
            }
        }
    }

    // MARK: - 2) Live Photo メタデータ付きMOVの作成

    private static func addLivePhotoMetadata(sourceURL: URL, outputURL: URL, identifier: String) throws {
        let asset = AVURLAsset(url: sourceURL)
        guard let videoTrack = asset.tracks(withMediaType: .video).first else {
            throw ConverterError.noVideoTrack
        }

        let reader = try AVAssetReader(asset: asset)
        let readerOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)
        readerOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(readerOutput) else {
            throw ConverterError.writerFailed("reader cannot add output")
        }
        reader.add(readerOutput)

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)

        // ファイル全体のメタデータ: content identifier
        let identifierItem = AVMutableMetadataItem()
        identifierItem.keySpace = .quickTimeMetadata
        identifierItem.key = "com.apple.quicktime.content.identifier" as NSString
        identifierItem.value = identifier as NSString
        writer.metadata = [identifierItem]

        // 映像トラック（そのままコピー）
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: nil)
        videoInput.transform = videoTrack.preferredTransform
        guard writer.canAdd(videoInput) else {
            throw ConverterError.writerFailed("writer cannot add video input")
        }
        writer.add(videoInput)

        // timed metadata トラック: still-image-time = 0
        let stillImageTimeAdaptor = try makeStillImageTimeAdaptor()
        guard writer.canAdd(stillImageTimeAdaptor.assetWriterInput) else {
            throw ConverterError.writerFailed("writer cannot add metadata input")
        }
        writer.add(stillImageTimeAdaptor.assetWriterInput)

        guard writer.startWriting() else {
            throw ConverterError.writerFailed(writer.error?.localizedDescription ?? "startWriting failed")
        }
        guard reader.startReading() else {
            throw ConverterError.writerFailed(reader.error?.localizedDescription ?? "startReading failed")
        }
        writer.startSession(atSourceTime: .zero)

        // still-image-time グループを先頭に書き込む
        let stillItem = AVMutableMetadataItem()
        stillItem.keySpace = .quickTimeMetadata
        stillItem.key = "com.apple.quicktime.still-image-time" as NSString
        stillItem.dataType = kCMMetadataBaseDataType_SInt8 as String
        stillItem.value = NSNumber(value: Int8(0))
        let group = AVMutableTimedMetadataGroup()
        group.items = [stillItem]
        group.timeRange = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 600))
        writeTimedMetadataGroup(group, adaptor: stillImageTimeAdaptor)

        // 映像サンプルをすべてコピーする（短いクリップ前提の単純なループ）
        var copyFinished = false
        while !copyFinished {
            if reader.status == .failed {
                throw ConverterError.writerFailed(reader.error?.localizedDescription ?? "reader failed")
            }
            if videoInput.isReadyForMoreMediaData {
                if let sample = readerOutput.copyNextSampleBuffer() {
                    if !videoInput.append(sample) {
                        throw ConverterError.writerFailed(writer.error?.localizedDescription ?? "append failed")
                    }
                } else {
                    copyFinished = true
                }
            } else {
                Thread.sleep(forTimeInterval: 0.005)
            }
        }

        videoInput.markAsFinished()
        stillImageTimeAdaptor.assetWriterInput.markAsFinished()

        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }
        semaphore.wait()
        if writer.status != .completed {
            throw ConverterError.writerFailed(writer.error?.localizedDescription ?? "status \(writer.status.rawValue)")
        }
    }

    private static func makeStillImageTimeAdaptor() throws -> AVAssetWriterInputMetadataAdaptor {
        let specification: [String: Any] = [
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String:
                "mdta/com.apple.quicktime.still-image-time",
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String:
                kCMMetadataBaseDataType_SInt8 as String
        ]
        var formatDescription: CMFormatDescription?
        let status = CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
            allocator: kCFAllocatorDefault,
            metadataType: kCMMetadataFormatType_Boxed,
            metadataSpecifications: [specification] as CFArray,
            formatDescriptionOut: &formatDescription
        )
        guard status == noErr, let formatDescription else {
            throw ConverterError.writerFailed("metadata format description failed (\(status))")
        }
        let input = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: formatDescription)
        return AVAssetWriterInputMetadataAdaptor(assetWriterInput: input)
    }

    private static func writeTimedMetadataGroup(_ group: AVMutableTimedMetadataGroup,
                                                adaptor: AVAssetWriterInputMetadataAdaptor) {
        // 書き込み可能になるまで少し待つ（短いクリップ前提）
        var attempts = 0
        while !adaptor.assetWriterInput.isReadyForMoreMediaData && attempts < 200 {
            Thread.sleep(forTimeInterval: 0.005)
            attempts += 1
        }
        _ = adaptor.append(group)
    }

    // MARK: - 3) カバー画像（JPG）

    private static func makeCoverImage(sourceURL: URL, outputURL: URL, identifier: String) throws {
        let asset = AVURLAsset(url: sourceURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = renderSize

        let cgImage: CGImage
        do {
            cgImage = try generator.copyCGImage(at: .zero, actualTime: nil)
        } catch {
            throw ConverterError.imageGenerationFailed
        }

        guard let destination = CGImageDestinationCreateWithURL(
            outputURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil
        ) else {
            throw ConverterError.imageGenerationFailed
        }

        // XMP: apple:ContentIdentifier
        let metadata = CGImageMetadataCreateMutable()
        var registrationError: Unmanaged<CFError>?
        CGImageMetadataRegisterNamespaceForPrefix(
            metadata,
            "http://ns.apple.com/namespace/1.0/" as CFString,
            "apple" as CFString,
            &registrationError
        )
        CGImageMetadataSetValueWithPath(
            metadata, nil,
            "apple:ContentIdentifier" as CFString,
            identifier as CFString
        )

        // MakerApple ディクショナリ: キー 17 = asset identifier
        let properties: [String: Any] = [
            kCGImagePropertyMakerAppleDictionary as String: ["17": identifier],
            kCGImageDestinationLossyCompressionQuality as String: 0.9
        ]

        CGImageDestinationAddImageAndMetadata(destination, cgImage, metadata, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ConverterError.imageGenerationFailed
        }
    }

    // MARK: - 4) 写真アプリへ Live Photo として保存

    private static func saveLivePhoto(imageURL: URL, videoURL: URL) async throws {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = false
                request.addResource(with: .photo, fileURL: imageURL, options: options)
                request.addResource(with: .pairedVideo, fileURL: videoURL, options: options)
            }
        } catch {
            throw ConverterError.saveFailed(error.localizedDescription)
        }
    }
}
