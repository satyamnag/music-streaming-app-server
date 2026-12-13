package com.sangeet.app

import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.media.MediaMetadataRetriever
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

/**
 * Sets a downloaded MP3 as the device ringtone, notification sound or alarm.
 *
 * Two Android constraints shape this bridge:
 *
 *  1. `WRITE_SETTINGS` is a **special** permission. Apps targeting API 23+ must
 *     have the user grant it through the system screen
 *     (`Settings.ACTION_MANAGE_WRITE_SETTINGS`); it is not a runtime prompt.
 *     We check `Settings.System.canWrite()` first and only launch the screen
 *     when it is genuinely needed.
 *
 *  2. The sound must be reachable as a `content://` URI, so the MP3 is copied
 *     into the shared MediaStore (Ringtones collection) before being set.
 *     `RingtoneManager` cannot reference an app-private file path.
 *
 * Ringtones are MP3 only: Android's `RingtoneManager` does not accept `.opus`,
 * which is why a track carries a separate ringtone file.
 */
class RingtoneBridge(
    private val activity: Activity,
    private val scope: CoroutineScope = CoroutineScope(Dispatchers.Main),
) {
    companion object {
        const val CHANNEL = "com.soulfulbhakti.app/ringtone"

        /**
         * A sanity band for a ringtone clip, NOT the 25-30 s rule itself.
         *
         * The rule is enforced frame-exactly in `RingtoneRules` (Dart) before any
         * bytes are written; this band only stops a file that is obviously not a
         * ringtone clip (the whole song, or a fraction of a second) from being
         * adopted into the system's ringtone list if the Dart side is wrong or
         * bypassed.
         *
         * It is deliberately wider than the rule because Android estimates an
         * MP3's length from its bitrate and any Xing header, and a cut clip has
         * no header that describes it: measured with ffprobe on real
         * ffmpeg-encoded VBR files, a true 25.0 s clip reports 24.5 s and a true
         * 30.0 s clip reports 35.2 s. Refusing on those estimates would reject
         * ringtones that are provably in range.
         */
        private const val CLIP_PLAUSIBLE_MIN_MS = 10_000L
        private const val CLIP_PLAUSIBLE_MAX_MS = 60_000L

        /** Where the last custom clip we inserted is remembered, for cleanup. */
        private const val PREFS = "ringtone_bridge"
        private const val KEY_LAST_CUSTOM_CLIP = "last_custom_clip_uri"
    }

    fun register(channel: MethodChannel) {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "canWrite" -> result.success(Settings.System.canWrite(activity))

                "requestWrite" -> {
                    try {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_WRITE_SETTINGS,
                            Uri.parse("package:" + activity.packageName),
                        )
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        activity.startActivity(intent)
                        result.success(true)
                    } catch (t: Throwable) {
                        // Some OEM builds do not expose this screen; report the
                        // failure instead of crashing the player.
                        result.error("no_settings_screen", t.message, null)
                    }
                }

                "setRingtone" -> {
                    val url = call.argument<String>("url")
                    val type = call.argument<String>("type") ?: "ringtone"
                    if (url.isNullOrBlank()) {
                        result.error("bad_args", "url is required", null)
                        return@setMethodCallHandler
                    }
                    // Network + disk work must not block the platform thread.
                    scope.launch {
                        val ok = withContext(Dispatchers.IO) { applyRingtone(url, type) }
                        result.success(ok)
                    }
                }

                // A custom clip that Dart already cut and verified. The bytes
                // never leave the device: Dart writes them to its own cache and
                // this side copies that file into the shared media store.
                "setRingtoneFile" -> {
                    val path = call.argument<String>("path")
                    val type = call.argument<String>("type") ?: "ringtone"
                    // Frame-exact length from Dart; Android's own reader only
                    // estimates it (see CLIP_PLAUSIBLE_MIN_MS).
                    val durationMs =
                        ((call.arguments as? Map<*, *>)?.get("durationMs") as? Number)
                            ?.toLong()
                    // The name the system Ringtone list shows (owner, 2026-12-12):
                    // `soulfulbhakti-ringtone-<trackname>-<from>-<to>`. Built and
                    // sanitised in Dart; null/blank keeps the old timestamp name, so an
                    // older client still works.
                    val displayName = call.argument<String>("displayName")
                    if (path.isNullOrBlank()) {
                        result.error("bad_args", "path is required", null)
                        return@setMethodCallHandler
                    }
                    scope.launch {
                        val ok = withContext(Dispatchers.IO) {
                            applyRingtoneFile(path, type, durationMs, displayName)
                        }
                        result.success(ok)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    /** Returns true only when the sound was actually set. */
    private fun applyRingtone(url: String, type: String): Boolean {
        if (!Settings.System.canWrite(activity)) return false
        return try {
            val contentUri = downloadToMediaStore(url) ?: return false
            RingtoneManager.setActualDefaultRingtoneUri(
                activity,
                ringtoneType(type),
                contentUri,
            )
            true
        } catch (t: Throwable) {
            false
        }
    }

    /**
     * Adopts a clip Dart already cut and verified, as the chosen system sound.
     *
     * The 25-30 s rule is enforced frame-exactly in Dart before the clip is
     * written. This side refuses a file whose length is missing or outside a
     * plausible ringtone band, and stores that exact length in the media store,
     * because the platform cannot measure a cut clip accurately by itself.
     *
     * Every custom clip is repeatable with no limit; this method keeps no
     * counter.
     */
    private fun applyRingtoneFile(
        path: String,
        type: String,
        durationMs: Long?,
        displayName: String? = null,
    ): Boolean {
        if (!Settings.System.canWrite(activity)) return false

        val file = File(path)
        if (!file.isFile || file.length() <= 0L) return false

        // Prefer the frame-exact length Dart measured; fall back to the
        // platform estimate only when it was not supplied.
        val clipMs = durationMs ?: durationMsOf(file) ?: return false
        if (clipMs < CLIP_PLAUSIBLE_MIN_MS || clipMs > CLIP_PLAUSIBLE_MAX_MS) {
            return false
        }

        val contentUri = copyFileToMediaStore(file, clipMs, displayName) ?: return false
        return try {
            RingtoneManager.setActualDefaultRingtoneUri(
                activity,
                ringtoneType(type),
                contentUri,
            )
            rememberCustomClip(contentUri)
            true
        } catch (t: Throwable) {
            // A row that could not be made the default is useless; drop it.
            try {
                activity.contentResolver.delete(contentUri, null, null)
            } catch (_: Throwable) {
            }
            false
        }
    }

    /** Which `RingtoneManager` default [type] names. */
    private fun ringtoneType(type: String): Int = when (type) {
        "notification" -> RingtoneManager.TYPE_NOTIFICATION
        "alarm" -> RingtoneManager.TYPE_ALARM
        else -> RingtoneManager.TYPE_RINGTONE
    }

    /**
     * Duration of [file] in milliseconds, or null when the platform cannot
     * report one.
     *
     * Null is deliberately NOT a refusal: an unreadable duration must not block
     * a clip Dart has already measured frame by frame. A duration that IS
     * reported and is outside 25-30 s is a refusal.
     */
    private fun durationMsOf(file: File): Long? {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(file.absolutePath)
            retriever
                .extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull()
        } catch (t: Throwable) {
            null
        } finally {
            try {
                retriever.release()
            } catch (_: Throwable) {
            }
        }
    }

    /**
     * A filename-safe version of [requested], or null when nothing usable is left.
     *
     * Letters and digits of ANY script are kept - the catalogue is Telugu, and a clip
     * that reads as the actual song's name is the point of this - while every other
     * character, including `/`, `\` and `:`, collapses to a single `-`. That keeps the
     * name legal for the media store and makes it impossible for a track title to steer
     * the file anywhere but the ringtones folder.
     */
    private fun safeDisplayName(requested: String): String? {
        val cleaned = requested
            // Same rule as Dart, PLUS the dot and the hyphen, which are legal in a
            // filename and MEANINGFUL in the name we build:
            // `soulfulbhakti-ringtone-<track>-<from>-<to>.mp3` separates the two times
            // with `-` and writes each as `minutes.seconds`.
            //
            // Measured on the device (2026-12-12): a sanitiser that kept only letters and
            // digits turned `...-vaade-veedu-2.38-3.05.mp3` into
            // `...-vaade-veedu-2-38-3-05-mp3.mp3` - the times lost their separator and the
            // extension was mangled into `-mp3` before `.mp3` was appended again. `\p{M}`
            // is kept for Telugu, whose vowel signs are marks, not letters.
            .replace(Regex("""[^\p{L}\p{N}\p{M}.\-]+"""), "-")
            .trim('-', '.', ' ')
            .take(120)
        if (cleaned.isEmpty()) return null
        return if (cleaned.endsWith(".mp3", ignoreCase = true)) cleaned else "$cleaned.mp3"
    }

    /**
     * Copies [file] into the shared media store and returns its content URI.
     *
     * [durationMs] is written to the row so the system's ringtone list shows the
     * clip's real length rather than a bitrate-based estimate of it.
     */
    private fun copyFileToMediaStore(
        file: File,
        durationMs: Long,
        requestedName: String? = null,
    ): Uri? {
        // The name the phone's Sounds list shows (owner, 2026-12-12):
        // `soulfulbhakti-ringtone-<trackname>-<from>-<to>`. Dart builds it; this side
        // strips anything unsafe for a filename, so a title can never become a path,
        // and falls back to the old timestamp name when there is none.
        val displayName = requestedName?.let(::safeDisplayName)
            ?: "soulfulbhakti-custom-ringtone-${System.currentTimeMillis()}.mp3"
        val values = ContentValues().apply {
            put(MediaStore.Audio.Media.DISPLAY_NAME, displayName)
            put(MediaStore.Audio.Media.MIME_TYPE, "audio/mpeg")
            put(MediaStore.Audio.Media.IS_RINGTONE, true)
            put(MediaStore.Audio.Media.IS_NOTIFICATION, true)
            put(MediaStore.Audio.Media.IS_ALARM, true)
            put(MediaStore.Audio.Media.DURATION, durationMs)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.Audio.Media.RELATIVE_PATH, Environment.DIRECTORY_RINGTONES)
            }
        }

        val resolver = activity.contentResolver
        val collection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        } else {
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        }

        val uri = resolver.insert(collection, values) ?: return null
        try {
            val out = resolver.openOutputStream(uri)
                ?: throw IllegalStateException("no output stream")
            out.use { sink -> file.inputStream().use { it.copyTo(sink) } }
        } catch (t: Throwable) {
            // A partial file would be unusable as a ringtone; remove it.
            try {
                resolver.delete(uri, null, null)
            } catch (_: Throwable) {
            }
            return null
        }
        return uri
    }

    /**
     * Remembers the clip just installed and removes the previous one.
     *
     * Setting a custom ringtone any number of times would otherwise leave one
     * ~half-megabyte MP3 behind per attempt. Only the clip this bridge created
     * is ever considered, and only when the platform is no longer using it as a
     * default sound - deleting the sound that is currently set would silence
     * the phone instead of tidying it.
     */
    private fun rememberCustomClip(uri: Uri) {
        try {
            val prefs = activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val previous = prefs.getString(KEY_LAST_CUSTOM_CLIP, null)
            prefs.edit().putString(KEY_LAST_CUSTOM_CLIP, uri.toString()).apply()

            if (previous == null || previous == uri.toString()) return

            val types = intArrayOf(
                RingtoneManager.TYPE_RINGTONE,
                RingtoneManager.TYPE_NOTIFICATION,
                RingtoneManager.TYPE_ALARM,
            )
            for (type in types) {
                val current = RingtoneManager.getActualDefaultRingtoneUri(activity, type)
                if (current != null && current.toString() == previous) return
            }
            activity.contentResolver.delete(Uri.parse(previous), null, null)
        } catch (t: Throwable) {
            // Storage hygiene only: cleanup must never fail a successful set.
        }
    }

    /** Downloads [url] into the shared MediaStore and returns its content URI. */
    private fun downloadToMediaStore(url: String): Uri? {
        val connection = (URL(url).openConnection() as HttpURLConnection).apply {
            connectTimeout = 15_000
            readTimeout = 30_000
            instanceFollowRedirects = true
        }
        connection.connect()
        if (connection.responseCode !in 200..299) {
            connection.disconnect()
            return null
        }

        val displayName = "soulfulbhakti-ringtone-${System.currentTimeMillis()}.mp3"
        val values = ContentValues().apply {
            put(MediaStore.Audio.Media.DISPLAY_NAME, displayName)
            put(MediaStore.Audio.Media.MIME_TYPE, "audio/mpeg")
            put(MediaStore.Audio.Media.IS_RINGTONE, true)
            put(MediaStore.Audio.Media.IS_NOTIFICATION, true)
            put(MediaStore.Audio.Media.IS_ALARM, true)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.Audio.Media.RELATIVE_PATH, Environment.DIRECTORY_RINGTONES)
            }
        }

        val resolver = activity.contentResolver
        val collection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        } else {
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        }

        val uri = resolver.insert(collection, values)
        if (uri == null) {
            connection.disconnect()
            return null
        }

        try {
            val out = resolver.openOutputStream(uri)
            if (out == null) {
                resolver.delete(uri, null, null)
                connection.disconnect()
                return null
            }
            out.use { sink -> connection.inputStream.use { it.copyTo(sink) } }
        } catch (t: Throwable) {
            // A partial file would be unusable as a ringtone; remove it.
            resolver.delete(uri, null, null)
            connection.disconnect()
            return null
        }
        connection.disconnect()
        return uri
    }
}
