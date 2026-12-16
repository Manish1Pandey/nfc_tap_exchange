package com.tapexchange.tap_exchange

import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull

internal class TouchProtocolTest {
    private val aid = TouchProtocol.aidFor("com.example.cards")

    @Test
    fun bothPhonesGetTheSameSessionAndKeys() {
        repeat(50) {
            val reader = TouchIdentity(0)
            val card = TouchIdentity(0x81)
            var readerHello: ByteArray? = null
            val session = CardSession(aid, card.hello) { readerHello = it }
            val cardHello = assertNotNull(TouchProtocol.runReader(aid, reader.hello, session::respond))
            assertEquals(0x81, TouchIdentity.portOf(cardHello))
            val a = reader.linkKeys(cardHello, wasReader = true)
            val b = card.linkKeys(assertNotNull(readerHello), wasReader = false)
            assertContentEquals(a.sessionId, b.sessionId)
            assertContentEquals(a.sendKey, b.receiveKey)
            assertContentEquals(a.receiveKey, b.sendKey)
            assertEquals(a.bluetoothId, b.bluetoothId)
        }
    }

    @Test
    fun differentAppsDoNotConnect() {
        var done = false
        val card = CardSession(aid, TouchIdentity(0x81).hello) { done = true }
        val other = TouchProtocol.aidFor("com.example.other")
        assertNull(TouchProtocol.runReader(other, TouchIdentity(0x81).hello, card::respond))
        assertFalse(done)
    }

    @Test
    fun touchBrokenBeforeConfirmDoesNotCount() {
        var done = false
        val card = CardSession(aid, TouchIdentity(0x81).hello) { done = true }
        card.respond(TouchProtocol.select(aid))
        card.respond(TouchProtocol.hello(TouchIdentity(0x81).hello))
        card.linkLost()
        assertContentEquals(TouchProtocol.REFUSED, card.respond(TouchProtocol.confirm))
        assertFalse(done)
    }

    @Test
    fun finishedSessionRefusesASecondReader() {
        val card = CardSession(aid, TouchIdentity(0x81).hello) {}
        assertNotNull(TouchProtocol.runReader(aid, TouchIdentity(0x81).hello, card::respond))
        assertNull(TouchProtocol.runReader(aid, TouchIdentity(0x81).hello, card::respond))
    }

    @Test
    fun malformedCommandsAreRefused() {
        val card = CardSession(aid, TouchIdentity(0x81).hello) {}
        card.respond(TouchProtocol.select(aid))
        for (bad in listOf(byteArrayOf(), byteArrayOf(0x80.toByte()), TouchProtocol.hello(ByteArray(4)))) {
            assertContentEquals(TouchProtocol.REFUSED, card.respond(bad))
        }
    }
}
