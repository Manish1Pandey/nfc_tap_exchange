package com.tapexchange.tap_exchange

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothServerSocket
import android.bluetooth.BluetoothSocket
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import android.os.SystemClock
import android.util.Log
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.util.UUID
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException
import kotlin.concurrent.thread

/**
 * The encrypted Bluetooth LE connection that follows a touch. The phone that was
 * the card advertises a one-time ID known only to the two phones; the reader finds
 * it and connects. Callbacks arrive on the main thread.
 */
@SuppressLint("MissingPermission") // The plugin checks permissions before start().
internal class BluetoothLink(
    private val adapter: BluetoothAdapter,
    private val server: BluetoothServerSocket,
    private val bluetoothId: UUID,
    private val peerPort: Int,
    private val wasReader: Boolean,
    private val waitMs: Long = CONNECT_MS,
    private val agreeKeys: (InputStream, OutputStream) -> LinkKeys,
    private val onConnected: (LinkKeys) -> Unit,
    private val onMessage: (ByteArray) -> Unit,
    private val onClosed: (error: String?) -> Unit,
) {
    private val main = Handler(Looper.getMainLooper())
    private val writer = Executors.newSingleThreadExecutor()
    @Volatile private var channel: SecureChannel? = null
    @Volatile private var socket: BluetoothSocket? = null
    @Volatile private var closed = false
    @Volatile private lateinit var keys: LinkKeys

    fun open() {
        thread(name = "tap-exchange-link") {
            try {
                val ready = if (wasReader) connectToCard() else waitForReader()
                channel = ready
                if (closed) return@thread ready.close()
                Log.i(TAG, "link ready")
                main.post { if (!closed) onConnected(keys) }
                while (true) {
                    val message = ready.receive()
                    main.post { if (!closed) onMessage(message) }
                }
            } catch (e: Exception) {
                Log.i(TAG, "link ended: ${e.message}")
                val error = if (channel == null) e.message ?: "could not connect" else "the other phone disconnected"
                main.post { finish(error) }
            }
        }
    }

    fun send(message: ByteArray, done: (Throwable?) -> Unit) {
        if (closed) return done(IOException("not connected"))
        writer.execute {
            val error = runCatching {
                (channel ?: throw IOException("not connected")).send(message)
            }.exceptionOrNull()
            main.post { done(error) }
        }
    }

    /** Closes after messages already handed to [send] have gone out. */
    fun close() {
        if (!closed) finish(null)
    }

    private fun finish(error: String?) {
        if (closed) return
        closed = true
        writer.execute {
            // Closing at once can drop bytes Bluetooth has not sent yet.
            if (error == null && channel != null) SystemClock.sleep(300)
            channel?.close()
            runCatching { socket?.close() }
        }
        writer.shutdown()
        onClosed(error)
    }

    private fun waitForReader(): SecureChannel {
        val advertiser = adapter.bluetoothLeAdvertiser ?: throw IOException("Bluetooth is off")
        val failure = CompletableFuture<Int>()
        val callback = object : AdvertiseCallback() {
            override fun onStartFailure(errorCode: Int) {
                failure.complete(errorCode)
            }
        }
        val settings = AdvertiseSettings.Builder()
            .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY)
            .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_MEDIUM)
            .setConnectable(true)
            .build()
        val data = AdvertiseData.Builder().addServiceUuid(ParcelUuid(bluetoothId)).build()
        advertiser.startAdvertising(settings, data, callback)
        try {
            val deadline = SystemClock.elapsedRealtime() + waitMs
            while (!closed) {
                failure.getNow(null)?.let { throw IOException("Bluetooth advertising failed ($it)") }
                val left = deadline - SystemClock.elapsedRealtime()
                if (left <= 0) throw IOException("the other phone did not connect")
                val incoming = try {
                    server.accept(minOf(left, 1000L).toInt())
                } catch (e: IOException) {
                    SystemClock.sleep(50) // Nobody yet.
                    continue
                }
                verified(incoming)?.let { return it }
            }
            throw IOException("cancelled")
        } finally {
            runCatching { advertiser.stopAdvertising(callback) }
        }
    }

    private fun connectToCard(): SecureChannel {
        if (peerPort == 0) throw IOException("Bluetooth is off on the other phone")
        val device = findCard()
        var last: IOException? = null
        repeat(3) {
            if (closed) throw IOException("cancelled")
            val outgoing = device.createInsecureL2capChannel(peerPort)
            try {
                outgoing.connect()
                verified(outgoing)?.let { return it }
            } catch (e: IOException) {
                last = e
                runCatching { outgoing.close() }
                SystemClock.sleep(300)
            }
        }
        throw last ?: IOException("the other phone could not be verified")
    }

    private fun findCard(): BluetoothDevice {
        val scanner = adapter.bluetoothLeScanner ?: throw IOException("Bluetooth is off")
        val found = CompletableFuture<BluetoothDevice>()
        val callback = object : ScanCallback() {
            override fun onScanResult(type: Int, result: ScanResult) {
                found.complete(result.device)
            }

            override fun onScanFailed(errorCode: Int) {
                found.completeExceptionally(IOException("Bluetooth scan failed ($errorCode)"))
            }
        }
        val filter = ScanFilter.Builder().setServiceUuid(ParcelUuid(bluetoothId)).build()
        val settings = ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build()
        scanner.startScan(listOf(filter), settings, callback)
        try {
            return found.get(CONNECT_MS, TimeUnit.MILLISECONDS)
        } catch (e: TimeoutException) {
            throw IOException("could not find the other phone over Bluetooth")
        } catch (e: ExecutionException) {
            throw e.cause ?: e
        } finally {
            runCatching { scanner.stopScan(callback) }
        }
    }

    /** Null if whoever connected does not hold the keys from the touch. */
    private fun verified(candidate: BluetoothSocket): SecureChannel? {
        socket = candidate
        // A silent stranger must not block the link: closing the socket ends the read.
        val giveUp = Runnable { runCatching { candidate.close() } }
        main.postDelayed(giveUp, VERIFY_MS)
        return try {
            val agreed = agreeKeys(candidate.inputStream, candidate.outputStream)
            SecureChannel(candidate.inputStream, candidate.outputStream, agreed).apply {
                verifyPeer()
                keys = agreed
            }
        } catch (e: Exception) {
            Log.i(TAG, "rejected a connection: ${e.message}")
            runCatching { candidate.close() }
            null
        } finally {
            main.removeCallbacks(giveUp)
        }
    }

    companion object {
        private const val TAG = "TapExchange"
        const val CONNECT_MS = 15_000L
        private const val VERIFY_MS = 4_000L
    }
}
