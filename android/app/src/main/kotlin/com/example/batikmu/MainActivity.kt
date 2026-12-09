package com.example.batikmu

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    private val imageExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "batikmu/image_converter",
        ).setMethodCallHandler { call, result ->
            if (call.method != "encodeWebp") {
                result.notImplemented()
                return@setMethodCallHandler
            }

            val bytes = call.argument<ByteArray>("bytes")
            val quality = call.argument<Int>("quality") ?: 82
            val maxDimension = call.argument<Int>("maxDimension") ?: 1080

            if (bytes == null || bytes.isEmpty()) {
                result.error("INVALID_ARGS", "Image bytes cannot be empty", null)
                return@setMethodCallHandler
            }

            imageExecutor.execute {
                try {
                    val webpBytes = encodeToWebp(bytes, quality, maxDimension)
                    mainHandler.post { result.success(webpBytes) }
                } catch (e: Exception) {
                    mainHandler.post {
                        result.error("ENCODE_FAILED", e.message, null)
                    }
                }
            }
        }
    }

    private fun encodeToWebp(
        sourceBytes: ByteArray,
        quality: Int,
        maxDimension: Int,
    ): ByteArray {
        val decoded = BitmapFactory.decodeByteArray(sourceBytes, 0, sourceBytes.size)
            ?: throw IllegalArgumentException("Failed to decode bitmap")

        var oriented: Bitmap = decoded
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                val exif = ExifInterface(ByteArrayInputStream(sourceBytes))
                val orientation = exif.getAttributeInt(
                    ExifInterface.TAG_ORIENTATION,
                    ExifInterface.ORIENTATION_NORMAL,
                )
                val rotationDegrees = when (orientation) {
                    ExifInterface.ORIENTATION_ROTATE_90 -> 90f
                    ExifInterface.ORIENTATION_ROTATE_180 -> 180f
                    ExifInterface.ORIENTATION_ROTATE_270 -> 270f
                    else -> 0f
                }
                if (rotationDegrees != 0f) {
                    val matrix = Matrix().apply { postRotate(rotationDegrees) }
                    oriented = Bitmap.createBitmap(
                        decoded,
                        0,
                        0,
                        decoded.width,
                        decoded.height,
                        matrix,
                        true,
                    )
                    if (oriented != decoded) {
                        decoded.recycle()
                    }
                }
            }

            var scaled: Bitmap = oriented
            val maxSide = max(oriented.width, oriented.height)
            if (maxDimension > 0 && maxSide > maxDimension) {
                val ratio = maxDimension.toFloat() / maxSide.toFloat()
                val targetW = max(1, (oriented.width * ratio).roundToInt())
                val targetH = max(1, (oriented.height * ratio).roundToInt())
                scaled = Bitmap.createScaledBitmap(oriented, targetW, targetH, true)
                if (scaled != oriented) {
                    oriented.recycle()
                }
            }

            val outputStream = ByteArrayOutputStream()
            val format = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                Bitmap.CompressFormat.WEBP_LOSSY
            } else {
                @Suppress("DEPRECATION")
                Bitmap.CompressFormat.WEBP
            }
            val ok = scaled.compress(format, quality.coerceIn(1, 100), outputStream)
            if (scaled != decoded && !scaled.isRecycled) {
                scaled.recycle()
            } else if (!decoded.isRecycled) {
                decoded.recycle()
            }
            if (!ok) {
                throw IllegalStateException("Bitmap.compress(WEBP) returned false")
            }
            return outputStream.toByteArray()
        } catch (e: Exception) {
            if (!decoded.isRecycled) decoded.recycle()
            if (oriented != decoded && !oriented.isRecycled) oriented.recycle()
            throw e
        }
    }

    override fun onDestroy() {
        imageExecutor.shutdown()
        super.onDestroy()
    }
}
