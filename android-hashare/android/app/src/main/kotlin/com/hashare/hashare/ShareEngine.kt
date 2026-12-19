package com.hashare.hashare

import android.content.Context
import android.net.Uri
import android.widget.Toast
import android.os.SystemClock
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

internal object ShareEngine {
    private const val CHANNEL = "com.hashare.app/native"
    private var engine: FlutterEngine? = null
    lateinit var platform: SharePlatform
        private set
    lateinit var channel: MethodChannel
        private set

    private var activity: MainActivity? = null
    private var activityHandler: MethodChannel.MethodCallHandler? = null
    @Volatile
    var visibleActivity: MainActivity? = null
        private set

    private val pendingSharedPaths = mutableListOf<String>()
    private var pendingShareFailures = 0
    private var activeShareImports = 0
    private var flutterReadyForSharedFiles = false
    private var coreReady = false
    private var coreEnabled = false
    private var requestId = 0

    private lateinit var confirmationOverlay: ReceiveConfirmationOverlay
    private var receivePanel: ReceivePanelState? = null
    private var answeredConfirmationId: Long? = null

    fun get(context: Context): FlutterEngine {
        engine?.let { return it }
        val app = context.applicationContext
        platform = SharePlatform(app)
        confirmationOverlay = ReceiveConfirmationOverlay(
            app, ::respondToConfirmation, ::openReceivedFolder, ::closeReceivePanel
        )
        return FlutterEngine(app).also { created ->
            engine = created
            channel = MethodChannel(created.dartExecutor.binaryMessenger, CHANNEL)
            channel.setMethodCallHandler(::handleMethod)
            created.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        }
    }

    fun attach(activity: MainActivity, handler: MethodChannel.MethodCallHandler) {
        this.activity = activity
        activityHandler = handler
    }

    fun detach(activity: MainActivity) {
        setActivityVisible(activity, false)
        if (this.activity !== activity) return
        this.activity = null
        activityHandler = null
    }

    fun setActivityVisible(activity: MainActivity, visible: Boolean) {
        if (visible) {
            visibleActivity = activity
        } else if (visibleActivity === activity) {
            visibleActivity = null
        } else {
            return
        }
        updateConfirmationOverlay()
    }

    fun beginSharedImport() {
        activeShareImports++
        if (flutterReadyForSharedFiles) {
            channel.invokeMethod("onSharedFiles", sharedImportResult(emptyList(), 0))
        }
    }

    fun deliverSharedFiles(paths: List<String>, failedCount: Int) {
        activeShareImports--
        if (flutterReadyForSharedFiles) {
            channel.invokeMethod("onSharedFiles", sharedImportResult(paths, failedCount))
        } else {
            pendingSharedPaths.addAll(paths)
            pendingShareFailures += failedCount
        }
    }

    private fun sharedImportResult(paths: List<String>, failedCount: Int) =
        mapOf("paths" to paths, "failedCount" to failedCount, "importing" to (activeShareImports > 0))

    fun setCoreEnabled(enabled: Boolean) {
        if (coreEnabled == enabled) return
        coreEnabled = enabled
        if (!enabled) {
            receivePanel = null
            answeredConfirmationId = null
            updateConfirmationOverlay()
        }
        requestId++
        if (coreReady) notifyCore()
    }

    private fun notifyCore() {
        channel.invokeMethod("onServiceRequested", mapOf("enabled" to coreEnabled, "id" to requestId))
    }

    private fun handleMethod(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "coreReady" -> {
                coreReady = true
                if (requestId > 0) notifyCore()
                result.success(null)
            }
            "requestShareService" -> {
                val enabled = call.argument<Boolean>("enabled") == true
                val expectedId = call.argument<Int>("expectedRequestId")
                result.success(when {
                    expectedId != null && expectedId != requestId -> false
                    enabled -> ShareForegroundService.requestStart(platform)
                    else -> ShareForegroundService.requestStop(platform)
                })
            }
            "reportShareService" -> {
                if (call.argument<Int>("id") == requestId) {
                    ShareForegroundService.reportCoreState(
                        call.argument<Boolean>("running") == true,
                        call.argument<String>("deviceName").orEmpty(),
                        call.argument<Int>("port") ?: 5684,
                        call.argument<Int>("error") ?: 0
                    )
                }
                result.success(null)
            }
            "takePendingSharedFiles" -> {
                flutterReadyForSharedFiles = true
                result.success(sharedImportResult(ArrayList(pendingSharedPaths), pendingShareFailures))
                pendingSharedPaths.clear()
                pendingShareFailures = 0
            }
            "updateReceivePanel" -> {
                val id = call.argument<Number>("id")?.toLong()
                val phase = call.argument<String>("phase")
                val previous = receivePanel
                receivePanel = if (coreEnabled && id != null && phase != null) {
                    val deadline = if (phase == "confirm") {
                        if (previous?.id == id && previous.phase == phase) {
                            previous.deadline
                        } else {
                            val remaining = (call.argument<Int>("remainingSecs") ?: 0) * 1000L
                            SystemClock.elapsedRealtime() + remaining
                        }
                    } else {
                        null
                    }
                    ReceivePanelState(
                        id = id,
                        phase = phase,
                        title = call.argument<String>("title").orEmpty(),
                        subtitle = call.argument<String>("subtitle").orEmpty(),
                        info = call.argument<String>("info").orEmpty(),
                        size = call.argument<String>("size").orEmpty(),
                        progress = call.argument<Int>("progress"),
                        deadline = deadline,
                        folderUri = call.argument<String>("folderUri")
                    )
                } else {
                    null
                }
                updateConfirmationOverlay()
                result.success(null)
            }
            else -> if (!platform.handleMethod(call, result)) {
                val handler = activityHandler
                if (handler != null) handler.onMethodCall(call, result) else result.notImplemented()
            }
        }
    }

    private fun respondToConfirmation(id: Long, accept: Boolean) {
        val pending = receivePanel ?: return
        if (pending.id != id || pending.phase != "confirm" || answeredConfirmationId == id ||
            (pending.deadline ?: 0) <= SystemClock.elapsedRealtime()
        ) return
        answeredConfirmationId = id
        channel.invokeMethod("onConfirmationResponse", mapOf("id" to id, "accept" to accept))
    }

    private fun openReceivedFolder(id: Long) {
        val panel = receivePanel ?: return
        val folder = panel.folderUri ?: return
        if (panel.id != id || panel.phase != "finished") return
        if (platform.openReceiveLocation(Uri.parse(folder))) {
            closeReceivePanel(id)
        } else {
            Toast.makeText(platform, "无法在文件管理器中打开保存位置", Toast.LENGTH_SHORT).show()
        }
    }

    private fun closeReceivePanel(id: Long) {
        if (receivePanel?.id != id || receivePanel?.phase != "finished") return
        receivePanel = null
        updateConfirmationOverlay()
        channel.invokeMethod("onReceivePanelClosed", id)
    }

    private fun updateConfirmationOverlay() {
        val panel = receivePanel
        if (panel != null) {
            confirmationOverlay.show(panel)
        } else {
            confirmationOverlay.dismiss()
        }
    }

    fun notifyLanChanged() {
        if (coreReady && coreEnabled) channel.invokeMethod("onLanChanged", null)
    }
}
