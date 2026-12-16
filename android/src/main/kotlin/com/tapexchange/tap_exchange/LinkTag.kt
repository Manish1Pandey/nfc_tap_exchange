package com.tapexchange.tap_exchange

/**
 * Makes this phone look like a read-only NFC tag holding one link (NFC Forum
 * Type 4), so phones without the app can open it.
 */
internal class LinkTag(url: String, private val onRead: () -> Unit) {
    private val ndef: ByteArray
    private val capabilities: ByteArray
    private var file: ByteArray? = null

    init {
        val (code, rest) = when {
            url.startsWith("https://") -> 0x04 to url.removePrefix("https://")
            url.startsWith("http://") -> 0x03 to url.removePrefix("http://")
            else -> throw IllegalArgumentException("the link must start with https:// or http://")
        }
        val link = byteArrayOf(code.toByte()) + rest.toByteArray()
        require(link.size <= MAX_LINK) { "the link is longer than $MAX_LINK bytes" }
        // A record of 255 bytes or less uses a 1-byte length, longer ones 4 bytes.
        val record = if (link.size < 256) {
            byteArrayOf(0xD1.toByte(), 0x01, link.size.toByte(), 0x55) + link
        } else {
            byteArrayOf(0xC1.toByte(), 0x01, 0, 0) + link.size.twoBytes() + 0x55 + link
        }
        ndef = record.size.twoBytes() + record
        // Size 15, version 2.0, read up to 255 and write up to 255 bytes at a time,
        // then: file E104, its size, readable, not writable.
        capabilities = byteArrayOf(0x00, 0x0F, 0x20, 0x00, -1, 0x00, -1, 0x04, 0x06) +
            NDEF_FILE + ndef.size.twoBytes() + byteArrayOf(0x00, -1)
    }

    fun respond(apdu: ByteArray): ByteArray = when {
        apdu.size < 5 -> NOT_FOUND
        apdu[1] == 0xA4.toByte() -> select(apdu)
        apdu[1] == 0xB0.toByte() -> read(apdu)
        else -> UNSUPPORTED
    }

    private fun select(apdu: ByteArray): ByteArray {
        if (TouchProtocol.isSelect(apdu, AID)) {
            file = null
            return TouchProtocol.OK
        }
        val end = 5 + (apdu[4].toInt() and 0xFF)
        if (apdu[2] == 0x04.toByte() || apdu.size < end) return NOT_FOUND
        val name = apdu.copyOfRange(5, end)
        file = when {
            name.contentEquals(CAPABILITY_FILE) -> capabilities
            name.contentEquals(NDEF_FILE) -> ndef
            else -> return NOT_FOUND
        }
        return TouchProtocol.OK
    }

    private fun read(apdu: ByteArray): ByteArray {
        val data = file ?: return NOT_FOUND
        val offset = ((apdu[2].toInt() and 0xFF) shl 8) or (apdu[3].toInt() and 0xFF)
        if (offset > data.size) return WRONG_OFFSET
        val asked = (apdu[4].toInt() and 0xFF).let { if (it == 0) 256 else it }
        val end = minOf(data.size, offset + asked)
        if (data === ndef && end == data.size) onRead()
        return data.copyOfRange(offset, end) + TouchProtocol.OK
    }

    companion object {
        const val MAX_LINK = 1500
        val AID = byteArrayOf(0xD2.toByte(), 0x76, 0x00, 0x00, 0x85.toByte(), 0x01, 0x01)
        private val CAPABILITY_FILE = byteArrayOf(0xE1.toByte(), 0x03)
        private val NDEF_FILE = byteArrayOf(0xE1.toByte(), 0x04)
        private val NOT_FOUND = byteArrayOf(0x6A, 0x82.toByte())
        private val WRONG_OFFSET = byteArrayOf(0x6B, 0x00)
        private val UNSUPPORTED = byteArrayOf(0x6D, 0x00)

        private fun Int.twoBytes() = byteArrayOf((this shr 8).toByte(), toByte())
    }
}
