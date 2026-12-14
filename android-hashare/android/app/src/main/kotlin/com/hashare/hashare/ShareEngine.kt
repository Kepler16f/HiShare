package com.hashare.hashare

import android.content.Context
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

    private data class Confirmation(val title: String, val body: String, val deadline: Long)
    private var pendingConfirmation: Confirmation? = null

    fun get(context: Context): FlutterEngine {
        engine?.let { return it }
        val app = context.applicationContext
        platform = SharePlatform(app)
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
        updateConfirmationNotification()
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

    fun setCoreEnabled(enabled: Boolean, forceReport: Boolean = false) {
        if (coreEnabled == enabled && !forceReport) return
        coreEnabled = enabled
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
                result.success(sharedImportResult(ArrayList(pendingSharedPaths), pendingShareFailures))
                pendingSharedPaths.clear()
                pendingShareFailures = 0
            }
            "updatePendingConfirmation" -> {
                val title = call.argument<String>("title")
                pendingConfirmation = title?.let {
                    val remainingMs = (call.argument<Int>("remainingSecs") ?: 0) * 1000L
                    Confirmation(it, call.argument<String>("body").orEmpty(), SystemClock.elapsedRealtime() + remainingMs)
                }
                updateConfirmationNotification()
                result.success(null)
            }
            else -> if (!platform.handleMethod(call, result)) {
                val handler = activityHandler
                if (handler != null) handler.onMethodCall(call, result) else result.notImplemented()
            }
        }
    }

    private fun updateConfirmationNotification() {
        val pending = pendingConfirmation
        val remaining = pending?.deadline?.minus(SystemClock.elapsedRealtime()) ?: 0
        if (pending != null && remaining > 0 && visibleActivity == null) {
            platform.showConfirmation(pending.title, pending.body, remaining)
        } else {
            platform.clearConfirmation()
        }
    }

    fun notifyLanChanged() {
        if (coreReady && coreEnabled) channel.invokeMethod("onLanChanged", null)
    }
}
