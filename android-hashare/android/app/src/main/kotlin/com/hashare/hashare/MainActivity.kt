package com.hashare.hashare

import android.Manifest
import android.app.Activity
import android.app.DownloadManager
import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.webkit.MimeTypeMap
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.URL
import java.util.Collections
import java.util.TimeZone

class MainActivity : FlutterActivity() {

    companion object {
        private const val CHANNEL = "com.hashare.app/native"
        private const val PREFS_NAME = "hashare_prefs"
        private const val KEY_AUTO_CHECK_UPDATE = "auto_check_update"
        private const val KEY_CUSTOM_DEVICE_NAME = "custom_device_name"
        private const val KEY_CUSTOM_SAVE_TREE_URI = "custom_save_tree_uri"
        private const val KEY_CUSTOM_SAVE_LABEL = "custom_save_label"
        private const val KEY_TCP_PORT = "tcp_port"
        private const val KEY_UDP_PORT = "udp_port"
        private const val KEY_CAMPUS_MODE = "campus_cross_subnet_enabled"
        private const val REQ_PICK_FILES = 9101
        private const val REQ_NOTIF_PERM = 9102
        private const val REQ_PICK_SAVE_DIR = 9103
    }

    private var methodChannel: MethodChannel? = null
    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingDirResult: MethodChannel.Result? = null
    private val pendingSharedPaths = mutableListOf<String>()
    private var activeDownloadId: Long = -1L
    private var activeDownloadFile: File? = null
    private var downloadReceiverRegistered = false

    private val downloadCompleteReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val id = intent?.getLongExtra(DownloadManager.EXTRA_DOWNLOAD_ID, -1L) ?: -1L
            if (id != -1L && id == activeDownloadId) {
                val apkFile = activeDownloadFile
                activeDownloadId = -1L
                if (apkFile != null && apkFile.exists()) {
                    installApkFile(apkFile)
                    runOnUiThread {
                        methodChannel?.invokeMethod(
                            "onUpdateDownloadEvent",
                            mapOf("status" to "completed", "path" to apkFile.absolutePath)
                        )
                    }
                } else {
                    runOnUiThread {
                        methodChannel?.invokeMethod(
                            "onUpdateDownloadEvent",
                            mapOf("status" to "failed", "message" to "安装包文件未找到")
                        )
                    }
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleIncomingIntent(intent, notifyFlutter = false)
        requestNotificationPermissionIfNeeded()
        registerDownloadReceiver()
    }

    override fun onDestroy() {
        if (downloadReceiverRegistered) {
            try {
                unregisterReceiver(downloadCompleteReceiver)
            } catch (_: Throwable) {
            }
            downloadReceiverRegistered = false
        }
        super.onDestroy()
    }

    private fun registerDownloadReceiver() {
        if (downloadReceiverRegistered) return
        val filter = IntentFilter(DownloadManager.ACTION_DOWNLOAD_COMPLETE)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(downloadCompleteReceiver, filter, Context.RECEIVER_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(downloadCompleteReceiver, filter)
        }
        downloadReceiverRegistered = true
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent, notifyFlutter = true)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel = ch
        ch.setMethodCallHandler { call, result ->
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
                    val tzOffsetSecs = TimeZone.getDefault().getOffset(System.currentTimeMillis()) / 1000L
                    val pkgInfo = runCatching {
                        packageManager.getPackageInfo(packageName, 0)
                    }.getOrNull()
                    result.success(
                        mapOf(
                            "deviceName" to deviceName,
                            "dataDir" to dataDir.absolutePath,
                            "recvDir" to recvDir.absolutePath,
                            "publicDirLabel" to (if (hasCustomSaveDir && !customSaveLabel.isNullOrBlank()) customSaveLabel else "Download/hAshare"),
                            "hasCustomSaveDir" to hasCustomSaveDir,
                            "tcpPort" to tcpPort,
                            "udpPort" to udpPort,
                            "campusMode" to campusMode,
                            "tzOffsetSecs" to tzOffsetSecs,
                            "versionName" to (pkgInfo?.versionName ?: "0.1.1"),
                            "autoCheckUpdate" to autoCheckUpdate
                        )
                    )
                }

                "setCampusMode" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                        .edit().putBoolean(KEY_CAMPUS_MODE, enabled).apply()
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

                "pickSaveDirectory" -> {
                    if (pendingDirResult != null) {
                        result.error("BUSY", "目录选择器已打开", null)
                        return@setMethodCallHandler
                    }
                    pendingDirResult = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                        addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                        )
                    }
                    startActivityForResult(intent, REQ_PICK_SAVE_DIR)
                }

                "resetSaveDirectory" -> {
                    getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                        .edit()
                        .remove(KEY_CUSTOM_SAVE_TREE_URI)
                        .remove(KEY_CUSTOM_SAVE_LABEL)
                        .apply()
                    result.success("Download/hAshare")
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

                "getLanInterfaces" -> {
                    result.success(collectLanInterfaces())
                }

                "startForegroundService" -> {
                    val name = call.argument<String>("deviceName") ?: resolveDeviceName()
                    val port = call.argument<Int>("port") ?: 5684
                    val svcIntent = Intent(this, ShareForegroundService::class.java).apply {
                        action = ShareForegroundService.ACTION_START
                        putExtra(ShareForegroundService.EXTRA_DEVICE_NAME, name)
                        putExtra(ShareForegroundService.EXTRA_PORT, port)
                    }
                    try {
                        ContextCompat.startForegroundService(this, svcIntent)
                        result.success(true)
                    } catch (_: Throwable) {
                        result.success(false)
                    }
                }

                "stopForegroundService" -> {
                    val svcIntent = Intent(this, ShareForegroundService::class.java).apply {
                        action = ShareForegroundService.ACTION_STOP
                    }
                    try {
                        startService(svcIntent)
                    } catch (_: Throwable) {
                    }
                    result.success(true)
                }

                "pickFiles" -> {
                    if (pendingPickResult != null) {
                        result.error("BUSY", "文件选择器已打开", null)
                        return@setMethodCallHandler
                    }
                    pendingPickResult = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                    }
                    startActivityForResult(intent, REQ_PICK_FILES)
                }

                "takePendingSharedFiles" -> {
                    val copy = ArrayList(pendingSharedPaths)
                    pendingSharedPaths.clear()
                    result.success(copy)
                }

                "exportToPublicDownloads" -> {
                    val paths = call.argument<List<String>>("paths") ?: emptyList()
                    Thread {
                        val exported = exportFilesToDownloads(paths)
                        runOnUiThread { result.success(exported) }
                    }.start()
                }

                "copyToClipboard" -> {
                    val text = call.argument<String>("text") ?: ""
                    val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                    cm.setPrimaryClip(ClipData.newPlainText("hAshare", text))
                    result.success(true)
                }

                "openFile" -> {
                    val path = call.argument<String>("path") ?: ""
                    result.success(openLocalFile(path))
                }

                "openUrl" -> {
                    val url = call.argument<String>("url") ?: ""
                    result.success(openExternalUrl(url))
                }

                "checkGithubUpdate" -> {
                    val repo = call.argument<String>("repo") ?: "Kepler16f/HiShare"
                    val currentVer = call.argument<String>("currentVersion") ?: "0.1.0"
                    Thread {
                        val info = fetchLatestRelease(repo, currentVer)
                        runOnUiThread { result.success(info) }
                    }.start()
                }

                "startBackgroundUpdateDownload" -> {
                    val url = call.argument<String>("url") ?: ""
                    val fileName = call.argument<String>("fileName") ?: "hAshare-update.apk"
                    result.success(enqueueBackgroundApkDownload(url, fileName))
                }

                "clearSendCache" -> {
                    clearSendCacheDir()
                    result.success(true)
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun fetchLatestRelease(repo: String, currentVersion: String): Map<String, Any?> {
        return try {
            val apiUrl = URL("https://api.github.com/repos/$repo/releases/latest")
            val conn = (apiUrl.openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 10000
                readTimeout = 12000
                setRequestProperty("Accept", "application/vnd.github+json")
                setRequestProperty("User-Agent", "hAshare-Android/$currentVersion")
            }
            val code = conn.responseCode
            if (code == 404) {
                return mapOf("ok" to true, "hasUpdate" to false, "latestVersion" to currentVersion, "message" to "当前已是最新版本")
            }
            if (code !in 200..299) {
                return mapOf("ok" to false, "message" to "检查更新失败（HTTP $code）")
            }
            val bodyText = conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
            val json = JSONObject(bodyText)
            val tagName = json.optString("tag_name", "").trim()
            val latestVer = tagName.removePrefix("v").removePrefix("V")
            val notes = json.optString("body", "").trim()
            val htmlUrl = json.optString("html_url", "https://github.com/$repo/releases")

            var apkUrl: String? = null
            var apkName: String? = null
            var apkSize = 0L
            val assets = json.optJSONArray("assets")
            if (assets != null) {
                for (i in 0 until assets.length()) {
                    val a = assets.getJSONObject(i)
                    val name = a.optString("name", "")
                    if (name.lowercase().endsWith(".apk")) {
                        apkName = name
                        apkUrl = a.optString("browser_download_url", "")
                        apkSize = a.optLong("size", 0L)
                        if (name.lowercase().contains("arm64")) break
                    }
                }
            }

            val hasUpdate = compareSemVer(latestVer, currentVersion) > 0
            mapOf(
                "ok" to true,
                "hasUpdate" to hasUpdate,
                "latestVersion" to latestVer,
                "tagName" to tagName,
                "notes" to notes,
                "htmlUrl" to htmlUrl,
                "apkUrl" to (apkUrl ?: ""),
                "apkName" to (apkName ?: "hAshare-$latestVer-arm64.apk"),
                "apkSize" to apkSize
            )
        } catch (e: Throwable) {
            mapOf("ok" to false, "message" to "网络请求失败：${e.message ?: "请检查网络"}")
        }
    }

    private fun compareSemVer(a: String, b: String): Int {
        val pa = a.split(Regex("[^0-9]+")).filter { it.isNotEmpty() }.map { it.toIntOrNull() ?: 0 }
        val pb = b.split(Regex("[^0-9]+")).filter { it.isNotEmpty() }.map { it.toIntOrNull() ?: 0 }
        val n = maxOf(pa.size, pb.size)
        for (i in 0 until n) {
            val va = pa.getOrElse(i) { 0 }
            val vb = pb.getOrElse(i) { 0 }
            if (va != vb) return va.compareTo(vb)
        }
        return 0
    }

    private fun enqueueBackgroundApkDownload(url: String, fileName: String): Map<String, Any?> {
        if (url.isBlank()) {
            return mapOf("ok" to false, "message" to "无效的下载地址")
        }
        return try {
            val dir = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: filesDir
            val updateDir = File(dir, "updates").apply { mkdirs() }
            updateDir.listFiles()?.forEach { if (it.name.endsWith(".apk")) it.delete() }
            val dstFile = File(updateDir, fileName)

            val dm = getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
            val req = DownloadManager.Request(Uri.parse(url)).apply {
                setTitle("正在下载 hAshare 更新")
                setDescription(fileName)
                setMimeType("application/vnd.android.package-archive")
                setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
                setDestinationUri(Uri.fromFile(dstFile))
                setAllowedOverMetered(true)
                setAllowedOverRoaming(true)
            }
            activeDownloadFile = dstFile
            activeDownloadId = dm.enqueue(req)
            mapOf("ok" to true, "downloadId" to activeDownloadId, "path" to dstFile.absolutePath)
        } catch (e: Throwable) {
            mapOf("ok" to false, "message" to "启动后台下载失败：${e.message ?: "未知错误"}")
        }
    }

    private fun installApkFile(apkFile: File) {
        try {
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", apkFile)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(intent)
        } catch (_: Throwable) {
        }
    }

    private fun openExternalUrl(url: String): Boolean {
        return try {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (ContextCompat.checkSelfPermission(
                    this,
                    Manifest.permission.POST_NOTIFICATIONS
                ) != PackageManager.PERMISSION_GRANTED
            ) {
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    REQ_NOTIF_PERM
                )
            }
        }
    }

    private fun resolveDeviceName(): String {
        val candidates = listOf(
            runCatching { Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME) }.getOrNull(),
            runCatching { Settings.Secure.getString(contentResolver, "bluetooth_name") }.getOrNull(),
            Build.MODEL
        )
        return candidates.firstOrNull { !it.isNullOrBlank() }?.trim() ?: "hAshare Android"
    }

    private fun prefixToMask(prefixLength: Short): String {
        val len = prefixLength.toInt().coerceIn(0, 32)
        val mask = if (len == 0) 0 else (-1 shl (32 - len))
        return "${(mask ushr 24) and 0xFF}.${(mask ushr 16) and 0xFF}.${(mask ushr 8) and 0xFF}.${mask and 0xFF}"
    }

    private fun collectLanInterfaces(): List<Map<String, String>> {
        val out = mutableListOf<Map<String, String>>()
        try {
            val ifaces = Collections.list(NetworkInterface.getNetworkInterfaces())
            for (iface in ifaces) {
                if (!iface.isUp || iface.isLoopback || iface.isVirtual) continue
                val lname = iface.name.lowercase()
                if (lname.startsWith("rmnet") || lname.startsWith("ccmni") || lname.startsWith("tun") || lname.startsWith("ppp")) {
                    continue
                }
                for (ia in iface.interfaceAddresses) {
                    val addr = ia.address
                    if (addr is Inet4Address && !addr.isLoopbackAddress && !addr.isLinkLocalAddress) {
                        val ip = addr.hostAddress ?: continue
                        val mask = prefixToMask(ia.networkPrefixLength)
                        out.add(mapOf("ip" to ip, "mask" to mask, "name" to iface.name))
                    }
                }
            }
        } catch (_: Throwable) {
        }
        return out
    }

    private fun sendCacheDir(): File {
        return File(cacheDir, "send_staging").apply { mkdirs() }
    }

    private fun clearSendCacheDir() {
        try {
            sendCacheDir().listFiles()?.forEach { it.deleteRecursively() }
        } catch (_: Throwable) {
        }
    }

    private fun queryDisplayName(uri: Uri): String {
        var name: String? = null
        try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) name = c.getString(idx)
                }
            }
        } catch (_: Throwable) {
        }
        val clean = (name ?: uri.lastPathSegment ?: "file_${System.currentTimeMillis()}")
            .replace(Regex("[/\\\\:*?\"<>|]"), "_")
            .trim()
        return if (clean.isEmpty()) "file_${System.currentTimeMillis()}" else clean
    }

    private fun stageUriToCache(uri: Uri, batchDir: File): String? {
        return try {
            val origName = queryDisplayName(uri)
            var dst = File(batchDir, origName)
            var idx = 1
            while (dst.exists()) {
                val dot = origName.lastIndexOf('.')
                val alt = if (dot > 0) {
                    "${origName.substring(0, dot)}_$idx${origName.substring(dot)}"
                } else {
                    "${origName}_$idx"
                }
                dst = File(batchDir, alt)
                idx++
            }
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(dst).use { output ->
                    input.copyTo(output, 65536)
                }
            } ?: return null
            dst.absolutePath
        } catch (_: Throwable) {
            null
        }
    }

    private fun handleIncomingIntent(intent: Intent?, notifyFlutter: Boolean) {
        if (intent == null) return
        val uris = mutableListOf<Uri>()
        when (intent.action) {
            Intent.ACTION_SEND -> {
                val u = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
                if (u != null) uris.add(u)
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val list = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
                }
                if (list != null) uris.addAll(list)
            }
        }
        if (uris.isEmpty()) return

        Thread {
            val batchDir = File(sendCacheDir(), "share_${System.currentTimeMillis()}").apply { mkdirs() }
            val staged = uris.mapNotNull { stageUriToCache(it, batchDir) }
            if (staged.isNotEmpty()) {
                runOnUiThread {
                    if (notifyFlutter && methodChannel != null) {
                        methodChannel?.invokeMethod("onSharedFiles", staged)
                    } else {
                        pendingSharedPaths.addAll(staged)
                    }
                }
            }
        }.start()
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_PICK_FILES) {
            val res = pendingPickResult
            pendingPickResult = null
            if (res == null) return
            if (resultCode != Activity.RESULT_OK || data == null) {
                res.success(emptyList<String>())
                return
            }
            val uris = mutableListOf<Uri>()
            val clip = data.clipData
            if (clip != null) {
                for (i in 0 until clip.itemCount) {
                    clip.getItemAt(i)?.uri?.let { uris.add(it) }
                }
            } else {
                data.data?.let { uris.add(it) }
            }
            Thread {
                val batchDir = File(sendCacheDir(), "pick_${System.currentTimeMillis()}").apply { mkdirs() }
                val staged = uris.mapNotNull { stageUriToCache(it, batchDir) }
                runOnUiThread { res.success(staged) }
            }.start()
            return
        }
        if (requestCode == REQ_PICK_SAVE_DIR) {
            val res = pendingDirResult
            pendingDirResult = null
            if (res == null) return
            val treeUri = if (resultCode == Activity.RESULT_OK) data?.data else null
            if (treeUri == null) {
                res.success(null)
                return
            }
            try {
                val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                contentResolver.takePersistableUriPermission(treeUri, flags)
            } catch (_: Throwable) {
            }
            val label = formatTreeUriLabel(treeUri)
            getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString(KEY_CUSTOM_SAVE_TREE_URI, treeUri.toString())
                .putString(KEY_CUSTOM_SAVE_LABEL, label)
                .apply()
            res.success(mapOf("uri" to treeUri.toString(), "label" to label))
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun formatTreeUriLabel(treeUri: Uri): String {
        val docId = runCatching { DocumentsContract.getTreeDocumentId(treeUri) }.getOrNull()
            ?: return treeUri.lastPathSegment ?: "自定义目录"
        if (docId.startsWith("primary:")) {
            val rel = docId.removePrefix("primary:").trim('/')
            return if (rel.isEmpty()) "内部存储" else "内部存储/$rel"
        }
        return docId.replace(':', '/')
    }

    private fun exportFilesToDownloads(paths: List<String>): List<String> {
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val customTreeStr = prefs.getString(KEY_CUSTOM_SAVE_TREE_URI, null)
        val customLabel = prefs.getString(KEY_CUSTOM_SAVE_LABEL, null) ?: "自定义目录"
        val exported = mutableListOf<String>()
        for (p in paths) {
            val src = File(p)
            if (!src.exists() || !src.isFile) continue
            try {
                val ext = src.extension.lowercase()
                val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "application/octet-stream"
                if (!customTreeStr.isNullOrBlank()) {
                    val treeUri = Uri.parse(customTreeStr)
                    val parentDocId = DocumentsContract.getTreeDocumentId(treeUri)
                    val parentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, parentDocId)
                    val created = DocumentsContract.createDocument(contentResolver, parentUri, mime, src.name)
                    if (created != null) {
                        contentResolver.openOutputStream(created)?.use { out ->
                            FileInputStream(src).use { inp -> inp.copyTo(out, 65536) }
                        }
                        exported.add("$customLabel/${src.name}")
                        continue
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
                    if (uri != null) {
                        contentResolver.openOutputStream(uri)?.use { out ->
                            FileInputStream(src).use { inp -> inp.copyTo(out, 65536) }
                        }
                        values.clear()
                        values.put(MediaStore.Downloads.IS_PENDING, 0)
                        contentResolver.update(uri, values, null, null)
                        exported.add("Download/hAshare/${src.name}")
                    }
                } else {
                    @Suppress("DEPRECATION")
                    val dlDir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "hAshare")
                    dlDir.mkdirs()
                    val dst = File(dlDir, src.name)
                    FileInputStream(src).use { inp -> FileOutputStream(dst).use { out -> inp.copyTo(out, 65536) } }
                    MediaScannerConnection.scanFile(this, arrayOf(dst.absolutePath), arrayOf(mime), null)
                    exported.add(dst.absolutePath)
                }
            } catch (_: Throwable) {
            }
        }
        return exported
    }

    private fun openLocalFile(path: String): Boolean {
        return try {
            val file = File(path)
            if (!file.exists()) return false
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val ext = file.extension.lowercase()
            val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "*/*"
            val viewIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mime)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(viewIntent, "打开文件"))
            true
        } catch (_: Throwable) {
            false
        }
    }
}
