package com.tapexchange.tap_exchange

import java.io.DataInputStream
import kotlin.random.Random
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertNotNull

/**
 * Talks to the real iPhone code running on a Mac. Build tool/swift_peer and set
 * TAP_EXCHANGE_SWIFT_PEER to it; without that the tests do nothing.
 */
internal class IPhoneLinkTest {
    private val peer: String? = System.getenv("TAP_EXCHANGE_SWIFT_PEER")

    private fun talk(process: Process, channel: SecureChannel, keys: LinkKeys) {
        channel.verifyPeer()
        assertContentEquals(keys.sessionId, channel.receive())
        for (size in listOf(0, 1, 1000, SecureChannel.MAX_MESSAGE)) {
            val message = Random.nextBytes(size)
            channel.send(message)
            assertContentEquals(message.reversedArray(), channel.receive())
        }
        process.destroy()
        println("talked to the iPhone code")
    }

    @Test
    fun iPhoneScansOurCode() {
        val own = TouchIdentity(0x81)
        val code = ConnectCode.create(own.hello)
        val process = ProcessBuilder(peer ?: return, "scan", code.encode()).start()
        val hello = ByteArray(TouchProtocol.HELLO_SIZE).also { DataInputStream(process.inputStream).readFully(it) }
        val keys = own.linkKeys(hello, wasReader = false, code.secret)
        talk(process, SecureChannel(process.inputStream, process.outputStream, keys), keys)
    }

    @Test
    fun weScanTheIPhonesCode() {
        val process = ProcessBuilder(peer ?: return, "show").start()
        fun line() = buildString {
            while (true) {
                val next = process.inputStream.read().toChar()
                if (next == '\n') break
                append(next)
            }
        }
        val code = assertNotNull(ConnectCode.parse(line()))
        assertEquals(line().lowercase(), code.bluetoothId.toString())
        val own = TouchIdentity(0)
        process.outputStream.write(own.hello)
        val keys = own.linkKeys(code.hello, wasReader = true, code.secret)
        talk(process, SecureChannel(process.inputStream, process.outputStream, keys), keys)
    }
}
