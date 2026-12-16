package com.tapexchange.tap_exchange

import android.media.AudioAttributes
import android.nfc.cardemulation.HostApduService
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.util.Log

/**
 * Called by Android when another phone reads this one. Android starts it even if
 * the app is closed; then it can only offer the saved link.
 */
class TapCardService : HostApduService() {
    private var savedTag: LinkTag? = null
    private var lastRead = 0L

    override fun processCommandApdu(apdu: ByteArray, extras: Bundle?): ByteArray {
        TouchController.active?.let { return it.onCardCommand(apdu) }
        if (TouchProtocol.isSelect(apdu, LinkTag.AID)) {
            savedTag = SavedLink.get(this)?.let { url -> LinkTag(url, ::onRead) }
        }
        return savedTag?.respond(apdu) ?: TouchProtocol.REFUSED
    }

    override fun onDeactivated(reason: Int) {
        savedTag = null
        TouchController.active?.onCardLinkLost()
    }

    private fun onRead() {
        val now = SystemClock.elapsedRealtime()
        if (now - lastRead < 2000) return // One touch can be read more than once.
        lastRead = now
        Log.i("TapExchange", "link read while the app is closed")
        val buzz = VibrationEffect.createOneShot(150, VibrationEffect.DEFAULT_AMPLITUDE)
        val vibrator = getSystemService(Vibrator::class.java) ?: return
        // Android ignores vibration from a closed app unless it is marked as a notification.
        if (Build.VERSION.SDK_INT >= 33) {
            vibrator.vibrate(buzz, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_NOTIFICATION))
        } else {
            vibrator.vibrate(
                buzz, AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build(),
            )
        }
    }
}
