package com.tapexchange.tap_exchange

import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotNull

internal class LinkTagTest {
    /** Reads a tag the way a phone does. */
    private fun readLink(tag: LinkTag): String {
        fun ask(vararg bytes: Int) = assertNotNull(TouchProtocol.body(tag.respond(ByteArray(bytes.size) { bytes[it].toByte() })))
        assertNotNull(TouchProtocol.body(tag.respond(TouchProtocol.select(LinkTag.AID))))
        ask(0x00, 0xA4, 0x00, 0x0C, 0x02, 0xE1, 0x03)
        val cc = ask(0x00, 0xB0, 0x00, 0x00, 0x0F)
        assertEquals(15, cc.size)
        ask(0x00, 0xA4, 0x00, 0x0C, 0x02, 0xE1, 0x04)
        val head = ask(0x00, 0xB0, 0x00, 0x00, 0x02)
        val size = (head[0].toInt() and 0xFF shl 8) or (head[1].toInt() and 0xFF)
        assertEquals(size + 2, (cc[11].toInt() and 0xFF shl 8) or (cc[12].toInt() and 0xFF))
        var record = ByteArray(0)
        while (record.size < size) {
            val at = record.size + 2
            record += ask(0x00, 0xB0, at shr 8, at and 0xFF, minOf(0xFF, size - record.size))
        }
        val short = record[0] == 0xD1.toByte()
        val start = if (short) 4 else 7
        assertEquals(0x55, record[start - 1].toInt())
        val prefix = if (record[start].toInt() == 4) "https://" else "http://"
        return prefix + String(record.copyOfRange(start + 1, record.size))
    }

    @Test
    fun shortAndLongLinksAreReadBackWhole() {
        for (length in listOf(1, 200, 240, 241, 242, 243, 244, 600, 1400)) {
            for (scheme in listOf("https://", "http://")) {
                var reads = 0
                val url = scheme + "example.com/#" + "a".repeat(length)
                assertEquals(url, readLink(LinkTag(url) { reads++ }))
                assertEquals(1, reads)
            }
        }
    }

    @Test
    fun otherSchemesAndHugeLinksAreRefused() {
        assertFailsWith<IllegalArgumentException> { LinkTag("tel:123") {} }
        assertFailsWith<IllegalArgumentException> { LinkTag("https://a/" + "b".repeat(2000)) {} }
    }

    @Test
    fun readingWithoutSelectingFails() {
        val answer = LinkTag("https://example.com") {}.respond(byteArrayOf(0x00, 0xB0.toByte(), 0, 0, 2))
        assertContentEquals(byteArrayOf(0x6A, 0x82.toByte()), answer)
    }
}
