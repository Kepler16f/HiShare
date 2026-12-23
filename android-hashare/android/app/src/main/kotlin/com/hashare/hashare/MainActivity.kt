package com.hashare.hashare

import android.Manifest
import android.app.Activity
import android.app.DownloadManager
import android.app.StatusBarManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.AssetFileDescriptor
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.webkit.MimeTypeMap
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.content.IntentCompat
import com.hashare.hashare.SharePlatform.Companion.KEY_CAMPUS_MODE
import com.hashare.hashare.SharePlatform.Companion.KEY_CUSTOM_SAVE_LABEL
import com.hashare.hashare.SharePlatform.Companion.KEY_CUSTOM_SAVE_TREE_URI
import com.hashare.hashare.SharePlatform.Companion.PREFS_NAME
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.io.FileNotFoundException
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.nio.file.Files
import java.util.UUID

class MainActivity : FlutterActivity() {

    companion object {
        private const val REQ_PICK_FILES = 9101
        private const val REQ_NOTIF_PERM = 9102
        private const val REQ_PICK_SAVE_DIR = 9103
        private const val REQ_P2P_PERM = 9104
    }

    private var methodChannel: MethodChannel? = null
    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingDirResult: MethodChannel.Result? = null
    private val pairScanner = PairScanner(this)
    private val pendingP2pPermCallbacks = mutableListOf<(Boolean) -> Unit>()
    private var activeDownloadId: Long = -1L
    private var activeDownloadFile: File? = null
    private var downloadReceiverRegistered = false

    private val downloadCompleteReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val id = intent?.getLongExtra(DownloadManager.EXTRA_DOWNLOAD_ID, -1L) ?: -1L
            if (id != -1L && id == activeDownloadId) {
                val apkFile = activeDownloadFile
                activeDownloadId = -1L
                getSharedPreferences(PREFS_NAME, 0).edit().remove("updateId").remove("updatePath").apply()
                if (apkFile != null && apkFile.exists() && downloadStatus(id) == DownloadManager.STATUS_SUCCESSFUL) {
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
        handleIncomingIntent(intent)
        if (getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).getBoolean(KEY_CAMPUS_MODE, false)) {
            requestWifiP2pPermissionIfNeeded()
        }
        requestNotificationPermissionIfNeeded()
        registerDownloadReceiver()
        val prefs = getSharedPreferences(PREFS_NAME, 0)
        activeDownloadId = prefs.getLong("updateId", -1L)
        activeDownloadFile = prefs.getString("updatePath", null)?.let { File(it) }
        if (activeDownloadId >= 0 && downloadStatus(activeDownloadId) !in listOf(
                DownloadManager.STATUS_PENDING, DownloadManager.STATUS_RUNNING, DownloadManager.STATUS_PAUSED)) {
            downloadCompleteReceiver.onReceive(this, Intent().putExtra(DownloadManager.EXTRA_DOWNLOAD_ID, activeDownloadId))
        }
    }

    private fun downloadStatus(id: Long): Int = runCatching {
        getSystemService(DownloadManager::class.java).query(DownloadManager.Query().setFilterById(id)).use {
            if (it.moveToFirst()) it.getInt(it.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS)) else -1
        }
    }.getOrDefault(-1)

    override fun onDestroy() {
        if (downloadReceiverRegistered) {
            try {
                unregisterReceiver(downloadCompleteReceiver)
            } catch (_: Throwable) {
            }
            downloadReceiverRegistered = false
        }
        pairScanner.close()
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
        handleIncomingIntent(intent)
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine = ShareEngine.get(context)

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel = ShareEngine.channel
        ShareEngine.attach(this, MethodChannel.MethodCallHandler { call, result ->
            when (call.method) {
                "pickSaveDirectory" -> {
                    if (pendingDirResult != null) {
                        result.error("BUSY", "目录选择器已打开", null)
                        return@MethodCallHandler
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

                "requestAddQuickTile" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        val sbm = getSystemService(StatusBarManager::class.java)
                        if (sbm == null) {
                            result.success(mapOf("supported" to false, "code" to -1))
                        } else {
                            try {
                                sbm.requestAddTileService(
                                    ComponentName(this, ShareTileService::class.java),
                                    "hAshare",
                                    Icon.createWithResource(this, R.drawable.ic_qs_hashare),
                                    mainExecutor
                                ) { code ->
                                    result.success(mapOf("supported" to true, "code" to code))
                                }
                            } catch (e: Throwable) {
                                result.success(mapOf("supported" to false, "code" to -2, "error" to (e.message ?: "")))
                            }
                        }
                    } else {
                        result.success(mapOf("supported" to false, "code" to -1))
                    }
                }

                "pickFiles" -> {
                    if (pendingPickResult != null) {
                        result.error("BUSY", "文件选择器已打开", null)
                        return@MethodCallHandler
                    }
                    pendingPickResult = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                    }
                    startActivityForResult(intent, REQ_PICK_FILES)
                }

                "openFile" -> result.success(openLocalFile(call.argument<String>("path").orEmpty()))
                "openUrl" -> result.success(openExternalUrl(call.argument<String>("url").orEmpty()))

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

                "scanPair" -> pairScanner.start(call.argument<Boolean>("gallery") == true, result)
                "clipboardImage" -> {
                    val uri = runCatching {
                        getSystemService(android.content.ClipboardManager::class.java)
                            .primaryClip?.getItemAt(0)?.uri?.takeIf {
                                it.scheme == "content" && contentResolver.getType(it)?.startsWith("image/") == true
                            }
                    }.getOrNull()
                    if (uri == null) result.success(null) else Thread {
                        val path = runCatching {
                            stageUriToCache(uri, Files.createTempDirectory(sendCacheDir().toPath(), "pick_").toFile())
                        }.getOrNull()
                        runOnUiThread { result.success(path) }
                    }.start()
                }
                "clearSendCache" -> {
                    clearSendCacheDir()
                    result.success(true)
                }

                else -> result.notImplemented()
            }
        })
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        ShareEngine.detach(this)
        methodChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onResume() {
        super.onResume()
        ShareEngine.setActivityVisible(this, true)
        ShareForegroundService.startForActivity(this)
    }

    override fun onPause() {
        ShareEngine.setActivityVisible(this, false)
        super.onPause()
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
            val publishedAt = json.optString("published_at", "").trim()

            val assets = json.optJSONArray("assets") ?: org.json.JSONArray()
            val names = (0 until assets.length()).map { assets.getJSONObject(it).optString("name") }
            val selected = ReleaseApk.choose(names, Build.SUPPORTED_ABIS.toList(), latestVer)
            val asset = selected?.let { assets.getJSONObject(it.index) }
            val apkUrl = asset?.optString("browser_download_url")
            val apkName = selected?.name
            val apkSize = asset?.optLong("size") ?: 0L
            @Suppress("DEPRECATION")
            val installed = packageManager.getPackageInfo(packageName, 0).versionCode
            val diff = compareSemVer(latestVer, currentVersion)
            val hasUpdate = diff > 0 || (diff == 0 && (selected?.build ?: 0) > installed)
            mapOf(
                "ok" to true,
                "hasUpdate" to hasUpdate,
                "latestVersion" to (selected?.let { "$latestVer+${it.build}" } ?: latestVer),
                "tagName" to tagName,
                "notes" to notes,
                "htmlUrl" to htmlUrl,
                "publishedAt" to publishedAt,
                "apkUrl" to (apkUrl ?: ""),
                "apkName" to (apkName ?: ""),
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
            require(File(fileName).name == fileName)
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
            getSharedPreferences(PREFS_NAME, 0).edit().putLong("updateId", activeDownloadId)
                .putString("updatePath", dstFile.absolutePath).apply()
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

    internal fun requestWifiP2pPermissionIfNeeded(callback: ((Boolean) -> Unit)? = null) {
        if (ShareEngine.platform.hasWifiP2pPermission()) {
            callback?.invoke(true)
            return
        }
        runOnUiThread {
            if (ShareEngine.platform.hasWifiP2pPermission()) {
                callback?.invoke(true)
                return@runOnUiThread
            }
            val shouldRequest = synchronized(pendingP2pPermCallbacks) {
                val empty = pendingP2pPermCallbacks.isEmpty()
                if (callback != null) {
                    pendingP2pPermCallbacks.add(callback)
                }
                empty
            }
            if (shouldRequest) {
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(ShareEngine.platform.p2pRequiredPermission()),
                    REQ_P2P_PERM
                )
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_P2P_PERM) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            val callbacks = synchronized(pendingP2pPermCallbacks) {
                val copy = pendingP2pPermCallbacks.toList()
                pendingP2pPermCallbacks.clear()
                copy
            }
            callbacks.forEach { it.invoke(granted) }
        }
    }

    private fun sendCacheDir(appContext: Context = applicationContext): File {
        return File(appContext.cacheDir, "send_staging").apply { mkdirs() }
    }

    private fun clearSendCacheDir() {
        try {
            sendCacheDir().listFiles()?.forEach { it.deleteRecursively() }
        } catch (_: Throwable) {
        }
    }

    private fun trimOldStagingIfLowSpace(stagingRoot: File, requiredBytes: Long) {
        try {
            val need = maxOf(requiredBytes + 64L * 1024L * 1024L, 256L * 1024L * 1024L)
            if (stagingRoot.usableSpace >= need) return
            val cutoff = System.currentTimeMillis() - 10L * 60L * 1000L
            val candidates = stagingRoot.listFiles()
                ?.filter { it.isDirectory && it.lastModified() < cutoff }
                ?.sortedBy { it.lastModified() }
                ?: return
            for (dir in candidates) {
                dir.deleteRecursively()
                if (stagingRoot.usableSpace >= need) break
            }
        } catch (_: Throwable) {
        }
    }

    private fun sanitizeFileName(rawName: String?, mimeType: String? = null): String {
        var clean = (rawName ?: "")
            .replace(Regex("[\\u0000-\\u001F\\u007F]"), "")
            .replace(Regex("[/\\\\:*?\"<>|]"), "_")
            .trim()
            .trimEnd('.')
        if (clean.isEmpty() || clean == "." || clean == "..") {
            clean = "file_${System.currentTimeMillis()}"
        }
        val dot = clean.lastIndexOf('.')
        val hasExt = dot > 0 && dot < clean.length - 1 && (clean.length - dot) <= 12
        var base = if (hasExt) clean.substring(0, dot) else clean
        var ext = if (hasExt) clean.substring(dot) else ""
        if (ext.isEmpty() && !mimeType.isNullOrBlank() && mimeType != "*/*" && mimeType != "application/octet-stream") {
            val inferred = MimeTypeMap.getSingleton().getExtensionFromMimeType(mimeType)
            if (!inferred.isNullOrBlank()) {
                ext = ".$inferred"
            }
        }
        // Linux ext4/f2fs enforces a 255-byte filename limit; cap safely below 200 UTF-8 bytes
        val maxBaseBytes = (190 - ext.toByteArray(Charsets.UTF_8).size).coerceAtLeast(32)
        if (base.toByteArray(Charsets.UTF_8).size > maxBaseBytes) {
            val sb = StringBuilder()
            var used = 0
            for (ch in base) {
                val b = ch.toString().toByteArray(Charsets.UTF_8).size
                if (used + b > maxBaseBytes) break
                sb.append(ch)
                used += b
            }
            base = sb.toString().ifEmpty { "file_${System.currentTimeMillis()}" }
        }
        return "$base$ext"
    }

    private fun queryDisplayName(uri: Uri, resolver: ContentResolver = applicationContext.contentResolver): String {
        val name = ShareEngine.platform.queryDisplayName(uri)
        val mime = runCatching { resolver.getType(uri) }.getOrNull()
        val fallback = runCatching { uri.lastPathSegment?.substringAfterLast('/') }.getOrNull()
        return sanitizeFileName(name ?: fallback, mime)
    }

    private fun availableCachePath(dir: File, name: String): File {
        var path = File(dir, name)
        val dot = name.lastIndexOf('.')
        var index = 1
        while (path.exists()) {
            val candidate = if (dot > 0) {
                "${name.substring(0, dot)}_$index${name.substring(dot)}"
            } else {
                "${name}_$index"
            }
            path = File(dir, candidate)
            index++
        }
        return path
    }

    private fun isAppPrivatePath(appContext: Context, file: File): Boolean {
        val canonical = runCatching { file.canonicalPath }.getOrElse { return true }
        val privateRoots = buildList {
            runCatching { appContext.filesDir.canonicalPath }.getOrNull()?.let(::add)
            runCatching { appContext.cacheDir.canonicalPath }.getOrNull()?.let(::add)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                runCatching { appContext.dataDir.canonicalPath }.getOrNull()?.let(::add)
            }
            add("/data/data/${appContext.packageName}")
        }
        if (privateRoots.any { root -> canonical == root || canonical.startsWith("$root/") }) {
            return true
        }
        return canonical.contains("/data/user/") && canonical.contains("/${appContext.packageName}/")
    }

    private fun copyStreamBuffered(input: InputStream, output: FileOutputStream) {
        val buffer = ByteArray(512 * 1024)
        while (true) {
            val read = input.read(buffer)
            if (read <= 0) break
            output.write(buffer, 0, read)
        }
        output.flush()
    }

    private fun copyAssetFdToFile(afd: AssetFileDescriptor, dst: File) {
        val declared = afd.declaredLength
        afd.createInputStream().use { input ->
            FileOutputStream(dst).use { output ->
                if (afd.startOffset == 0L) {
                    val srcCh = input.channel
                    val srcSize = runCatching { srcCh.size() }.getOrDefault(-1L)
                    if (srcSize > 0L) {
                        val target = if (declared in 1L..srcSize) declared else srcSize
                        var transferred = 0L
                        val ok = runCatching {
                            val dstCh = output.channel
                            while (transferred < target) {
                                val n = srcCh.transferTo(
                                    transferred,
                                    minOf(4L * 1024L * 1024L, target - transferred),
                                    dstCh
                                )
                                if (n <= 0L) break
                                transferred += n
                            }
                            output.flush()
                            transferred == target
                        }.getOrDefault(false)
                        if (ok) return
                        if (transferred > 0L) {
                            throw IOException("文件通道复制未完成（$transferred/$target）")
                        }
                    }
                }
                copyStreamBuffered(input, output)
            }
        }
    }

    private fun copyContentUriWithFallback(
        resolver: ContentResolver,
        uri: Uri,
        stagingRoot: File,
        tmpFile: File
    ) {
        val retryDelaysMs = longArrayOf(0L, 180L, 450L)
        var lastError: Throwable? = null

        for ((attempt, delayMs) in retryDelaysMs.withIndex()) {
            if (delayMs > 0L) {
                runCatching { Thread.sleep(delayMs) }
            }
            tmpFile.delete()

            // 1. Standard AssetFileDescriptor (supports both regular FileProvider files and pipes)
            try {
                resolver.openAssetFileDescriptor(uri, "r")?.use { afd ->
                    if (afd.declaredLength > 0L) {
                        trimOldStagingIfLowSpace(stagingRoot, afd.declaredLength)
                    }
                    copyAssetFdToFile(afd, tmpFile)
                    return
                }
            } catch (e: Throwable) {
                lastError = e
                if (e is SecurityException) break
            }

            // 2. Direct ParcelFileDescriptor fallback
            try {
                resolver.openFileDescriptor(uri, "r")?.use { pfd ->
                    if (pfd.statSize > 0L) {
                        trimOldStagingIfLowSpace(stagingRoot, pfd.statSize)
                    }
                    ParcelFileDescriptor.AutoCloseInputStream(pfd).use { input ->
                        FileOutputStream(tmpFile).use { output ->
                            copyStreamBuffered(input, output)
                        }
                    }
                    return
                }
            } catch (e: Throwable) {
                lastError = e
                if (e is SecurityException) break
            }

            // 3. Direct ContentResolver.openInputStream fallback
            try {
                resolver.openInputStream(uri)?.use { input ->
                    FileOutputStream(tmpFile).use { output ->
                        copyStreamBuffered(input, output)
                    }
                    return
                }
            } catch (e: Throwable) {
                lastError = e
                if (e is SecurityException) break
            }

            // 4. Virtual / typed document export fallback (e.g. cloud docs, note/office apps)
            try {
                val streamMime = runCatching {
                    resolver.getStreamTypes(uri, "*/*")?.firstOrNull()
                }.getOrNull() ?: "*/*"
                resolver.openTypedAssetFileDescriptor(uri, streamMime, null)?.use { afd ->
                    if (afd.declaredLength > 0L) {
                        trimOldStagingIfLowSpace(stagingRoot, afd.declaredLength)
                    }
                    copyAssetFdToFile(afd, tmpFile)
                    return
                }
            } catch (e: Throwable) {
                lastError = e
                if (e is SecurityException) break
            }

            // Only retry transient I/O or file-not-yet-flushed errors from apps finishing large exports
            if (attempt < retryDelaysMs.lastIndex &&
                lastError !is FileNotFoundException &&
                lastError !is IOException
            ) {
                break
            }
        }
        throw (lastError ?: IOException("无法打开分享内容流"))
    }

    private fun describeStageError(error: Throwable): String {
        val msg = error.message.orEmpty()
        return when {
            error is SecurityException -> "原应用读取授权已失效"
            msg.contains("ENOSPC", ignoreCase = true) ||
                msg.contains("No space left", ignoreCase = true) -> "设备缓存空间不足"
            msg.contains("ENAMETOOLONG", ignoreCase = true) -> "文件名过长"
            error is FileNotFoundException -> "原应用文件尚未导出完成或已被清理"
            else -> "文件读取中断"
        }
    }

    private fun stageUriToCache(
        uri: Uri,
        batchDir: File,
        allowTree: Boolean = false,
        appContext: Context = applicationContext,
        onError: ((String) -> Unit)? = null
    ): String? {
        val resolver = appContext.contentResolver
        val stagingRoot = sendCacheDir(appContext)
        var destination: File? = null
        val tmpFile = File(batchDir, ".staging_${UUID.randomUUID()}.tmp")
        return try {
            if (uri.scheme == ContentResolver.SCHEME_FILE) {
                val srcPath = uri.path ?: throw IOException("无效文件路径")
                val srcFile = File(srcPath)
                if (isAppPrivatePath(appContext, srcFile) || !srcFile.isFile || !srcFile.canRead()) {
                    throw SecurityException("无法访问该文件路径")
                }
                trimOldStagingIfLowSpace(stagingRoot, srcFile.length())
                FileInputStream(srcFile).use { input ->
                    FileOutputStream(tmpFile).use { output ->
                        copyStreamBuffered(input, output)
                    }
                }
                val finalDst = availableCachePath(batchDir, sanitizeFileName(srcFile.name))
                destination = finalDst
                if (!tmpFile.renameTo(finalDst)) {
                    tmpFile.copyTo(finalDst, overwrite = true)
                    tmpFile.delete()
                }
                return finalDst.absolutePath
            }

            if (allowTree) {
                val treeDirResult = runCatching {
                    if (!DocumentsContract.isTreeUri(uri)) return@runCatching null
                    val documentId = if (DocumentsContract.isDocumentUri(appContext, uri)) {
                        DocumentsContract.getDocumentId(uri)
                    } else {
                        DocumentsContract.getTreeDocumentId(uri)
                    }
                    val document = DocumentsContract.buildDocumentUriUsingTree(uri, documentId)
                    if (resolver.getType(document) == DocumentsContract.Document.MIME_TYPE_DIR) {
                        val folder = availableCachePath(batchDir, queryDisplayName(document, resolver))
                        destination = folder
                        stageSharedTree(uri, documentId, folder, appContext)
                        folder.absolutePath
                    } else {
                        null
                    }
                }.getOrNull()
                if (treeDirResult != null) return treeDirResult
            }

            // Pin and drain the provider FD/stream first so transient exports or short-lived grants succeed
            copyContentUriWithFallback(resolver, uri, stagingRoot, tmpFile)
            val finalDst = availableCachePath(batchDir, queryDisplayName(uri, resolver))
            destination = finalDst
            if (!tmpFile.renameTo(finalDst)) {
                tmpFile.copyTo(finalDst, overwrite = true)
                tmpFile.delete()
            }
            finalDst.absolutePath
        } catch (e: Throwable) {
            tmpFile.delete()
            destination?.deleteRecursively()
            onError?.invoke(describeStageError(e))
            null
        }
    }

    private fun stageSharedTree(
        treeUri: Uri,
        rootId: String,
        destination: File,
        appContext: Context = applicationContext
    ) {
        val resolver = appContext.contentResolver
        if (!destination.mkdir()) throw IOException("Could not stage directory")
        val pending = ArrayDeque<Pair<String, File>>()
        val visited = hashSetOf(rootId)
        var stagedFile = false
        pending.addLast(rootId to destination)
        val columns = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_MIME_TYPE
        )
        while (pending.isNotEmpty()) {
            val (documentId, directory) = pending.removeFirst()
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, documentId)
            resolver.query(children, columns, null, null, null)?.use { cursor ->
                while (cursor.moveToNext()) {
                    val childId = cursor.getString(0)
                    val document = DocumentsContract.buildDocumentUriUsingTree(treeUri, childId)
                    if (cursor.getString(1) == DocumentsContract.Document.MIME_TYPE_DIR) {
                        if (!visited.add(childId)) throw IOException("Repeated shared directory")
                        val childDirectory = availableCachePath(directory, queryDisplayName(document, resolver))
                        if (!childDirectory.mkdir()) throw IOException("Could not stage directory")
                        pending.addLast(childId to childDirectory)
                    } else {
                        if (stageUriToCache(document, directory, appContext = appContext) == null) {
                            throw IOException("Could not read shared file")
                        }
                        stagedFile = true
                    }
                }
            } ?: throw IOException("Could not list shared directory")
        }
        if (!stagedFile) throw IOException("Shared directory contains no files")
    }

    private fun handleIncomingIntent(intent: Intent?) {
        if (intent == null ||
            (intent.action != Intent.ACTION_SEND && intent.action != Intent.ACTION_SEND_MULTIPLE)) return
        // Ignore stale share intents replayed by Android Recents (their URI grants have already expired)
        if ((intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return

        val uris = linkedSetOf<Uri>()
        fun addIfSupported(uri: Uri?) {
            if (uri == null) return
            val scheme = uri.scheme
            if (scheme == ContentResolver.SCHEME_CONTENT || scheme == ContentResolver.SCHEME_FILE) {
                uris.add(uri)
            }
        }
        runCatching {
            if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
                IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)
                    ?.filterIsInstance<Uri>()?.forEach(::addIfSupported)
            } else {
                addIfSupported(IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java))
            }
        }
        intent.clipData?.let { clip ->
            for (i in 0 until clip.itemCount) addIfSupported(clip.getItemAt(i).uri)
        }
        if (uris.isEmpty()) addIfSupported(intent.data)

        val sharedText = if (uris.isEmpty() && intent.action == Intent.ACTION_SEND) {
            intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.takeIf { it.isNotBlank() }
                ?: intent.clipData?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text?.toString()?.takeIf { it.isNotBlank() }
        } else {
            null
        }

        ShareEngine.beginSharedImport()
        if (uris.isEmpty() && sharedText == null) {
            ShareEngine.deliverSharedFiles(emptyList(), 1, "原应用未提供可读取的文件链接")
            return
        }

        val appContext = applicationContext
        val mainHandler = Handler(Looper.getMainLooper())
        Thread {
            var firstError: String? = null
            var failedCount = 0
            val staged = try {
                val batchDir = Files.createTempDirectory(sendCacheDir(appContext).toPath(), "share_").toFile()
                if (uris.isNotEmpty()) {
                    uris.mapNotNull { uri ->
                        stageUriToCache(uri, batchDir, allowTree = true, appContext = appContext) { reason ->
                            if (firstError == null) firstError = reason
                        }
                    }.also { list ->
                        failedCount = uris.size - list.size
                        if (list.isEmpty()) batchDir.deleteRecursively()
                    }
                } else {
                    val textFile = availableCachePath(batchDir, "分享文本.txt")
                    textFile.writeText(sharedText!!, Charsets.UTF_8)
                    listOf(textFile.absolutePath)
                }
            } catch (e: Throwable) {
                firstError = describeStageError(e)
                failedCount = maxOf(uris.size, 1)
                emptyList()
            }
            mainHandler.post {
                ShareEngine.deliverSharedFiles(staged, failedCount, firstError)
            }
        }.start()
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (pairScanner.consume(requestCode, resultCode, data)) return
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
