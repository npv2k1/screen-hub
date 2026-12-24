package io.github.npv2k1.screenhub

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.os.Build
import android.view.Surface
import java.io.IOException
import java.nio.ByteBuffer
import kotlin.concurrent.thread

/** Hardware H.264 straight to [surface]. [onRendered] and [onFailure] are called on another thread. */
class VideoDecoder(
    surface: Surface,
    config: Protocol.HostMessage.Config,
    private val onRendered: (ptsUs: Long) -> Unit,
    private val onFailure: () -> Unit,
) : AutoCloseable {
    private val codec = createDecoder(config.width, config.height)

    @Volatile
    private var running = true
    private val output: Thread

    init {
        try {
            val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, config.width, config.height)
            format.setInteger(MediaFormat.KEY_PRIORITY, 0)
            // Twice the frame rate, so that the decoder does not take a whole frame's time for each.
            format.setInteger(MediaFormat.KEY_OPERATING_RATE, 120)
            // Frames are never reordered, but Qualcomm decoders hold some back in case they are.
            // Other decoders ignore this key.
            format.setInteger("vendor.qti-ext-dec-picture-order.enable", 1)
            format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, config.width * config.height)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
                codec.codecInfo.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC)
                    .isFeatureSupported(MediaCodecInfo.CodecCapabilities.FEATURE_LowLatency)
            ) {
                format.setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
            }
            codec.configure(format, surface, null, 0)
            codec.start()
            queue(ByteBuffer.wrap(config.parameterSets), 0, MediaCodec.BUFFER_FLAG_CODEC_CONFIG)
        } catch (e: Exception) {
            codec.release()
            throw e
        }
        output = thread(name = "decoder-output", priority = Thread.MAX_PRIORITY) { drain() }
    }

    /** Blocks while the decoder has no room. */
    fun decode(video: Protocol.HostMessage.Video) =
        queue(video.data, video.ptsUs, if (video.keyframe) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)

    private fun queue(data: ByteBuffer, ptsUs: Long, flags: Int) {
        val index = codec.dequeueInputBuffer(1_000_000)
        if (index < 0) throw IOException("The decoder is stuck")
        val buffer = codec.getInputBuffer(index)!!
        val size = data.remaining()
        if (size > buffer.capacity()) throw IOException("Frame of $size bytes does not fit the decoder")
        buffer.clear()
        buffer.put(data)
        codec.queueInputBuffer(index, 0, size, ptsUs, flags)
    }

    private fun drain() {
        val info = MediaCodec.BufferInfo()
        try {
            while (running) {
                var index = codec.dequeueOutputBuffer(info, 50_000)
                if (index < 0) continue
                var pts = info.presentationTimeUs
                // Show only the newest frame if several are ready.
                while (true) {
                    val newer = codec.dequeueOutputBuffer(info, 0)
                    if (newer < 0) break
                    codec.releaseOutputBuffer(index, false)
                    index = newer
                    pts = info.presentationTimeUs
                }
                // With the current time, Android shows only the newest frame at each screen refresh.
                // Without it, frames that arrive faster than that queue up.
                codec.releaseOutputBuffer(index, System.nanoTime())
                onRendered(pts)
            }
        } catch (_: IllegalStateException) {
            // The codec failed.
            if (running) onFailure()
        }
    }

    override fun close() {
        running = false
        output.join()
        codec.release()
    }

    private companion object {
        /** Some phones have a separate low-latency decoder, which is not the default one. */
        fun createDecoder(width: Int, height: Int): MediaCodec {
            val type = MediaFormat.MIMETYPE_VIDEO_AVC
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val lowLatency = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.firstOrNull { info ->
                    !info.isEncoder && info.isHardwareAccelerated && type in info.supportedTypes &&
                        info.getCapabilitiesForType(type).run {
                            isFeatureSupported(MediaCodecInfo.CodecCapabilities.FEATURE_LowLatency) &&
                                videoCapabilities?.isSizeSupported(width, height) == true
                        }
                }
                if (lowLatency != null) return MediaCodec.createByCodecName(lowLatency.name)
            }
            return MediaCodec.createDecoderByType(type)
        }
    }
}
