package com.tapexchange.tap_exchange

import android.app.Activity
import android.app.Application
import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothServerSocket
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.wifi.WifiNetworkSuggestion
import android.nfc.NfcAdapter
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.ContactsContract
import android.provider.ContactsContract.CommonDataKinds.Email
import android.provider.ContactsContract.CommonDataKinds.Phone
import android.provider.ContactsContract.CommonDataKinds.Photo
import android.provider.ContactsContract.CommonDataKinds.Website
import android.provider.MediaStore
import android.provider.Settings
import android.util.Log
import android.webkit.MimeTypeMap
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry
import java.io.DataInputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.util.UUID
import kotlin.concurrent.thread
import kotlin.coroutines.Continuation
import kotlin.coroutines.EmptyCoroutineContext
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.coroutines.startCoroutine
import kotlin.coroutines.suspendCoroutine

class TapExchangePlugin :
    FlutterPlugin,
    ActivityAware,
    TapExchangeHostApi,
    Application.ActivityLifecycleCallbacks,
    PluginRegistry.RequestPermissionsResultListener {
    private lateinit var context: Context
    private var events: TapExchangeFlutterApi? = null
    private var activity: Activity? = null
    private var serviceId: String? = null
    private var controller: TouchController? = null
    private var activityBinding: ActivityPluginBinding? = null
    private var permissionRequest: Continuation<Boolean>? = null
    private var server: BluetoothServerSocket? = null
    private var link: BluetoothLink? = null
    private var offeredLink: LinkTag? = null

    private val bluetooth
        get() = context.getSystemService(BluetoothManager::class.java)?.adapter

    private val permissions
        get() = if (Build.VERSION.SDK_INT >= 31) {
            arrayOf(
                Manifest.permission.BLUETOOTH_SCAN,
                Manifest.permission.BLUETOOTH_CONNECT,
                Manifest.permission.BLUETOOTH_ADVERTISE,
            )
        } else {
            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
        }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        events = TapExchangeFlutterApi(binding.binaryMessenger)
        TapExchangeHostApi.setUp(binding.binaryMessenger, this)
        offeredLink = SavedLink.get(context)?.let(::linkTag)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        stop()
        TapExchangeHostApi.setUp(binding.binaryMessenger, null)
        events = null
    }

    override fun getNfcState(): NfcStateMessage {
        val adapter = NfcAdapter.getDefaultAdapter(context) ?: return NfcStateMessage.UNSUPPORTED
        val hasCard = context.packageManager
            .hasSystemFeature(PackageManager.FEATURE_NFC_HOST_CARD_EMULATION)
        return when {
            !hasCard -> NfcStateMessage.NO_CARD_EMULATION
            !adapter.isEnabled -> NfcStateMessage.TURNED_OFF
            else -> NfcStateMessage.READY
        }
    }

    override fun isBluetoothOn() = bluetooth?.isEnabled == true

    private fun hasPermissions() = permissions.all {
        context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
    }

    override suspend fun requestPermissions(): Boolean {
        if (hasPermissions()) return true
        val activity = activity ?: throw FlutterError("no_activity", "the app must be on screen")
        if (permissionRequest != null) throw FlutterError("busy", "permissions are already being asked for")
        return suspendCoroutine {
            permissionRequest = it
            activity.requestPermissions(permissions, PERMISSION_REQUEST)
        }
    }

    override fun onRequestPermissionsResult(code: Int, names: Array<String>, results: IntArray): Boolean {
        if (code != PERMISSION_REQUEST) return false
        permissionRequest?.resume(hasPermissions())
        permissionRequest = null
        return true
    }

    override fun start(serviceId: String) {
        val state = getNfcState()
        if (state != NfcStateMessage.READY) throw FlutterError("nfc_not_ready", "NFC state: $state")
        // Without Bluetooth only the link from setLink works; newIdentity() copes.
        if (activity == null) throw FlutterError("no_activity", "start() needs the app on screen")
        stop()
        this.serviceId = serviceId
        createController()
    }

    override fun stop() {
        link?.close()
        controller?.pause()
        controller = null
        serviceId = null
        closeServer()
    }

    override suspend fun send(message: ByteArray) {
        val link = link ?: throw FlutterError("not_connected", "no phone is connected")
        suspendCoroutine { done ->
            link.send(message) { error ->
                if (error == null) done.resume(Unit)
                else done.resumeWithException(FlutterError("send_failed", error.message))
            }
        }
    }

    override fun disconnect() {
        link?.close()
    }

    override fun saveContact(
        name: String,
        phones: List<String>,
        emails: List<String>,
        company: String?,
        website: String?,
        photo: ByteArray?,
    ) {
        val rows = ArrayList<ContentValues>()
        fun row(type: String, column: String, value: String) = rows.add(
            ContentValues().apply {
                put(ContactsContract.Data.MIMETYPE, type)
                put(column, value)
            },
        )
        phones.forEach { row(Phone.CONTENT_ITEM_TYPE, Phone.NUMBER, it) }
        emails.forEach { row(Email.CONTENT_ITEM_TYPE, Email.ADDRESS, it) }
        website?.let { row(Website.CONTENT_ITEM_TYPE, Website.URL, it) }
        photo?.let {
            rows.add(
                ContentValues().apply {
                    put(ContactsContract.Data.MIMETYPE, Photo.CONTENT_ITEM_TYPE)
                    put(Photo.PHOTO, it)
                },
            )
        }
        openScreen(
            Intent(Intent.ACTION_INSERT, ContactsContract.Contacts.CONTENT_URI)
                .putExtra(ContactsContract.Intents.Insert.NAME, name)
                .putExtra(ContactsContract.Intents.Insert.COMPANY, company)
                .putParcelableArrayListExtra(ContactsContract.Intents.Insert.DATA, rows),
        )
    }

    override fun saveWifi(ssid: String, password: String?): Boolean {
        if (Build.VERSION.SDK_INT < 30) return false
        val network = WifiNetworkSuggestion.Builder().setSsid(ssid)
            .apply { if (!password.isNullOrEmpty()) setWpa2Passphrase(password) }
            .build()
        openScreen(
            Intent(Settings.ACTION_WIFI_ADD_NETWORKS)
                .putParcelableArrayListExtra(Settings.EXTRA_WIFI_NETWORK_LIST, arrayListOf(network)),
        )
        return true
    }

    override suspend fun saveFile(path: String, name: String): Boolean = suspendCoroutine { done ->
        thread(name = "tap-exchange-save") {
            val result = runCatching { copyToDownloads(File(path), name) }
            Handler(Looper.getMainLooper()).post {
                result.fold({ done.resume(true) }) {
                    done.resumeWithException(FlutterError("save_failed", it.message))
                }
            }
        }
    }

    private fun copyToDownloads(file: File, name: String) {
        val resolver = context.contentResolver
        val type = MimeTypeMap.getSingleton().getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase())
        val details = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, name)
            put(MediaStore.Downloads.MIME_TYPE, type ?: "application/octet-stream")
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, details)
            ?: throw IOException("could not create the file")
        try {
            (resolver.openOutputStream(uri) ?: throw IOException("could not open the file")).use { out ->
                file.inputStream().use { it.copyTo(out) }
            }
            resolver.update(uri, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null)
        } catch (e: IOException) {
            resolver.delete(uri, null, null)
            throw e
        }
    }

    private fun openScreen(intent: Intent) {
        val activity = activity ?: throw FlutterError("no_activity", "the app must be on screen")
        try {
            activity.startActivity(intent)
        } catch (e: ActivityNotFoundException) {
            throw FlutterError("no_app", "this phone has no app for that")
        }
    }

    private fun createController() {
        val activity = activity ?: return
        val id = serviceId ?: return
        val adapter = NfcAdapter.getDefaultAdapter(context) ?: return
        val created = TouchController(activity, adapter, id, ::newIdentity, ::onTouched)
        created.link = offeredLink // Also registers with Android.
        controller = created
        val resumed = (activity as? LifecycleOwner)?.lifecycle?.currentState
            ?.isAtLeast(Lifecycle.State.RESUMED) ?: activity.hasWindowFocus()
        if (resumed) created.resume()
    }

    /** New keys and a new Bluetooth port for the next touch. */
    @SuppressLint("MissingPermission") // Without it there is no port, which is handled.
    private fun newIdentity(): TouchIdentity {
        closeServer()
        server = runCatching { bluetooth?.listenUsingInsecureL2capChannel() }
            .onFailure { Log.w(TAG, "no Bluetooth port", it) }
            .getOrNull()
        return TouchIdentity(server?.psm ?: 0)
    }

    private fun closeServer() {
        runCatching { server?.close() }
        server = null
    }

    private fun onTouched(own: TouchIdentity, peerHello: ByteArray, wasReader: Boolean) {
        val keys = runCatching { own.linkKeys(peerHello, wasReader) }.getOrElse {
            Log.w(TAG, "bad key from the other phone", it)
            controller?.searchAgain()
            return
        }
        emit { onTouched(keys.sessionId, wasReader) }
        val adapter = bluetooth
        val server = server
        if (adapter == null || server == null) {
            emit { onDisconnected("Bluetooth is off") }
            controller?.searchAgain()
            return
        }
        openLink(adapter, server, keys.bluetoothId, TouchIdentity.portOf(peerHello), wasReader,
            agreeKeys = { _, _ -> keys }) { _, _ -> emit { onConnected() } }
    }

    /** The phone showing the code waits for the one that scans it. */
    override fun setLink(url: String?, whenClosed: Boolean) {
        offeredLink = url?.let(::linkTag)
        SavedLink.set(context, if (whenClosed) url else null)
        val running = controller
        if (running != null) {
            running.link = offeredLink
        } else {
            val adapter = NfcAdapter.getDefaultAdapter(context) ?: return
            TouchController.register(context, adapter, listOfNotNull(offeredLink?.let { LinkTag.AID }))
        }
    }

    private fun linkTag(url: String) = try {
        LinkTag(url) { emit { onLinkRead() } }
    } catch (e: IllegalArgumentException) {
        throw FlutterError("bad_link", e.message)
    }

    override suspend fun createCode(): String {
        val (adapter, own, server) = prepareForCode()
        val code = ConnectCode.create(own.hello)
        openLink(adapter, server, code.bluetoothId, 0, wasReader = false, waitMs = CODE_WAIT_MS,
            agreeKeys = { input, _ ->
                val peer = ByteArray(TouchProtocol.HELLO_SIZE).also { DataInputStream(input).readFully(it) }
                own.linkKeys(peer, wasReader = false, code.secret)
            }, onConnected = ::onCodeConnected)
        return code.encode()
    }

    override fun connectWithCode(code: String) {
        val scanned = ConnectCode.parse(code) ?: throw FlutterError("bad_code", "this is not a Tap Exchange code")
        val (adapter, own, server) = prepareForCode()
        val keys = runCatching { own.linkKeys(scanned.hello, wasReader = true, scanned.secret) }.getOrElse {
            controller?.searchAgain()
            throw FlutterError("bad_code", "this code is damaged")
        }
        openLink(adapter, server, scanned.bluetoothId, TouchIdentity.portOf(scanned.hello), wasReader = true,
            agreeKeys = { _, output ->
                output.write(own.hello)
                output.flush()
                keys
            }, onConnected = ::onCodeConnected)
    }

    private fun onCodeConnected(keys: LinkKeys, wasReader: Boolean) {
        emit { onTouched(keys.sessionId, wasReader) }
        emit { onConnected() }
    }

    private fun prepareForCode(): Triple<BluetoothAdapter, TouchIdentity, BluetoothServerSocket> {
        if (!hasPermissions()) throw FlutterError("no_permission", "Bluetooth permission is missing")
        if (!isBluetoothOn()) throw FlutterError("bluetooth_off", "Bluetooth is off")
        link?.close()
        controller?.hold()
        val own = newIdentity()
        val adapter = bluetooth
        val server = server
        if (adapter == null || server == null) {
            controller?.searchAgain()
            throw FlutterError("bluetooth_failed", "Bluetooth could not be prepared")
        }
        return Triple(adapter, own, server)
    }

    private fun openLink(
        adapter: BluetoothAdapter,
        server: BluetoothServerSocket,
        bluetoothId: UUID,
        peerPort: Int,
        wasReader: Boolean,
        waitMs: Long = BluetoothLink.CONNECT_MS,
        agreeKeys: (InputStream, OutputStream) -> LinkKeys,
        onConnected: (LinkKeys, Boolean) -> Unit,
    ) {
        link = BluetoothLink(
            adapter, server, bluetoothId, peerPort, wasReader, waitMs, agreeKeys,
            onConnected = { keys -> onConnected(keys, wasReader) },
            onMessage = { message -> emit { onMessage(message) } },
            onClosed = { error ->
                link = null
                emit { onDisconnected(error) }
                controller?.searchAgain()
            },
        ).also { it.open() }
    }

    /** Calls Dart. Runs up to the hand-over immediately, so order is kept. */
    private fun emit(call: suspend TapExchangeFlutterApi.() -> Unit) {
        val events = events ?: return
        suspend { events.call() }.startCoroutine(
            Continuation(EmptyCoroutineContext) { result ->
                result.onFailure { Log.w(TAG, "event not delivered to Dart", it) }
            },
        )
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        activityBinding = binding
        binding.addRequestPermissionsResultListener(this)
        binding.activity.application.registerActivityLifecycleCallbacks(this)
        createController()
    }

    override fun onDetachedFromActivity() {
        link?.close()
        controller?.pause()
        controller = null
        permissionRequest?.resume(false)
        permissionRequest = null
        activityBinding?.removeRequestPermissionsResultListener(this)
        activityBinding = null
        activity?.application?.unregisterActivityLifecycleCallbacks(this)
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    override fun onActivityResumed(activity: Activity) {
        if (activity === this.activity && getNfcState() == NfcStateMessage.READY) controller?.resume()
    }

    override fun onActivityPaused(activity: Activity) {
        if (activity === this.activity) controller?.pause()
    }

    override fun onActivityCreated(activity: Activity, state: Bundle?) = Unit
    override fun onActivityStarted(activity: Activity) = Unit
    override fun onActivityStopped(activity: Activity) = Unit
    override fun onActivitySaveInstanceState(activity: Activity, state: Bundle) = Unit
    override fun onActivityDestroyed(activity: Activity) = Unit

    private companion object {
        const val TAG = "TapExchange"
        const val PERMISSION_REQUEST = 0x7A9
        const val CODE_WAIT_MS = 5 * 60_000L
    }
}
