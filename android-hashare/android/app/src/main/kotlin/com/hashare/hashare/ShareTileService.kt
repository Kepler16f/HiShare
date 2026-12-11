package com.hashare.hashare

import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.widget.Toast

class ShareTileService : TileService() {

    companion object {
        fun requestSync(context: Context) {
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
        syncTileUi()
    }

    override fun onClick() {
        super.onClick()
        if (ShareForegroundService.isServiceRequested) {
            ShareForegroundService.requestStop(this)
        } else if (!ShareForegroundService.requestStart(this)) {
            Toast.makeText(this, "无法启动 hAshare 互传服务", Toast.LENGTH_SHORT).show()
        }
        syncTileUi()
    }

    private fun syncTileUi() {
        val tile = qsTile ?: return
        val active = ShareForegroundService.isServiceRunning
        tile.label = "hAshare"
        tile.state = if (active) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tile.subtitle = when {
                active -> "已开启"
                ShareForegroundService.isServiceRequested -> "正在启动"
                else -> "已关闭"
            }
        }
        tile.updateTile()
    }
}
