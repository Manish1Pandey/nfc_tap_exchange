package com.tapexchange.tap_exchange

import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull

internal class ConnectCodeTest {
    private val shower = TouchIdentity(0x81)
    private val scanner = TouchIdentity(0)
    private val code = ConnectCode.create(shower.hello)

    @Test
    fun scanningGivesBothPhonesTheSameKeys() {
        val scanned = assertNotNull(ConnectCode.parse(code.encode()))
        assertEquals(code.bluetoothId, scanned.bluetoothId)
        val a = scanner.linkKeys(scanned.hello, wasReader = true, scanned.secret)
        val b = shower.linkKeys(scanner.hello, wasReader = false, code.secret)
        assertContentEquals(a.sendKey, b.receiveKey)
        assertContentEquals(a.receiveKey, b.sendKey)
        assertContentEquals(a.sessionId, b.sessionId)
    }

    @Test
    fun withoutTheCodeSecretTheKeysDiffer() {
        val guess = scanner.linkKeys(shower.hello, wasReader = true, ByteArray(16))
        val real = shower.linkKeys(scanner.hello, wasReader = false, code.secret)
        assertFalse(guess.sendKey.contentEquals(real.receiveKey))
    }

    @Test
    fun otherCodesAreNotAccepted() {
        for (text in listOf("", "https://example.com", "TAPX1:", "TAPX1:@@@", code.encode().dropLast(4))) {
            assertNull(ConnectCode.parse(text), text)
        }
    }
}
