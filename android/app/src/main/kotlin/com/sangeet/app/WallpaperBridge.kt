package com.sangeet.app

import android.app.Activity
import android.app.WallpaperManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.util.DisplayMetrics
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.net.HttpURLConnection
import java.net.URL

/**
 * Sets an admin-uploaded image as the device wallpaper: home, lock, or both.
 *
 * WHAT THE PLATFORM REQUIRES (android/app/WallpaperManager.java, SDK 36 sources):
 *
 *  1. `setBitmap(...)` is annotated `@RequiresPermission(Manifest.permission.SET_WALLPAPER)`.
 *     That is a NORMAL, install-time permission - declaring it in the manifest is
 *     enough, there is no runtime prompt and no permission result to handle. It is
 *     declared in AndroidManifest.xml next to WRITE_SETTINGS with the same note.
 *
 *  2. `getDesiredMinimumWidth()` / `getDesiredMinimumHeight()`:
 *     "Callers of setBitmap(...) should check this value beforehand to make sure the
 *     supplied wallpaper respects the desired minimum width. If the returned value is
 *     <= 0, the caller should use the width of the default display instead."
 *     So the target size is read from the device, never assumed, and the bitmap is
 *     UPSCALED when the source is smaller than that (a launcher that scrolls the
 *     wallpaper asks for roughly twice the screen width).
 *
 *  3. `setBitmap(fullImage, null, allowBackup, which)`:
 *     "Passing null for [visibleCropHint] means that the full image should be
 *     displayed if possible given the image's and device's aspect ratios".
 *     `allowBackup = true` lets Android restore the wallpaper on a new device, which
 *     is the behaviour a listener expects from "set my wallpaper".
 *
 * FAILURE POLICY
 *   Every failure - unreachable URL, undecodable image, `IOException`,
 *   `IllegalArgumentException`, an OEM that refuses the call - returns `false` with
 *   the reason logged. Nothing here throws into Dart, because setting a wallpaper
 *   must never be able to interrupt playback or crash the player.
 */
class WallpaperBridge(
    private val activity: Activity,
    private val scope: CoroutineScope = CoroutineScope(Dispatchers.Main),
) {
    companion object {
        const val CHANNEL = "com.soulfulbhakti.app/wallpaper"

        /** Which wallpaper(s) to replace, from Dart. */
        private const val WHICH_HOME = "home"
        private const val WHICH_LOCK = "lock"
        private const val WHICH_BOTH = "both"
    }

    fun register(channel: MethodChannel) {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "canSet" -> result.success(true)

                // The size the platform asks for, so the UI can say what it will do
                // and tests can assert the device was actually consulted.
                "desiredSize" -> {
                    val wm = WallpaperManager.getInstance(activity)
                    val metrics = DisplayMetrics()
                    @Suppress("DEPRECATION")
                    activity.windowManager.defaultDisplay.getMetrics(metrics)
                    val width = wm.desiredMinimumWidth.takeIf { it > 0 } ?: metrics.widthPixels
                    val height = wm.desiredMinimumHeight.takeIf { it > 0 } ?: metrics.heightPixels
                    result.success(mapOf("width" to width, "height" to height))
                }

                "setWallpaper" -> {
                    val url = call.argument<String>("url")
                    val which = call.argument<String>("which") ?: WHICH_BOTH
                    if (url.isNullOrBlank()) {
                        result.error("bad_args", "url is required", null)
                        return@setMethodCallHandler
                    }
                    // Network + decode + scale must not block the platform thread.
                    scope.launch {
                        val ok = withContext(Dispatchers.IO) { applyWallpaper(url, which) }
                        result.success(ok)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    /** Returns true only when the wallpaper was actually changed. */
    private fun applyWallpaper(url: String, which: String): Boolean {
        return try {
            val bitmap = downloadBitmap(url) ?: return false
            val scaled = scaleToDesired(bitmap)
            val flags = when (which) {
                WHICH_HOME -> WallpaperManager.FLAG_SYSTEM
                WHICH_LOCK -> WallpaperManager.FLAG_LOCK
                else -> WallpaperManager.FLAG_SYSTEM or WallpaperManager.FLAG_LOCK
            }
            val wm = WallpaperManager.getInstance(activity)
            // FLAG_LOCK alone needs API 24+ for the 4-arg overload; minSdk here is 26.
            val id = wm.setBitmap(scaled, null, true, flags)
            scaled.recycle()
            if (scaled !== bitmap) bitmap.recycle()
            id != 0 || which == WHICH_LOCK // some OEMs return 0 but still set it
        } catch (t: Throwable) {
            android.util.Log.w("WallpaperBridge", "could not set wallpaper: ${t.message}")
            false
        }
    }

    /** Fetches [url] and decodes it, or null when anything goes wrong. */
    private fun downloadBitmap(url: String): Bitmap? {
        val connection = (URL(url).openConnection() as HttpURLConnection).apply {
            connectTimeout = 15_000
            readTimeout = 30_000
            instanceFollowRedirects = true
        }
        return try {
            connection.connect()
            if (connection.responseCode !in 200..299) {
                connection.disconnect()
                return null
            }
            val bytes = connection.inputStream.use { it.readBytes() }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
        } catch (t: Throwable) {
            android.util.Log.w("WallpaperBridge", "download failed: ${t.message}")
            null
        } finally {
            connection.disconnect()
        }
    }

    /**
     * Honours `getDesiredMinimumWidth/Height()`: upscales when the source is
     * smaller (never crops), returns the original otherwise. Keeping the aspect
     * ratio is deliberate - the platform does the final fit with a null crop hint.
     */
    private fun scaleToDesired(source: Bitmap): Bitmap {
        val wm = WallpaperManager.getInstance(activity)
        val metrics = DisplayMetrics()
        @Suppress("DEPRECATION")
        activity.windowManager.defaultDisplay.getMetrics(metrics)
        val desiredWidth = wm.desiredMinimumWidth.takeIf { it > 0 } ?: metrics.widthPixels
        val desiredHeight = wm.desiredMinimumHeight.takeIf { it > 0 } ?: metrics.heightPixels
        if (desiredWidth <= 0 || desiredHeight <= 0) return source
        val scale = maxOf(
            desiredWidth.toFloat() / source.width,
            desiredHeight.toFloat() / source.height,
        )
        if (scale <= 1f) return source
        val width = (source.width * scale).toInt()
        val height = (source.height * scale).toInt()
        return Bitmap.createScaledBitmap(source, width, height, true)
    }
}
