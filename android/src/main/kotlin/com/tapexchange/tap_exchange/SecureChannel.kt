package com.tapexchange.tap_exchange

import java.io.Closeable
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.nio.ByteBuffer
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Encrypted messages over any pair of streams: a 4-byte length, then AES-256-GCM.
 * Each direction has its own key and counts its messages, so a changed, repeated,
 * dropped or reordered message fails to decrypt.
 */
internal class SecureChannel(input: InputStream, output: OutputStream, keys: LinkKeys) : Closeable {
    private val input = DataInputStream(input)
    private val output = DataOutputStream(output)
    private val sendKey = SecretKeySpec(keys.sendKey, "AES")
    private val receiveKey = SecretKeySpec(keys.receiveKey, "AES")
    private var sent = 0L
    private var received = 0L

    /** Proves both phones hold the keys from the touch. Call once, before anything else. */
    fun verifyPeer() {
        send(READY)
        if (!receive().contentEquals(READY)) throw IOException("the other phone is not the one touched")
    }

    @Synchronized
    fun send(message: ByteArray) {
        if (message.size > MAX_MESSAGE) throw IOException("message is larger than $MAX_MESSAGE bytes")
        val sealed = cipher(Cipher.ENCRYPT_MODE, sendKey, sent++).doFinal(message)
        // One write, so the length and the data leave together.
        output.write(ByteBuffer.allocate(4 + sealed.size).putInt(sealed.size).put(sealed).array())
        output.flush()
    }

    fun receive(): ByteArray {
        val size = input.readInt()
        if (size !in TAG_SIZE..MAX_MESSAGE + TAG_SIZE) throw IOException("bad message size")
        val sealed = ByteArray(size).also(input::readFully)
        try {
            return cipher(Cipher.DECRYPT_MODE, receiveKey, received++).doFinal(sealed)
        } catch (e: java.security.GeneralSecurityException) {
            throw IOException("message failed its security check", e)
        }
    }

    private fun cipher(mode: Int, key: SecretKeySpec, count: Long) =
        Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(mode, key, GCMParameterSpec(TAG_SIZE * 8, ByteBuffer.allocate(12).putLong(4, count).array()))
        }

    override fun close() {
        runCatching { input.close() }
        runCatching { output.close() }
    }

    companion object {
        const val MAX_MESSAGE = 64 * 1024
        private const val TAG_SIZE = 16
        private val READY = "ready".toByteArray()
    }
}
