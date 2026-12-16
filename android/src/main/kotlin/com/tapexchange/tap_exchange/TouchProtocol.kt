package com.tapexchange.tap_exchange

import java.security.MessageDigest

/**
 * The messages two phones swap over NFC:
 *   1. SELECT  - reader asks for this app's service
 *   2. HELLO   - both sides swap one-time public keys
 *   3. CONFIRM - reader tells the card it received the key
 */
internal object TouchProtocol {
    /** Bluetooth port (1 byte) and uncompressed P-256 public key (65 bytes). */
    const val HELLO_SIZE = 66
    private const val VERSION: Byte = 1
    private const val CLA: Byte = 0x80.toByte()
    private const val INS_HELLO: Byte = 0x10
    private const val INS_CONFIRM: Byte = 0x20

    val OK = byteArrayOf(0x90.toByte(), 0x00)
    val REFUSED = byteArrayOf(0x69, 0x85.toByte())

    /** NFC service address, unique per serviceId so different apps never connect. */
    fun aidFor(serviceId: String): ByteArray =
        byteArrayOf(0xF0.toByte()) + sha256(serviceId.toByteArray()).copyOf(15)

    fun select(aid: ByteArray) =
        byteArrayOf(0x00, 0xA4.toByte(), 0x04, 0x00, aid.size.toByte()) + aid + 0x00

    fun hello(own: ByteArray) =
        byteArrayOf(CLA, INS_HELLO, VERSION, 0x00, own.size.toByte()) + own + 0x00

    val confirm = byteArrayOf(CLA, INS_CONFIRM, VERSION, 0x00)

    fun isSelect(apdu: ByteArray, aid: ByteArray) =
        apdu.size >= 5 + aid.size &&
            apdu[0] == 0x00.toByte() && apdu[1] == 0xA4.toByte() && apdu[2] == 0x04.toByte() &&
            apdu[4].toInt() == aid.size && apdu.copyOfRange(5, 5 + aid.size).contentEquals(aid)

    /** The other phone's hello, or null if it is not a valid one. */
    fun readHello(apdu: ByteArray): ByteArray? {
        if (apdu.size < 5 + HELLO_SIZE || apdu[0] != CLA || apdu[1] != INS_HELLO) return null
        if (apdu[2] != VERSION || apdu[4].toInt() != HELLO_SIZE) return null
        return apdu.copyOfRange(5, 5 + HELLO_SIZE)
    }

    fun isConfirm(apdu: ByteArray) =
        apdu.size >= 4 && apdu[0] == CLA && apdu[1] == INS_CONFIRM && apdu[2] == VERSION

    /** Body of a successful response, or null if the other phone refused. */
    fun body(response: ByteArray): ByteArray? {
        if (response.size < 2) return null
        val end = response.size - 2
        return if (response.copyOfRange(end, response.size).contentEquals(OK)) response.copyOf(end) else null
    }

    /** Same result on both phones, whichever one was the reader. */
    fun sessionId(a: ByteArray, b: ByteArray): ByteArray {
        val aFirst = a.toHex() <= b.toHex()
        return sha256(if (aFirst) a + b else b + a)
    }

    /** Runs the reader side. Returns the other phone's hello, or null if refused. */
    fun runReader(aid: ByteArray, own: ByteArray, transceive: (ByteArray) -> ByteArray): ByteArray? {
        body(transceive(select(aid))) ?: return null
        val peer = body(transceive(hello(own))) ?: return null
        if (peer.size != HELLO_SIZE) return null
        body(transceive(confirm)) ?: return null
        return peer
    }

    private fun sha256(data: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(data)
}

internal fun ByteArray.toHex() = joinToString("") { "%02X".format(it) }

/** The card side of one touch. */
internal class CardSession(
    private val aid: ByteArray,
    private val own: ByteArray,
    private val onDone: (ByteArray) -> Unit,
) {
    private var selected = false
    private var peer: ByteArray? = null
    private var done = false

    fun respond(apdu: ByteArray): ByteArray {
        if (done) return TouchProtocol.REFUSED
        if (TouchProtocol.isSelect(apdu, aid)) {
            selected = true
            peer = null
            return TouchProtocol.OK
        }
        if (!selected) return TouchProtocol.REFUSED
        TouchProtocol.readHello(apdu)?.let {
            peer = it
            return own + TouchProtocol.OK
        }
        val other = peer
        if (other != null && TouchProtocol.isConfirm(apdu)) {
            done = true
            onDone(other)
            return TouchProtocol.OK
        }
        return TouchProtocol.REFUSED
    }

    fun linkLost() {
        selected = false
        peer = null
    }
}
