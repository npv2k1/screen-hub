import CoreMedia
import Foundation
import ScreenHubCore
import VideoToolbox

struct EncodedFrame {
    var keyframe: Bool
    /// SPS and PPS in Annex B. Only on keyframes.
    var parameterSets: Data?
    var annexB: Data
}

/// Real-time H.264: no frame reordering, one frame in, one frame out.
final class H264Encoder {
    private let session: VTCompressionSession

    init?(width: Int, height: Int, fps: Int, bitrate: Int) {
        func create(_ spec: [CFString: Any]?) -> VTCompressionSession? {
            var session: VTCompressionSession?
            VTCompressionSessionCreate(
                allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_H264,
                encoderSpecification: spec as CFDictionary?, imageBufferAttributes: nil, compressedDataAllocator: nil,
                outputCallback: nil, refcon: nil, compressionSessionOut: &session)
            return session
        }
        // Not every Mac has a low-latency encoder.
        guard let session = create([kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true]) ?? create(nil) else { return nil }
        self.session = session

        // Encoders may refuse single properties, which is not fatal.
        let properties: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_High_AutoLevel,
            kVTCompressionPropertyKey_ExpectedFrameRate: fps,
            kVTCompressionPropertyKey_AverageBitRate: bitrate,
            // TCP loses nothing, so only the first frame has to be a keyframe.
            kVTCompressionPropertyKey_MaxKeyFrameInterval: 3600,
            kVTCompressionPropertyKey_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_709_2,
            kVTCompressionPropertyKey_TransferFunction: kCMFormatDescriptionTransferFunction_ITU_R_709_2,
            kVTCompressionPropertyKey_YCbCrMatrix: kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2,
        ]
        for (key, value) in properties {
            VTSessionSetProperty(session, key: key, value: value as CFTypeRef)
        }
        VTCompressionSessionPrepareToEncodeFrames(session)
    }

    deinit {
        VTCompressionSessionInvalidate(session)
    }

    /// Calls back once, on any thread, with nil if the encoder dropped the frame.
    func encode(_ buffer: CVPixelBuffer, ptsUs: UInt64, completion: @escaping (EncodedFrame?) -> Void) {
        let status = VTCompressionSessionEncodeFrame(
            session, imageBuffer: buffer, presentationTimeStamp: CMTime(value: Int64(ptsUs), timescale: 1_000_000),
            duration: .invalid, frameProperties: nil, infoFlagsOut: nil
        ) { status, _, sample in
            completion(status == noErr ? sample.flatMap(Self.frame) : nil)
        }
        if status != noErr { completion(nil) }
    }

    func finish() {
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
    }

    private static func frame(from sample: CMSampleBuffer) -> EncodedFrame? {
        guard let block = CMSampleBufferGetDataBuffer(sample), let format = CMSampleBufferGetFormatDescription(sample) else { return nil }
        var avcc = Data(count: CMBlockBufferGetDataLength(block))
        let status = avcc.withUnsafeMutableBytes {
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
        }
        guard status == noErr, let annexB = AnnexB.fromAVCC(avcc) else { return nil }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let keyframe = !(attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)
        return EncodedFrame(keyframe: keyframe, parameterSets: keyframe ? parameterSets(of: format) : nil, annexB: annexB)
    }

    private static func parameterSets(of format: CMFormatDescription) -> Data {
        var out = Data()
        var count = 0
        CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
            format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil,
            parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
        for index in 0..<count {
            var pointer: UnsafePointer<UInt8>?
            var size = 0
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                format, parameterSetIndex: index, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size,
                parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
            guard let pointer else { continue }
            out.append(AnnexB.startCode)
            out.append(pointer, count: size)
        }
        return out
    }
}
