package com.tapexchange.tap_exchange

import android.app.Activity
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.nfc.NfcAdapter
import android.nfc.Tag
import android.nfc.cardemulation.CardEmulation
import android.nfc.tech.IsoDep
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import java.io.IOException
import kotlin.random.Random

/**
 * Finds another phone by touch. NFC needs one reader and one card, so each phone
 * switches between the two at random intervals until they land on opposite roles.
 * Runs only while the activity is resumed. Everything except the NFC reader
 * callback happens on the main thread.
 */
internal class TouchController(
    private val activity: Activity,
    private val adapter: NfcAdapter,
    serviceId: String,
    private val newIdentity: () -> TouchIdentity,
    private val onTouched: (own: TouchIdentity, peerHello: ByteArray, wasReader: Boolean) -> Unit,
) {
    private val main = Handler(Looper.getMainLooper())
    private val cardEmulation = CardEmulation.getInstance(adapter)
    private val service = ComponentName(activity, TapCardService::class.java)
    private val aid = TouchProtocol.aidFor(serviceId)

    @Volatile private var identity = newIdentity()
    @Volatile private var reading = false
    private var card = newCard()
    private var running = false
    private var connected = false
    private var resting = false
    private var readerTurn = false
    private var lastCardCommand = 0L

    private val switchRole = Runnable { nextRole() }

    /** A link for phones without the app, or null to offer none. */
    var link: LinkTag? = null
        set(value) {
            field = value
            readingLink = false
            register()
        }
    private var readingLink = false

    fun register() = register(activity, adapter, listOfNotNull(aid, link?.let { LinkTag.AID }))

    fun resume() {
        if (running) return
        running = true
        active = this
        // Leaving the app cancels the rest after an exchange, so end it here.
        if (resting) {
            resting = false
            connected = false
        }
        cardEmulation.setPreferredService(activity, service)
        // Stops Android opening other apps when it sees the other phone as a tag.
        val intent = Intent(activity, activity.javaClass).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val flags = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
        adapter.enableForegroundDispatch(
            activity, PendingIntent.getActivity(activity, 0, intent, flags), null, null,
        )
        if (!connected) {
            // Bluetooth may have been switched off and on while the app was away.
            identity = newIdentity()
            card = newCard()
            readerTurn = Random.nextBoolean()
            nextRole()
        }
        Log.i(TAG, "looking for a phone, aid=${aid.toHex()}")
    }

    fun pause() {
        if (!running) return
        running = false
        if (active === this) active = null
        main.removeCallbacksAndMessages(null)
        // Android may already have cleared these if the activity is going away.
        runCatching { adapter.disableReaderMode(activity) }
        runCatching { if (Build.VERSION.SDK_INT >= 35) adapter.resetDiscoveryTechnology(activity) }
        runCatching { adapter.disableForegroundDispatch(activity) }
        runCatching { cardEmulation.unsetPreferredService(activity) }
        Log.i(TAG, "stopped")
    }

    private fun nextRole() {
        if (!running || connected) return
        val cardBusy = SystemClock.elapsedRealtime() - lastCardCommand < BUSY_MS
        if (!reading && !cardBusy) {
            readerTurn = !readerTurn
            if (readerTurn) becomeReader() else becomeCard()
        }
        main.postDelayed(switchRole, Random.nextLong(MIN_TURN_MS, MAX_TURN_MS))
    }

    private fun becomeReader() {
        Log.d(TAG, "role=reader")
        val flags = NfcAdapter.FLAG_READER_NFC_A or NfcAdapter.FLAG_READER_NFC_B or
            NfcAdapter.FLAG_READER_SKIP_NDEF_CHECK or NfcAdapter.FLAG_READER_NO_PLATFORM_SOUNDS
        // Android refuses reader mode while card-only mode is set.
        if (Build.VERSION.SDK_INT >= 35) adapter.resetDiscoveryTechnology(activity)
        adapter.enableReaderMode(activity, ::onPhoneFound, flags, null)
    }

    private fun becomeCard() {
        Log.d(TAG, "role=card")
        adapter.disableReaderMode(activity)
        if (Build.VERSION.SDK_INT >= 35) {
            adapter.setDiscoveryTechnology(
                activity, NfcAdapter.FLAG_READER_DISABLE, NfcAdapter.FLAG_LISTEN_KEEP,
            )
        }
    }

    /** Called on an NFC thread. */
    private fun onPhoneFound(tag: Tag) {
        val link = IsoDep.get(tag) ?: return
        reading = true
        try {
            link.use {
                it.connect()
                it.timeout = 1000
                val own = identity
                val peer = TouchProtocol.runReader(aid, own.hello, it::transceive)
                if (peer == null) Log.i(TAG, "reader: other side is not this app, or refused")
                else main.post { finish(own, peer, wasReader = true) }
            }
        } catch (e: IOException) {
            Log.i(TAG, "reader: phones moved apart (${e.message})")
        } catch (e: SecurityException) {
            Log.i(TAG, "reader: tag is out of date (${e.message})")
        } finally {
            reading = false
        }
    }

    fun onCardCommand(apdu: ByteArray): ByteArray {
        lastCardCommand = SystemClock.elapsedRealtime()
        if (TouchProtocol.isSelect(apdu, LinkTag.AID)) readingLink = true
        else if (TouchProtocol.isSelect(apdu, aid)) readingLink = false
        val link = link
        return if (readingLink && link != null && !connected) link.respond(apdu) else card.respond(apdu)
    }

    fun onCardLinkLost() {
        readingLink = false
        card.linkLost()
    }

    private fun newCard(): CardSession {
        val own = identity
        return CardSession(aid, own.hello) { peer ->
            main.post { finish(own, peer, wasReader = false) }
        }
    }

    private fun finish(own: TouchIdentity, peer: ByteArray, wasReader: Boolean) {
        if (!running || connected) return
        connected = true
        Log.i(TAG, "touched, wasReader=$wasReader")
        // Stay a card that refuses, so one touch is not counted repeatedly.
        main.removeCallbacks(switchRole)
        becomeCard()
        onTouched(own, peer, wasReader)
    }

    /** Stops looking while phones connect another way. Undone by [searchAgain]. */
    fun hold() {
        connected = true
        resting = false
        main.removeCallbacksAndMessages(null)
        if (running) becomeCard()
    }

    /** Looks for the next phone, after a pause so the phones can be moved apart. */
    fun searchAgain() {
        if (!connected) return
        resting = true
        main.postDelayed({
            resting = false
            connected = false
            identity = newIdentity()
            card = newCard()
            nextRole()
        }, REST_MS)
    }

    companion object {
        private const val TAG = "TapExchange"
        private const val MIN_TURN_MS = 400L
        private const val MAX_TURN_MS = 900L
        private const val BUSY_MS = 500L
        private const val REST_MS = 2500L

        @Volatile var active: TouchController? = null
            private set

        /** Tells Android which requests to pass on. It remembers this after the app closes. */
        fun register(context: Context, adapter: NfcAdapter, aids: List<ByteArray>) {
            val emulation = CardEmulation.getInstance(adapter)
            val service = ComponentName(context, TapCardService::class.java)
            val ok = if (aids.isEmpty()) {
                emulation.removeAidsForService(service, CardEmulation.CATEGORY_OTHER)
                true
            } else {
                emulation.registerAidsForService(service, CardEmulation.CATEGORY_OTHER, aids.map { it.toHex() })
            }
            if (!ok) throw FlutterError("nfc_registration_failed", "Android refused to register the NFC service")
        }
    }
}
