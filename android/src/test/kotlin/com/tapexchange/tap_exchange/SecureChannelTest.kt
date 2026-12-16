package com.tapexchange.tap_exchange

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.PipedInputStream
import java.io.PipedOutputStream
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse

internal class SecureChannelTest {
    private val reader = TouchIdentity(0)
    private val card = TouchIdentity(0x81)
    private val readerKeys = reader.linkKeys(card.hello, wasReader = true)
    private val cardKeys = card.linkKeys(reader.hello, wasReader = false)
    private val nothing = ByteArrayInputStream(ByteArray(0))

    private fun sealed(vararg messages: ByteArray): ByteArray {
        val out = ByteArrayOutputStream()
        SecureChannel(nothing, out, readerKeys).run { messages.forEach(::send) }
        return out.toByteArray()
    }

    private fun opener(bytes: ByteArray, keys: LinkKeys = cardKeys) =
        SecureChannel(ByteArrayInputStream(bytes), ByteArrayOutputStream(), keys)

    @Test
    fun phonesVerifyEachOtherAndTalkBothWays() {
        val toCard = PipedInputStream(1 shl 18)
        val toReader = PipedInputStream(1 shl 18)
        val a = SecureChannel(toReader, PipedOutputStream(toCard), readerKeys)
        val b = SecureChannel(toCard, PipedOutputStream(toReader), cardKeys)
        val big = ByteArray(SecureChannel.MAX_MESSAGE) { it.toByte() }
        val other = CompletableFuture.supplyAsync {
            b.verifyPeer()
            b.receive().also { b.send(big) }
        }
        a.verifyPeer()
        a.send("hello".toByteArray())
        assertContentEquals(big, a.receive())
        assertContentEquals("hello".toByteArray(), other.get(5, TimeUnit.SECONDS))
    }

    @Test
    fun contentIsNotReadableOnTheWire() {
        assertFalse(String(sealed("98765".toByteArray()), Charsets.ISO_8859_1).contains("98765"))
    }

    @Test
    fun aStrangerCannotRead() {
        val stranger = TouchIdentity(0).linkKeys(reader.hello, wasReader = false)
        assertFailsWith<IOException> { opener(sealed("hi".toByteArray()), stranger).receive() }
    }

    @Test
    fun aChangedMessageIsRejected() {
        val bytes = sealed("pay 100".toByteArray())
        bytes[6] = (bytes[6].toInt() xor 1).toByte()
        assertFailsWith<IOException> { opener(bytes).receive() }
    }

    @Test
    fun aRepeatedMessageIsRejected() {
        val bytes = sealed("once".toByteArray())
        val channel = opener(bytes + bytes)
        channel.receive()
        assertFailsWith<IOException> { channel.receive() }
    }

    @Test
    fun aHugeLengthIsRejected() {
        assertFailsWith<IOException> { opener(byteArrayOf(0x7F, -1, -1, -1)).receive() }
    }

    @Test
    fun aKeyOffTheCurveIsRejected() {
        val bad = card.hello.copyOf().also { it[65] = (it[65].toInt() xor 1).toByte() }
        assertFailsWith<IllegalArgumentException> { reader.linkKeys(bad, wasReader = true) }
    }
}
