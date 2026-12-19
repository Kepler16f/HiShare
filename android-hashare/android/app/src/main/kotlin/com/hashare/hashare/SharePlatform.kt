package com.hashare.hashare

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentValues
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.MediaScannerConnection
import android.net.Uri
import android.net.wifi.p2p.WifiP2pConfig
import android.net.wifi.p2p.WifiP2pManager
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.telephony.TelephonyManager
import android.webkit.MimeTypeMap
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.net.Inet4Address
import java.net.NetworkInterface
import java.util.Collections
import java.util.TimeZone
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

internal class SharePlatform(context: Context) : ContextWrapper(context.applicationContext) {
    companion object {
        const val PREFS_NAME = "hashare_prefs"
        const val KEY_AUTO_CHECK_UPDATE = "auto_check_update"
        const val KEY_CUSTOM_DEVICE_NAME = "custom_device_name"
        const val KEY_CUSTOM_SAVE_TREE_URI = "custom_save_tree_uri"
        const val KEY_CUSTOM_SAVE_LABEL = "custom_save_label"
        private const val KEY_SHOW_RECEIVE_LOCATION = "show_receive_location"
        private const val KEY_IDLE_SHUTDOWN_MINUTES = "idle_shutdown_minutes"
        const val KEY_TCP_PORT = "tcp_port"
        const val KEY_UDP_PORT = "udp_port"
        const val KEY_CAMPUS_MODE = "campus_cross_subnet_enabled"
        const val KEY_THEME_MODE = "ui_theme_mode"
        const val KEY_LIQUID_GLASS_MODE = "ui_liquid_glass_mode"
        const val KEY_SAVED_DEVICES_JSON = "saved_devices_json"

        private const val TRANSFER_NOTIF_CHANNEL_ID = "hashare_transfer_alerts"
        private val transferNotifCounter = AtomicInteger(6100)
    }

    private val mainHandler = Handler(mainLooper)
    private var wifiP2pManager: WifiP2pManager? = null
    private var wifiP2pChannel: WifiP2pManager.Channel? = null

    fun handleMethod(call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "getDeviceInfo" -> {
                val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                val dataDir = File(filesDir, "hashare").apply { mkdirs() }
                val recvDir = File(
                    getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: filesDir,
                    "hAshare"
                ).apply { mkdirs() }
                val savedName = prefs.getString(KEY_CUSTOM_DEVICE_NAME, null)
                val deviceName = if (!savedName.isNullOrBlank()) savedName else resolveDeviceName()
                val autoCheckUpdate = prefs.getBoolean(KEY_AUTO_CHECK_UPDATE, true)
                val customSaveLabel = prefs.getString(KEY_CUSTOM_SAVE_LABEL, null)
                val hasCustomSaveDir = !prefs.getString(KEY_CUSTOM_SAVE_TREE_URI, null).isNullOrBlank()
                val tcpPort = prefs.getInt(KEY_TCP_PORT, 5684)
                val udpPort = prefs.getInt(KEY_UDP_PORT, 5684)
                val campusMode = prefs.getBoolean(KEY_CAMPUS_MODE, false)
                val themeMode = prefs.getString(KEY_THEME_MODE, "system") ?: "system"
                val liquidGlassMode = prefs.getString(KEY_LIQUID_GLASS_MODE, "standard") ?: "standard"
                val savedDevicesJson = prefs.getString(KEY_SAVED_DEVICES_JSON, "[]") ?: "[]"
                val tzOffsetSecs = TimeZone.getDefault().getOffset(System.currentTimeMillis()) / 1000L
                val pkgInfo = runCatching {
                    packageManager.getPackageInfo(packageName, 0)
                }.getOrNull()
                result.success(
                    mapOf(
                        "deviceName" to deviceName,
                        "deviceKind" to resolveDeviceKind(),
                        "idleShutdownMinutes" to prefs.getInt(KEY_IDLE_SHUTDOWN_MINUTES, 0),
                        "dataDir" to dataDir.absolutePath,
                        "recvDir" to recvDir.absolutePath,
                        "publicDirLabel" to (if (hasCustomSaveDir && !customSaveLabel.isNullOrBlank()) customSaveLabel else "Download/hAshare"),
                        "hasCustomSaveDir" to hasCustomSaveDir,
                        "tcpPort" to tcpPort,
                        "udpPort" to udpPort,
                        "campusMode" to campusMode,
                        "themeMode" to themeMode,
                        "liquidGlassMode" to liquidGlassMode,
                        "savedDevicesJson" to savedDevicesJson,
                        "tzOffsetSecs" to tzOffsetSecs,
                        "versionName" to (pkgInfo?.versionName ?: "0.1.3"),
                        "autoCheckUpdate" to autoCheckUpdate,
                        "showReceiveLocation" to prefs.getBoolean(KEY_SHOW_RECEIVE_LOCATION, true)
                    )
                )
            }

            "setIdleShutdownMinutes" -> {
                val minutes = call.argument<Int>("minutes")
                if (minutes == null || minutes !in listOf(0, 5, 10, 30, 60)) {
                    result.error("INVALID_TIMEOUT", "不支持的闲置时长", null)
                } else {
                    getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                        .edit().putInt(KEY_IDLE_SHUTDOWN_MINUTES, minutes).apply()
                    result.success(null)
                }
            }

            "setThemeMode" -> {
                val mode = call.argument<String>("mode")?.trim() ?: "system"
                getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    .edit().putString(KEY_THEME_MODE, mode).apply()
                result.success(true)
            }

            "setLiquidGlassMode" -> {
                val mode = call.argument<String>("mode")?.trim() ?: "standard"
                getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    .edit().putString(KEY_LIQUID_GLASS_MODE, mode).apply()
                result.success(true)
            }

            "saveSavedDevices" -> {
                val json = call.argument<String>("json") ?: "[]"
                getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    .edit().putString(KEY_SAVED_DEVICES_JSON, json).apply()
                result.success(true)
            }

            "setCampusMode" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    .edit().putBoolean(KEY_CAMPUS_MODE, enabled).apply()
                if (enabled) {
                    ShareEngine.visibleActivity?.requestWifiP2pPermissionIfNeeded()
                }
                result.success(true)
            }

            "savePorts" -> {
                val tcpPort = (call.argument<Int>("tcpPort") ?: 5684).coerceIn(1024, 65535)
                val udpPort = (call.argument<Int>("udpPort") ?: 5684).coerceIn(1024, 65535)
                getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    .edit()
                    .putInt(KEY_TCP_PORT, tcpPort)
                    .putInt(KEY_UDP_PORT, udpPort)
                    .apply()
                result.success(true)
            }

            "saveDeviceName" -> {
                val name = call.argument<String>("name")?.trim() ?: ""
                if (name.isNotEmpty()) {
                    getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                        .edit().putString(KEY_CUSTOM_DEVICE_NAME, name).apply()
                }
                result.success(true)
            }

            "setAutoCheckUpdate" -> {
                val enabled = call.argument<Boolean>("enabled") ?: true
                getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    .edit().putBoolean(KEY_AUTO_CHECK_UPDATE, enabled).apply()
                result.success(true)
            }

            "connectWifiP2p" -> {
                val ssid = call.argument<String>("ssid")?.trim() ?: ""
                val passphrase = call.argument<String>("passphrase")?.trim() ?: ""
                val goIp = call.argument<String>("goIp")?.trim() ?: "192.168.49.1"
                Thread {
                    val res = runCatching { connectWifiP2pGroupBlocking(ssid, passphrase, goIp) }
                        .getOrElse { mapOf("ok" to false, "error" to (it.message ?: "p2p_error")) }
                    mainHandler.post { result.success(res) }
                }.start()
            }

            "disconnectWifiP2p" -> {
                disconnectWifiP2pGroup()
                result.success(true)
            }

            "getLanInterfaces" -> {
                result.success(collectLanInterfaces())
            }

            "exportToPublicDownloads" -> {
                val paths = call.argument<List<String>>("paths") ?: emptyList()
                Thread {
                    val exported = exportFilesToDownloads(paths)
                    mainHandler.post { result.success(exported) }
                }.start()
            }

            "setShowReceiveLocation" -> {
                val enabled = call.argument<Boolean>("enabled") ?: true
                getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit()
                    .putBoolean(KEY_SHOW_RECEIVE_LOCATION, enabled).apply()
                result.success(null)
            }

            "openReceiveLocation" -> {
                val folder = call.argument<String>("folderUri")?.let(Uri::parse)
                    ?: configuredReceiveFolder()
                result.success(openReceiveLocation(folder))
            }

            "copyToClipboard" -> {
                val text = call.argument<String>("text") ?: ""
                val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                cm.setPrimaryClip(ClipData.newPlainText(getString(R.string.app_name), text))
                result.success(true)
            }

            "canShowReceiveOverlay" -> result.success(Settings.canDrawOverlays(this))

            "showSystemNotification" -> {
                val title = call.argument<String>("title") ?: getString(R.string.app_name)
                val body = call.argument<String>("body") ?: ""
                val isError = call.argument<Boolean>("isError") ?: false
                val path = call.argument<String>("path") ?: ""
                val folder = call.argument<String>("receiveFolderUri")?.let(Uri::parse)
                val showInApp = call.argument<Boolean>("receiveCompleted") == true &&
                    ShareEngine.visibleActivity != null
                if (!showInApp) {
                    postTransferNotification(title, body, isError, path, receiveFolder = folder)
                }
                result.success(true)
            }

            else -> return false
        }
        return true
    }

    private fun resolveDeviceKind(): String {
        val config = resources.configuration
        if ((config.uiMode and Configuration.UI_MODE_TYPE_MASK) != Configuration.UI_MODE_TYPE_NORMAL) {
            return "android"
        }
        val telephony = getSystemService(TelephonyManager::class.java)
        val voiceCapable = runCatching { telephony?.isVoiceCapable == true }.getOrDefault(false)
        return when {
            voiceCapable -> "phone"
            config.smallestScreenWidthDp >= 600 -> "tablet"
            config.smallestScreenWidthDp > 0 -> "phone"
            else -> "android"
        }
    }

    private fun resolveDeviceName(): String {
        val candidates = listOf(
            runCatching { Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME) }.getOrNull(),
            runCatching { Settings.Secure.getString(contentResolver, "bluetooth_name") }.getOrNull(),
            Build.MODEL
        )
        return candidates.firstOrNull { !it.isNullOrBlank() }?.trim() ?: "HiShare Android"
    }

    private fun prefixToMask(prefixLength: Short): String {
        val len = prefixLength.toInt().coerceIn(0, 32)
        val mask = if (len == 0) 0 else (-1 shl (32 - len))
        return "${(mask ushr 24) and 0xFF}.${(mask ushr 16) and 0xFF}.${(mask ushr 8) and 0xFF}.${mask and 0xFF}"
    }

    fun p2pRequiredPermission(): String {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.NEARBY_WIFI_DEVICES
        } else {
            Manifest.permission.ACCESS_FINE_LOCATION
        }
    }

    fun hasWifiP2pPermission(): Boolean {
        return ContextCompat.checkSelfPermission(
            this,
            p2pRequiredPermission()
        ) == PackageManager.PERMISSION_GRANTED
    }

    @Synchronized
    private fun ensureP2pChannel(): Pair<WifiP2pManager, WifiP2pManager.Channel>? {
        val mgr = wifiP2pManager
            ?: (applicationContext.getSystemService(Context.WIFI_P2P_SERVICE) as? WifiP2pManager)
                ?.also { wifiP2pManager = it }
            ?: return null
        val ch = wifiP2pChannel
            ?: mgr.initialize(applicationContext, mainLooper) {
                synchronized(this@SharePlatform) {
                    wifiP2pChannel = null
                }
            }?.also { wifiP2pChannel = it }
            ?: return null
        return Pair(mgr, ch)
    }

    private fun findP2pClientIp(goIp: String): Pair<String, String>? {
        val parts = goIp.trim().split(".")
        val goPrefix = if (parts.size == 4) "${parts[0]}.${parts[1]}.${parts[2]}." else "192.168.49."
        val ifaces = runCatching { Collections.list(NetworkInterface.getNetworkInterfaces()) }.getOrNull()
            ?: return null
        for (iface in ifaces) {
            val up = runCatching { iface.isUp && !iface.isLoopback }.getOrDefault(false)
            if (!up) continue
            for (ia in iface.interfaceAddresses) {
                val addr = ia.address
                if (addr is Inet4Address && !addr.isLoopbackAddress && !addr.isLinkLocalAddress) {
                    val ip = addr.hostAddress ?: continue
                    if (ip != goIp && ip.startsWith(goPrefix)) {
                        return Pair(ip, iface.name)
                    }
                }
            }
        }
        for (iface in ifaces) {
            val up = runCatching { iface.isUp && !iface.isLoopback }.getOrDefault(false)
            if (!up) continue
            if (!iface.name.lowercase().contains("p2p")) continue
            for (ia in iface.interfaceAddresses) {
                val addr = ia.address
                if (addr is Inet4Address && !addr.isLoopbackAddress && !addr.isLinkLocalAddress) {
                    val ip = addr.hostAddress ?: continue
                    if (ip != goIp) {
                        return Pair(ip, iface.name)
                    }
                }
            }
        }
        return null
    }

    @Suppress("MissingPermission")
    private fun connectWifiP2pGroupBlocking(
        ssid: String,
        passphrase: String,
        goIp: String
    ): Map<String, Any?> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            return mapOf("ok" to false, "error" to "sdk_below_29")
        }
        if (!ssid.startsWith("DIRECT-") || passphrase.length < 8) {
            return mapOf("ok" to false, "error" to "invalid_p2p_credentials")
        }

        findP2pClientIp(goIp)?.let { (ip, iface) ->
            return mapOf("ok" to true, "ip" to ip, "iface" to iface)
        }

        if (!hasWifiP2pPermission()) {
            val activity = ShareEngine.visibleActivity
                ?: return mapOf("ok" to false, "error" to "perm_denied")
            val permLatch = CountDownLatch(1)
            val grantedRef = AtomicBoolean(false)
            activity.requestWifiP2pPermissionIfNeeded { granted ->
                grantedRef.set(granted)
                permLatch.countDown()
            }
            permLatch.await(10, TimeUnit.SECONDS)
            if (!grantedRef.get() && !hasWifiP2pPermission()) {
                return mapOf("ok" to false, "error" to "perm_denied")
            }
        }

        val (mgr, ch) = ensureP2pChannel()
            ?: return mapOf("ok" to false, "error" to "p2p_unavailable")

        // Check if an older/stale group is active; if it matches target SSID we only wait for DHCP.
        val sameGroupAlready = AtomicBoolean(false)
        val removedOldGroup = AtomicBoolean(false)
        val groupCheckLatch = CountDownLatch(1)
        runCatching {
            mgr.requestGroupInfo(ch) { group ->
                if (group != null) {
                    if (group.networkName == ssid) {
                        sameGroupAlready.set(true)
                        groupCheckLatch.countDown()
                    } else {
                        removedOldGroup.set(true)
                        mgr.removeGroup(ch, object : WifiP2pManager.ActionListener {
                            override fun onSuccess() {
                                groupCheckLatch.countDown()
                            }
                            override fun onFailure(reason: Int) {
                                groupCheckLatch.countDown()
                            }
                        })
                    }
                } else {
                    groupCheckLatch.countDown()
                }
            }
        }.onFailure { groupCheckLatch.countDown() }
        groupCheckLatch.await(1500, TimeUnit.MILLISECONDS)
        if (removedOldGroup.get()) {
            Thread.sleep(250)
        }

        if (!sameGroupAlready.get()) {
            val config = try {
                WifiP2pConfig.Builder()
                    .setNetworkName(ssid)
                    .setPassphrase(passphrase)
                    .build()
            } catch (e: Throwable) {
                return mapOf("ok" to false, "error" to "config_err:${e.message}")
            }

            val connectFailure = AtomicInteger(-1)
            val tryConnectOnce = {
                val latch = CountDownLatch(1)
                connectFailure.set(-1)
                mgr.connect(ch, config, object : WifiP2pManager.ActionListener {
                    override fun onSuccess() {
                        latch.countDown()
                    }
                    override fun onFailure(reason: Int) {
                        connectFailure.set(reason)
                        latch.countDown()
                    }
                })
                latch.await(2500, TimeUnit.MILLISECONDS)
                connectFailure.get()
            }

            var failCode = tryConnectOnce()
            if (failCode != -1) {
                runCatching { mgr.cancelConnect(ch, null) }
                runCatching { mgr.removeGroup(ch, null) }
                Thread.sleep(450)
                failCode = tryConnectOnce()
            }
            if (failCode != -1) {
                return mapOf("ok" to false, "error" to "connect_fail_$failCode")
            }
        }

        val deadline = System.currentTimeMillis() + 12_500L
        while (System.currentTimeMillis() < deadline) {
            findP2pClientIp(goIp)?.let { (ip, iface) ->
                return mapOf("ok" to true, "ip" to ip, "iface" to iface)
            }
            Thread.sleep(120)
        }
        return mapOf("ok" to false, "error" to "dhcp_timeout")
    }

    @Suppress("MissingPermission")
    private fun disconnectWifiP2pGroup() {
        val pair = ensureP2pChannel() ?: return
        val (mgr, ch) = pair
        runCatching { mgr.cancelConnect(ch, null) }
        runCatching { mgr.removeGroup(ch, null) }
    }

    private fun collectLanInterfaces(): List<Map<String, String>> {
        val primary = mutableListOf<Map<String, String>>()
        val secondaryP2p = mutableListOf<Map<String, String>>()
        try {
            val ifaces = Collections.list(NetworkInterface.getNetworkInterfaces())
            for (iface in ifaces) {
                if (!iface.isUp || iface.isLoopback || iface.isVirtual) continue
                val lname = iface.name.lowercase()
                if (lname.startsWith("rmnet") || lname.startsWith("ccmni") || lname.startsWith("tun") || lname.startsWith("ppp")) {
                    continue
                }
                val isP2p = lname.contains("p2p")
                for (ia in iface.interfaceAddresses) {
                    val addr = ia.address
                    if (addr is Inet4Address && !addr.isLoopbackAddress && !addr.isLinkLocalAddress) {
                        val ip = addr.hostAddress ?: continue
                        val mask = prefixToMask(ia.networkPrefixLength)
                        val entry = mapOf("ip" to ip, "mask" to mask, "name" to iface.name)
                        if (isP2p) {
                            secondaryP2p.add(entry)
                        } else {
                            primary.add(entry)
                        }
                    }
                }
            }
        } catch (_: Throwable) {
        }
        primary.addAll(secondaryP2p)
        return primary
    }

    private fun defaultReceiveFolder(): Uri = DocumentsContract.buildDocumentUri(
        "com.android.externalstorage.documents",
        "primary:${Environment.DIRECTORY_DOWNLOADS}/hAshare"
    )

    private fun configuredReceiveFolder(): Uri {
        val tree = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(KEY_CUSTOM_SAVE_TREE_URI, null) ?: return defaultReceiveFolder()
        return runCatching {
            val uri = Uri.parse(tree)
            DocumentsContract.buildDocumentUriUsingTree(uri, DocumentsContract.getTreeDocumentId(uri))
        }.getOrElse { defaultReceiveFolder() }
    }

    private fun honorReceiveLocationIntent(folder: Uri): Intent? {
        if (folder.authority != "com.android.externalstorage.documents") return null
        val documentId = runCatching { DocumentsContract.getDocumentId(folder) }.getOrNull()
            ?: return null
        if (!documentId.startsWith("primary:")) return null
        val directory = File(Environment.getExternalStorageDirectory(), documentId.removePrefix("primary:"))
        return Intent(Intent.ACTION_VIEW).apply {
            type = "filemanager.dir/*"
            setPackage("com.hihonor.filemanager")
            putExtra("curr_dir", directory.absolutePath)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
    }

    fun openReceiveLocation(folder: Uri): Boolean {
        val context = ShareEngine.visibleActivity ?: this
        return receiveLocationIntents(folder).any { intent ->
            runCatching { context.startActivity(intent) }.isSuccess
        }
    }

    private fun receiveLocationIntents(
        folder: Uri,
        preferDocumentPicker: Boolean = false
    ): List<Intent> {
        val directory = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(folder, DocumentsContract.Document.MIME_TYPE_DIR)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (DocumentsContract.isTreeUri(folder)) addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        val documentPicker = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(DocumentsContract.EXTRA_INITIAL_URI, folder)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val fallback = if (preferDocumentPicker) listOf(documentPicker, directory)
        else listOf(directory, documentPicker)
        return listOfNotNull(honorReceiveLocationIntent(folder)) + fallback
    }

    private fun exportFilesToDownloads(paths: List<String>): List<Map<String, String>?> {
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val customTreeStr = prefs.getString(KEY_CUSTOM_SAVE_TREE_URI, null)
        val customLabel = prefs.getString(KEY_CUSTOM_SAVE_LABEL, null) ?: "自定义目录"
        return paths.map { p ->
            val src = File(p)
            if (!src.isFile) return@map null
            try {
                val ext = src.extension.lowercase()
                val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "application/octet-stream"
                if (!customTreeStr.isNullOrBlank()) {
                    val treeUri = Uri.parse(customTreeStr)
                    val parentDocId = DocumentsContract.getTreeDocumentId(treeUri)
                    val parentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, parentDocId)
                    val created = DocumentsContract.createDocument(contentResolver, parentUri, mime, src.name)
                    if (created != null) {
                        try {
                            copyToExportUri(src, created)
                        } catch (e: Exception) {
                            runCatching { DocumentsContract.deleteDocument(contentResolver, created) }
                            throw e
                        }
                        return@map mapOf(
                            "label" to "$customLabel/${queryDisplayName(created) ?: src.name}",
                            "folderUri" to parentUri.toString()
                        )
                    }
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    val values = ContentValues().apply {
                        put(MediaStore.Downloads.DISPLAY_NAME, src.name)
                        put(MediaStore.Downloads.MIME_TYPE, mime)
                        put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/hAshare")
                        put(MediaStore.Downloads.IS_PENDING, 1)
                    }
                    val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                        ?: return@map null
                    try {
                        copyToExportUri(src, uri)
                        val published = ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }
                        if (contentResolver.update(uri, published, null, null) == 0) {
                            throw IOException("Could not publish export")
                        }
                    } catch (e: Exception) {
                        runCatching { contentResolver.delete(uri, null, null) }
                        throw e
                    }
                    mapOf(
                        "label" to "Download/hAshare/${queryDisplayName(uri) ?: src.name}",
                        "folderUri" to defaultReceiveFolder().toString()
                    )
                } else {
                    @Suppress("DEPRECATION")
                    val dlDir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "hAshare")
                    dlDir.mkdirs()
                    val dst = File(dlDir, src.name)
                    FileInputStream(src).use { inp -> FileOutputStream(dst).use { out -> inp.copyTo(out, 65536) } }
                    MediaScannerConnection.scanFile(this, arrayOf(dst.absolutePath), arrayOf(mime), null)
                    mapOf("label" to dst.absolutePath, "folderUri" to defaultReceiveFolder().toString())
                }
            } catch (_: Exception) {
                null
            }
        }
    }

    private fun copyToExportUri(src: File, uri: Uri) {
        FileInputStream(src).use { input ->
            val output = contentResolver.openOutputStream(uri)
                ?: throw IOException("Could not open export destination")
            output.use { input.copyTo(it, 65536) }
        }
    }

    fun queryDisplayName(uri: Uri): String? = runCatching {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { cursor ->
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index >= 0 && cursor.moveToFirst()) cursor.getString(index) else null
            }
    }.getOrNull()

    fun postTransferNotification(
        title: String,
        body: String,
        isError: Boolean,
        path: String,
        receiveFolder: Uri? = null
    ) {
        try {
            val notifId = transferNotifCounter.incrementAndGet()
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val channel = NotificationChannel(
                TRANSFER_NOTIF_CHANNEL_ID,
                "传输完成与通知",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "收到文件、剪贴板或传输异常时的系统弹窗通知"
                enableVibration(true)
                setShowBadge(true)
            }
            manager.createNotificationChannel(channel)

            val folderIntent = receiveFolder?.let { folder ->
                receiveLocationIntents(folder, preferDocumentPicker = true)
                    .firstOrNull { it.resolveActivity(packageManager) != null }
            }
            var tapIntent: Intent? = folderIntent
            if (tapIntent == null && path.isNotBlank()) {
                val file = File(path)
                if (file.exists() && file.isFile) {
                    val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
                    val ext = file.extension.lowercase()
                    val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "*/*"
                    tapIntent = Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(uri, mime)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                }
            }
            if (tapIntent == null) {
                tapIntent = Intent(this, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                }
            }
            val pendingIntent = PendingIntent.getActivity(
                this,
                notifId,
                tapIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

            val builder = Notification.Builder(this, TRANSFER_NOTIF_CHANNEL_ID)
                .setContentTitle(if (title.isBlank()) getString(R.string.app_name) else title)
                .setContentText(body)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setSmallIcon(R.drawable.ic_qs_hashare)
                .setCategory(if (isError) Notification.CATEGORY_ERROR else Notification.CATEGORY_STATUS)
                .setAutoCancel(true)
                .setContentIntent(pendingIntent)
            if (folderIntent != null) {
                builder.addAction(
                    Notification.Action.Builder(null, "打开保存位置", pendingIntent).build()
                )
            }

            manager.notify(notifId, builder.build())
        } catch (_: Throwable) {
        }
    }
}
