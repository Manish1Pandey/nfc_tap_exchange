package com.tapexchange.tap_exchange

import java.nio.ByteBuffer
import java.security.SecureRandom
import java.util.Base64
import java.util.UUID

/**
 * What a QR code carries when phones cannot touch: the showing phone's hello and
 * a one-time secret. Only someone who saw the code can connect.
 */
internal class ConnectCode(val hello: ByteArray, val secret: ByteArray) {
    val bluetoothId: UUID = ByteBuffer.wrap(hmac(secret, "tap_exchange v1 code".toByteArray() + hello))
        .let { UUID(it.long, it.long) }

    fun encode(): String =
        PREFIX + Base64.getUrlEncoder().withoutPadding().encodeToString(hello + secret)

    companion object {
        private const val PREFIX = "TAPX1:"
        private const val SECRET_SIZE = 16

        fun create(hello: ByteArray) =
            ConnectCode(hello, ByteArray(SECRET_SIZE).also(SecureRandom()::nextBytes))

        /** Null if [text] is some other QR code. */
        fun parse(text: String): ConnectCode? {
            if (!text.startsWith(PREFIX)) return null
            val bytes = runCatching { Base64.getUrlDecoder().decode(text.removePrefix(PREFIX)) }
                .getOrNull() ?: return null
            if (bytes.size != TouchProtocol.HELLO_SIZE + SECRET_SIZE) return null
            return ConnectCode(
                bytes.copyOf(TouchProtocol.HELLO_SIZE),
                bytes.copyOfRange(TouchProtocol.HELLO_SIZE, bytes.size),
            )
        }
    }
}
