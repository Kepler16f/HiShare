package com.hashare.hashare

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.DocumentsContract
import android.widget.Toast
import java.io.File

internal object ReceiveLocation {
    fun picker(folder: Uri) = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
        addCategory(Intent.CATEGORY_OPENABLE)
        type = "*/*"
        putExtra(DocumentsContract.EXTRA_INITIAL_URI, folder)
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }

    // VIEW_DOWNLOADS often belongs to a separate downloads UI. If Android has
    // no files app category, ask the default document picker about the folder.
    private fun defaultManager(pm: PackageManager, folder: Uri): String? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val files = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_APP_FILES)
            files.resolveActivity(pm)?.let { return it.packageName }
        }
        return picker(folder).resolveActivity(pm)?.packageName
    }

    private fun directory(folder: Uri, mime: String, manager: String?) =
        Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(folder, mime)
            setPackage(manager)
            putExtra(DocumentsContract.EXTRA_INITIAL_URI, folder)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (DocumentsContract.isTreeUri(folder)) addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }

    // Only the primary external-storage provider has a known mapping here.
    // Never pass an opaque cloud/SD card document ID as a local path.
    @Suppress("DEPRECATION")
    private fun primaryDirectory(folder: Uri): String? {
        if (folder.scheme != "content" || folder.authority != "com.android.externalstorage.documents") return null
        val id = runCatching { DocumentsContract.getDocumentId(folder) }.getOrNull() ?: return null
        if (!id.startsWith("primary:")) return null
        val relative = id.removePrefix("primary:")
        if (relative.startsWith('/') || relative.split('/').any { it == ".." || it == "." }) return null
        return File(Environment.getExternalStorageDirectory(), relative).absolutePath
    }

    fun open(context: Context, folder: Uri): Boolean {
        val pm = context.packageManager
        val manager = defaultManager(pm, folder)
        // Some default pickers have a separate directory browser rather than
        // an ACTION_VIEW filter. Only send the path to the resolved app.
        if (manager != null) {
            val path = primaryDirectory(folder)
            if (path != null) {
                for (action in listOf("oplus.intent.action.filemanager.BROWSER_FILE", "oppo.filemanager.intent.action.BROWSER_FILE")) {
                    val request = Intent(action).setPackage(manager)
                        .putExtra("CurrentDir", path)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    if (request.resolveActivity(pm) != null && launch(context, request)) return true
                }
            }
        }
        val types = listOf(DocumentsContract.Document.MIME_TYPE_DIR, "resource/folder", "inode/directory")
        for (type in types) {
            val request = directory(folder, type, manager)
            if (request.resolveActivity(pm) != null && launch(context, request)) return true
        }
        // Package visibility can hide a picker that Android can still start.
        if (launch(context, picker(folder))) return true
        return manager != null && launch(context, directory(folder, types.first(), null))
    }

    private fun launch(context: Context, request: Intent): Boolean = try {
        context.startActivity(request)
        true
    } catch (_: android.content.ActivityNotFoundException) {
        false
    } catch (_: SecurityException) {
        false
    }
}

// Resolve on tap, using the folder captured at export time. No Flutter engine
// or main window is needed when the user taps a notification after app exit.
class ReceiveLocationActivity : Activity() {
    companion object {
        fun intentFor(context: Context, folder: Uri) =
            Intent(context, ReceiveLocationActivity::class.java).setData(folder)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        try {
            val folder = intent.data
            if (folder == null || !ReceiveLocation.open(this, folder)) {
                Toast.makeText(this, "无法打开保存位置", Toast.LENGTH_LONG).show()
            }
        } finally {
            finish()
        }
    }
}
