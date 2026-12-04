package com.sangeet.app

import android.content.Context
import android.os.RemoteException
import com.android.installreferrer.api.InstallReferrerClient
import com.android.installreferrer.api.InstallReferrerStateListener
import io.flutter.plugin.common.MethodChannel

/**
 * Reads the Google Play Install Referrer once on first launch and hands the
 * parsed parameters to Flutter.
 *
 * Two different links both ride the same Play referrer string:
 *
 *   Affiliate QR:
 *     https://play.google.com/store/apps/details?id=com.soulfulbhakti.app
 *         &referrer=utm_source=<REFERRER_CODE>
 *
 *   Shared track:
 *     https://play.google.com/store/apps/details?id=com.soulfulbhakti.app
 *         &referrer=utm_term%3D<TRACK_ID>
 *
 * Both parameters are parsed from ONE read and returned together, because the
 * Install Referrer API is only available for a limited window after install
 * (90 days per Google) and must be read exactly once: two separate reads would
 * race and one of them would lose the referrer.
 *
 * The returned map is:
 *   "referrer" -> the raw referrer string ("" when there is none)
 *   "code"     -> utm_source, the affiliate code, or null
 *   "trackId"  -> utm_term, the shared track id, or null
 *
 * A raw referrer of "" means the API answered but the install carried no
 * referrer (an ordinary Play install). Flutter uses that to decide whether a
 * later launch should try again.
 */
class ReferrerBridge(private val context: Context) {

    /**
     * Queries the install referrer and calls [onResult] with the parsed
     * parameters, or null when the API is unavailable (no Play Store, or the
     * window has elapsed).
     */
    fun readReferrer(onResult: (Map<String, String?>?) -> Unit) {
        val client = InstallReferrerClient.newBuilder(context).build()
        val listener = object : InstallReferrerStateListener {
            override fun onInstallReferrerSetupFinished(responseCode: Int) {
                when (responseCode) {
                    InstallReferrerClient.InstallReferrerResponse.OK -> {
                        try {
                            val details = client.installReferrer
                            val referrer = details?.installReferrer.orEmpty()
                            client.endConnection()
                            onResult(parseReferrer(referrer))
                        } catch (e: RemoteException) {
                            try { client.endConnection() } catch (_: Exception) {}
                            onResult(null)
                        }
                    }
                    else -> {
                        // Not available: no Play Store, referrer not set, or
                        // the 90-day window has elapsed. Not an error.
                        try { client.endConnection() } catch (_: Exception) {}
                        onResult(null)
                    }
                }
            }

            override fun onInstallReferrerServiceDisconnected() {
                onResult(null)
            }
        }
        client.startConnection(listener)
    }

    /**
     * Extracts `utm_source` and `utm_term` from an install-referrer string.
     * Handles both URL-encoded and raw forms, e.g.:
     *   "utm_source=YT-CHANNEL1"                  -> code = "YT-CHANNEL1"
     *   "utm_term%3D<trackId>"                    -> trackId = "<trackId>"
     *   "utm_source=A&utm_term=B"                 -> both
     */
    private fun parseReferrer(referrer: String): Map<String, String?> {
        val result = HashMap<String, String?>()
        result["referrer"] = referrer
        result["code"] = null
        result["trackId"] = null
        if (referrer.isEmpty()) return result

        val decoded = android.net.Uri.decode(referrer)
        // Split on & (the referrer is form-encoded query-ish text, not a full URL)
        for (pair in decoded.split('&')) {
            val parts = pair.split('=', limit = 2)
            if (parts.size != 2) continue
            val value = parts[1].trim()
            if (value.isEmpty()) continue
            when (parts[0].trim()) {
                "utm_source" -> result["code"] = value
                "utm_term" -> result["trackId"] = value
            }
        }
        return result
    }

    companion object {
        const val CHANNEL_REFERRER = "com.soulfulbhakti.app/install_referrer"

        /** Registers the method channel handler on [channel]. */
        fun register(channel: MethodChannel, context: Context) {
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    // Both parameters in one read. `getReferrerCode` is kept so
                    // an older Dart build paired with this one still works.
                    "getReferrerParams", "getReferrerCode" -> {
                        val bridge = ReferrerBridge(context)
                        bridge.readReferrer { params ->
                            if (call.method == "getReferrerCode") {
                                result.success(params?.get("code"))
                            } else {
                                result.success(params)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }
}
