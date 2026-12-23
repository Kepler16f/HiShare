package com.hashare.hashare

import android.content.Context
import android.os.SystemClock
import android.provider.Settings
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
    private var pendingShareErrorDetail: String? = null
    private var activeShareImports = 0
    private var flutterReadyForSharedFiles = false
    private var coreReady = false
    private var coreEnabled = false
    private var requestId = 0

    private data class Confirmation(
        val id: Long,
        val title: String,
        val peerIp: String,
        val info: String,
        val size: String,
        val body: String,
        val deadline: Long
    )
    private var pendingConfirmation: Confirmation? = null
    private var answeredConfirmationId: Long? = null
    private lateinit var confirmationOverlay: ReceiveConfirmationOverlay

    fun get(context: Context): FlutterEngine {
        engine?.let { return it }
        val app = context.applicationContext
        platform = SharePlatform(app)
        confirmationOverlay = ReceiveConfirmationOverlay(
            app,
            ::respondToConfirmation,
            { _ -> },
            { _ -> }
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
        updateConfirmationPresentation()
    }

    fun beginSharedImport() {
        activeShareImports++
        if (flutterReadyForSharedFiles) {
            channel.invokeMethod("onSharedFiles", sharedImportResult(emptyList(), 0, null))
        }
    }

    fun deliverSharedFiles(paths: List<String>, failedCount: Int, errorDetail: String? = null) {
        activeShareImports = (activeShareImports - 1).coerceAtLeast(0)
        if (flutterReadyForSharedFiles) {
            channel.invokeMethod("onSharedFiles", sharedImportResult(paths, failedCount, errorDetail))
        } else {
            pendingSharedPaths.addAll(paths)
            pendingShareFailures += failedCount
            if (pendingShareErrorDetail == null && !errorDetail.isNullOrBlank()) {
                pendingShareErrorDetail = errorDetail
            }
        }
    }

    private fun sharedImportResult(paths: List<String>, failedCount: Int, errorDetail: String?) =
        mapOf(
            "paths" to paths,
            "failedCount" to failedCount,
            "importing" to (activeShareImports > 0),
            "errorDetail" to (errorDetail ?: "")
        )

    fun setCoreEnabled(enabled: Boolean, forceReport: Boolean = false) {
        if (coreEnabled == enabled && !forceReport) return
        coreEnabled = enabled
        if (!enabled) {
            pendingConfirmation = null
            answeredConfirmationId = null
            if (::confirmationOverlay.isInitialized && ::platform.isInitialized) {
                updateConfirmationPresentation()
            }
        }
        requestId++
        if (coreReady) notifyCore()
    }

    fun checkRunning(id: Int, running: Boolean) {
        if (coreReady && coreEnabled && requestId == id &&
            (!running || !ShareForegroundService.isServiceRunning)) {
            setCoreEnabled(true, forceReport = true)
        }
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
                result.success(if (enabled) ShareForegroundService.requestStart(platform)
                    else ShareForegroundService.requestStop(platform))
            }
            "transferSettled" -> {
                ShareForegroundService.afterTransfer(platform, call.argument<Int>("id") ?: -1,
                    call.argument<Boolean>("running") == true)
                result.success(null)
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
                result.success(
                    sharedImportResult(
                        ArrayList(pendingSharedPaths),
                        pendingShareFailures,
                        pendingShareErrorDetail
                    )
                )
                pendingSharedPaths.clear()
                pendingShareFailures = 0
                pendingShareErrorDetail = null
            }
            "updatePendingConfirmation" -> {
                val title = call.argument<String>("title")
                val id = call.argument<Number>("id")?.toLong()
                pendingConfirmation = if (title != null && id != null) {
                    val remainingMs = (call.argument<Int>("remainingSecs") ?: 0) * 1000L
                    Confirmation(
                        id = id,
                        title = title,
                        peerIp = call.argument<String>("peerIp").orEmpty(),
                        info = call.argument<String>("info").orEmpty(),
                        size = call.argument<String>("size").orEmpty(),
                        body = call.argument<String>("body").orEmpty(),
                        deadline = SystemClock.elapsedRealtime() + remainingMs
                    )
                } else null
                if (pendingConfirmation?.id != answeredConfirmationId) answeredConfirmationId = null
                updateConfirmationPresentation()
                result.success(null)
            }
            else -> if (!platform.handleMethod(call, result)) {
                val handler = activityHandler
                if (handler != null) handler.onMethodCall(call, result) else result.notImplemented()
            }
        }
    }

    private fun respondToConfirmation(id: Long, accept: Boolean) {
        val pending = pendingConfirmation ?: return
        if (pending.id != id || answeredConfirmationId == id ||
            pending.deadline <= SystemClock.elapsedRealtime()
        ) return
        answeredConfirmationId = id
        confirmationOverlay.dismiss()
        channel.invokeMethod("onConfirmationResponse", mapOf("id" to id, "accept" to accept))
    }

    private fun updateConfirmationPresentation() {
        val pending = pendingConfirmation
        val remaining = pending?.deadline?.minus(SystemClock.elapsedRealtime()) ?: 0
        if (pending == null || remaining <= 0 || visibleActivity != null || !coreEnabled) {
            confirmationOverlay.dismiss()
            platform.clearConfirmation()
            return
        }

        val overlayState = ReceivePanelState(
            id = pending.id,
            phase = "confirm",
            title = pending.title,
            subtitle = pending.peerIp,
            info = pending.info,
            size = pending.size,
            progress = null,
            deadline = pending.deadline,
            folderUri = null
        )
        if (Settings.canDrawOverlays(platform) && confirmationOverlay.show(overlayState)) {
            platform.clearConfirmation()
        } else {
            confirmationOverlay.dismiss()
            platform.showConfirmation(pending.title, pending.body, remaining)
        }
    }

    fun notifyLanChanged() {
        if (coreReady && coreEnabled) channel.invokeMethod("onLanChanged", null)
    }
}
