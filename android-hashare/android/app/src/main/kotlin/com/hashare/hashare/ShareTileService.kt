package com.hashare.hashare

import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.widget.Toast

class ShareTileService : TileService() {

    companion object {
        @Volatile
        private var listeningTile: ShareTileService? = null
        private val mainHandler = Handler(Looper.getMainLooper())

        fun requestSync(context: Context) {
            mainHandler.post { listeningTile?.syncTileUi() }
            try {
                requestListeningState(
                    context.applicationContext,
                    ComponentName(context.applicationContext, ShareTileService::class.java)
                )
            } catch (_: Throwable) {
            }
        }
    }

    override fun onTileAdded() {
        super.onTileAdded()
        syncTileUi()
    }

    override fun onStartListening() {
        super.onStartListening()
        listeningTile = this
        syncTileUi()
    }

    override fun onStopListening() {
        if (listeningTile === this) listeningTile = null
        super.onStopListening()
    }

    override fun onClick() {
        super.onClick()
        if (ShareForegroundService.isServiceRequested) {
            ShareForegroundService.requestStop(this)
        } else if (!ShareForegroundService.requestStart(this)) {
            Toast.makeText(this, "无法启动 HiShare 互传服务", Toast.LENGTH_SHORT).show()
        }
        syncTileUi()
    }

    private fun syncTileUi() {
        val tile = qsTile ?: return
        val running = ShareForegroundService.isServiceRunning
        val requested = ShareForegroundService.isServiceRequested
        val active = running || requested
        tile.label = getString(R.string.app_name)
        tile.state = if (active) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tile.subtitle = when {
                running -> "已开启"
                requested -> "正在启动"
                else -> "已关闭"
            }
        }
        tile.updateTile()
    }
}
