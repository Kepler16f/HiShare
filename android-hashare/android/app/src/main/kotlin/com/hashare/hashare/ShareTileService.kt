package com.hashare.hashare

import android.app.Activity
import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.widget.Toast

class ShareTileService : TileService() {

    companion object {
        // Standard tile mode binds on panel expansion, even after process death.
        private var listening: ShareTileService? = null

        fun requestSync() {
            listening?.syncTileUi()
        }

        fun retryIfListening(): Boolean {
            val tile = listening ?: return false
            tile.retryFromTile()
            return true
        }
    }

    override fun onTileAdded() {
        super.onTileAdded()
        syncTileUi()
    }

    override fun onStartListening() {
        super.onStartListening()
        listening = this
        ShareForegroundService.restoreIfNeeded(this)
        syncTileUi()
    }

    override fun onStopListening() {
        if (listening === this) listening = null
        super.onStopListening()
    }

    override fun onClick() {
        super.onClick()
        if (ShareForegroundService.isServiceRunning) {
            ShareForegroundService.requestStop(this)
        } else if (!ShareForegroundService.requestStart(this, fromTile = true)) {
            retryFromTile()
        }
        syncTileUi()
    }

    @Suppress("DEPRECATION")
    private fun retryFromTile() {
        val intent = Intent(this, TileStartActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            if (Build.VERSION.SDK_INT >= 34) {
                startActivityAndCollapse(PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_IMMUTABLE))
            } else {
                startActivityAndCollapse(intent)
            }
        } catch (e: RuntimeException) {
            android.util.Log.w("hAshare", "Tile retry rejected", e)
            Toast.makeText(this, "无法启动互传，请检查后台运行权限", Toast.LENGTH_LONG).show()
        }
    }

    private fun syncTileUi() {
        val tile = qsTile ?: return
        val active = ShareForegroundService.isServiceRunning
        tile.label = "hAshare"
        tile.state = if (active || ShareForegroundService.isServiceRequested) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tile.subtitle = when {
                active -> "已开启"
                ShareForegroundService.isServiceRequested -> "正在启动"
                else -> "已关闭"
            }
        }
        runCatching { tile.updateTile() }.onFailure { android.util.Log.w("hAshare","Tile unavailable",it) }
    }
}

// Only used when Android denies the direct background start. Never attach Flutter UI.
class TileStartActivity : Activity() {
    private var attempted = false

    override fun onPostResume() {
        super.onPostResume()
        if (attempted) return
        attempted = true
        if (!ShareForegroundService.requestStart(this)) {
            Toast.makeText(this, "无法启动互传，请检查后台运行权限", Toast.LENGTH_LONG).show()
        }
        finish()
    }
}
