package com.tapexchange.tap_exchange

import java.math.BigInteger
import java.nio.ByteBuffer
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.interfaces.ECPublicKey
import java.security.spec.ECFieldFp
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECPoint
import java.security.spec.ECPublicKeySpec
import java.util.UUID
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/** Keys for one link, worked out separately but identically by both phones. */
internal class LinkKeys(
    val sessionId: ByteArray,
    val sendKey: ByteArray,
    val receiveKey: ByteArray,
    val bluetoothId: UUID,
)

/** This phone's one-time key pair for a single touch. [port] is its Bluetooth port, 0 if none. */
internal class TouchIdentity(port: Int) {
    private val keys = KeyPairGenerator.getInstance("EC")
        .apply { initialize(ECGenParameterSpec("secp256r1")) }
        .generateKeyPair()

    private val params = (keys.public as ECPublicKey).params

    val hello: ByteArray = (keys.public as ECPublicKey).w.let {
        byteArrayOf(port.toByte(), 0x04) + it.affineX.to32Bytes() + it.affineY.to32Bytes()
    }

    /** [codeSecret] is the secret from a scanned code, empty after a touch. */
    fun linkKeys(peerHello: ByteArray, wasReader: Boolean, codeSecret: ByteArray = ByteArray(0)): LinkKeys {
        val secret = KeyAgreement.getInstance("ECDH").run {
            init(keys.private)
            doPhase(publicKey(peerHello), true)
            generateSecret()
        }
        val sessionId = TouchProtocol.sessionId(hello, peerHello)
        // HKDF-SHA256, one 32-byte block per purpose.
        val master = hmac(sessionId, secret + codeSecret)
        fun derive(purpose: String) = hmac(master, "tap_exchange v1 $purpose".toByteArray() + 1)
        val fromReader = derive("reader")
        val fromCard = derive("card")
        val id = ByteBuffer.wrap(derive("bluetooth"))
        return LinkKeys(
            sessionId,
            sendKey = if (wasReader) fromReader else fromCard,
            receiveKey = if (wasReader) fromCard else fromReader,
            bluetoothId = UUID(id.long, id.long),
        )
    }

    private fun publicKey(peerHello: ByteArray) = run {
        require(peerHello.size == TouchProtocol.HELLO_SIZE && peerHello[1] == 0x04.toByte()) { "bad key" }
        val x = BigInteger(1, peerHello.copyOfRange(2, 34))
        val y = BigInteger(1, peerHello.copyOfRange(34, 66))
        val p = (params.curve.field as ECFieldFp).p
        val right = (x.pow(3) + params.curve.a * x + params.curve.b).mod(p)
        require(x < p && y < p && y.pow(2).mod(p) == right) { "key is not on the curve" }
        KeyFactory.getInstance("EC").generatePublic(ECPublicKeySpec(ECPoint(x, y), params))
    }

    companion object {
        fun portOf(hello: ByteArray) = hello[0].toInt() and 0xFF
    }
}

private fun BigInteger.to32Bytes(): ByteArray {
    val raw = toByteArray()
    return if (raw.size >= 32) raw.copyOfRange(raw.size - 32, raw.size) else ByteArray(32 - raw.size) + raw
}

internal fun hmac(key: ByteArray, data: ByteArray): ByteArray =
    Mac.getInstance("HmacSHA256").run {
        init(SecretKeySpec(key, "HmacSHA256"))
        doFinal(data)
    }
