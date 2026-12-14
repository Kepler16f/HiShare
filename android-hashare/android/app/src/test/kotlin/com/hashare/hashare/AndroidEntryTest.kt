package com.hashare.hashare

import android.app.Application
import android.app.NotificationManager
import android.content.pm.ActivityInfo
import android.content.pm.ApplicationInfo
import android.content.pm.ResolveInfo
import android.content.ContextWrapper
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@org.robolectric.annotation.ConscryptMode(org.robolectric.annotation.ConscryptMode.Mode.OFF)
@Config(sdk = [34], application = Application::class, manifest = Config.NONE)
class AndroidEntryTest {
    private val app = RuntimeEnvironment.getApplication()

    @Test fun rejectedStartRetriesWithoutMainActivity() {
        val restricted = object : ContextWrapper(app) {
            override fun startForegroundService(service: Intent) =
                throw IllegalStateException("background start denied")
        }
        assertFalse(ShareForegroundService.requestStart(restricted, fromTile = true))
        assertFalse(ShareForegroundService.isServiceRequested)

        val activity = Robolectric.buildActivity(TileStartActivity::class.java).setup().get()
        assertTrue(activity.isFinishing)
        assertNull(shadowOf(app).nextStartedActivity)
        assertEquals(ShareForegroundService::class.java.name,
            shadowOf(app).nextStartedService.component?.className)
        assertTrue(ShareForegroundService.isServiceRequested)
        ShareForegroundService.requestStop(app)
    }

    private val downloads = Uri.parse("content://com.android.externalstorage.documents/document/primary%3ADownload%2FhAshare")

    @Suppress("DEPRECATION")
    private fun register(request: Intent, pkg: String) {
        val browser = ResolveInfo().apply {
            isDefault = true
            activityInfo = ActivityInfo().apply {
                exported = true
                name = "$pkg.Browse"
                packageName = pkg
                applicationInfo = ApplicationInfo().apply { packageName = pkg }
            }
        }
        shadowOf(app.packageManager).addResolveInfoForIntent(request, browser)
    }

    private fun defaultFiles(pkg: String) =
        register(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_APP_FILES), pkg)

    private fun directory(folder: Uri, pkg: String? = null) = Intent(Intent.ACTION_VIEW)
        .setDataAndType(folder, DocumentsContract.Document.MIME_TYPE_DIR).setPackage(pkg)

    private fun notification(folder: Uri = downloads): android.app.Notification {
        SharePlatform(app).postTransferNotification("Received", "file", false, "", 123, receiveFolder = folder)
        return shadowOf(app.getSystemService(NotificationManager::class.java)).getNotification(123)
    }

    private fun tapLocation(notification: android.app.Notification): Intent {
        val action = notification.actions.single()
        assertEquals("打开保存位置", action.title.toString())
        assertNotEquals(notification.contentIntent, action.actionIntent)
        val request = shadowOf(action.actionIntent).savedIntent
        assertEquals(ReceiveLocationActivity::class.java.name, request.component?.className)
        val activity = Robolectric.buildActivity(ReceiveLocationActivity::class.java, request).create().get()
        assertTrue(activity.isFinishing)
        return shadowOf(app).nextStartedActivity
    }

    private fun assertPicker(intent: Intent, folder: Uri = downloads) {
        assertEquals(Intent.ACTION_OPEN_DOCUMENT, intent.action)
        assertTrue(intent.hasCategory(Intent.CATEGORY_OPENABLE))
        assertEquals("*/*", intent.type)
        assertEquals(folder, androidx.core.content.IntentCompat.getParcelableExtra(
            intent, DocumentsContract.EXTRA_INITIAL_URI, Uri::class.java))
        assertNull(intent.component)
        assertNull(intent.`package`)
    }

    @Test fun downloadsViewerIsNotTheDefaultFileManagerWithoutDirectorySupport() {
        // OPD2511, Android 16: no APP_FILES registration. Both generic download
        // and directory handlers are DocumentsUI. Only the picker is ColorOS.
        val viewer = "com.android.documentsui"
        register(Intent(android.app.DownloadManager.ACTION_VIEW_DOWNLOADS), viewer)
        register(directory(downloads, viewer), viewer)
        register(directory(downloads), viewer)
        register(ReceiveLocation.picker(downloads), "com.coloros.filemanager")
        val result = notification()
        assertPicker(shadowOf(result.contentIntent).savedIntent)
        assertPicker(tapLocation(result))
    }

    @Test fun oppoUsesTheActualTreePathForTheBrowserAndKeepsThePickerForTheBody() {
        val folder = Uri.parse("content://com.android.externalstorage.documents/tree/primary%3ADownload/document/primary%3ADownload")
        val pkg = "com.coloros.filemanager"
        val action = "oplus.intent.action.filemanager.BROWSER_FILE"
        register(Intent(android.app.DownloadManager.ACTION_VIEW_DOWNLOADS), "com.android.documentsui")
        register(directory(folder), "com.android.documentsui")
        register(ReceiveLocation.picker(folder), pkg)
        register(Intent(action).setPackage(pkg), pkg)
        val result = notification(folder)
        assertPicker(shadowOf(result.contentIntent).savedIntent, folder)
        val request = tapLocation(result)
        assertEquals(pkg, request.`package`)
        assertEquals(action, request.action)
        assertEquals(java.io.File(android.os.Environment.getExternalStorageDirectory(), "Download").absolutePath,
            request.getStringExtra("CurrentDir"))
        assertTrue(ReceiveLocation.open(app, downloads))
        val path = shadowOf(app).nextStartedActivity.getStringExtra("CurrentDir")!!
        assertTrue(java.io.File(path).invariantSeparatorsPath.endsWith("/Download/hAshare"))
    }

    @Test fun onlyTheDefaultAppCanReceiveALocalPathAndOpaqueUrisStayUris() {
        val action = "oplus.intent.action.filemanager.BROWSER_FILE"
        val pkg = "example.default.files"
        defaultFiles(pkg)
        register(Intent(action), "other.app")
        assertTrue(ReceiveLocation.open(app, downloads))
        assertPicker(shadowOf(app).nextStartedActivity)
        register(Intent(action).setPackage(pkg), pkg)
        for (folder in listOf(
            Uri.parse("content://test/tree/abc/document/primary%3ADownload"),
            Uri.parse("content://com.android.externalstorage.documents/document/1234%3ADownload"),
            Uri.parse("content://com.android.externalstorage.documents/document/primary%3A..%2FDownload")
        )) {
            assertTrue(ReceiveLocation.open(app, folder))
            assertPicker(shadowOf(app).nextStartedActivity, folder)
        }
    }

    @Test fun bodyUsesPickerAndButtonUsesTheDefaultAtClickTime() {
        register(ReceiveLocation.picker(downloads), "other.picker")
        register(directory(downloads), "other.viewer")
        val result = notification()
        assertPicker(shadowOf(result.contentIntent).savedIntent)
        val pkg = "com.coloros.filemanager"
        defaultFiles(pkg)
        register(directory(downloads, pkg), pkg)
        val view = tapLocation(result)
        assertEquals(Intent.ACTION_VIEW, view.action)
        assertEquals(downloads, view.data)
        assertEquals(pkg, view.`package`)
        assertTrue(ReceiveLocation.open(app, downloads))
        assertTrue(view.filterEquals(shadowOf(app).nextStartedActivity))
    }

    @Test fun unrecognizedBrandWorksWithoutSavedPreferences() {
        val pkg = "example.newbrand.files"
        app.getSharedPreferences(SharePlatform.PREFS_NAME, 0).edit()
            .putString("receive_browser", "obsolete").apply()
        defaultFiles(pkg)
        register(directory(downloads, pkg), pkg)
        assertTrue(ReceiveLocation.open(app, downloads))
        assertEquals(pkg, shadowOf(app).nextStartedActivity.`package`)
    }

    @Test fun managerWithOnlyAHomePageFallsBackToActualFolder() {
        defaultFiles("vendor.files")
        register(directory(downloads), "other.viewer")
        register(ReceiveLocation.picker(downloads), "os.picker")
        assertPicker(tapLocation(notification()))
    }

    @Test fun noFilesCategoryUsesImplicitDirectoryViewAndGrantsReadOnly() {
        val custom = Uri.parse("content://test/tree/abc/document/abc")
        register(directory(custom), "vendor.files")
        val result = notification(custom)
        val view = tapLocation(result)
        assertEquals(custom, view.data)
        assertNull(view.`package`)
        assertTrue(view.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0)
        assertEquals(0, view.flags and Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
    }

    @Test fun failedDirectoryLaunchRetriesWithPicker() {
        register(directory(downloads), "vendor.files")
        val restricted = object : ContextWrapper(app) {
            override fun startActivity(intent: Intent) {
                if (intent.action == Intent.ACTION_VIEW) throw SecurityException("not supported")
                super.startActivity(intent)
            }
        }
        assertTrue(ReceiveLocation.open(restricted, downloads))
        assertPicker(shadowOf(app).nextStartedActivity)
    }

    @Test fun hiddenLocationButtonStillLetsTheBodyOpenThePicker() {
        register(ReceiveLocation.picker(downloads), "os.picker")
        app.getSharedPreferences(SharePlatform.PREFS_NAME, 0).edit()
            .putBoolean("show_receive_location", false).apply()
        val result = notification()
        assertPicker(shadowOf(result.contentIntent).savedIntent)
        assertTrue(result.actions.isNullOrEmpty())
    }

    @Config(sdk = [26])
    @Test fun olderAndroidUsesDirectoryHandlerFromDefaultDocumentApp() {
        register(ReceiveLocation.picker(downloads), "vendor.files")
        register(directory(downloads, "vendor.files"), "vendor.files")
        assertTrue(ReceiveLocation.open(app, downloads))
        assertEquals("vendor.files", shadowOf(app).nextStartedActivity.`package`)
        val custom = Uri.parse("content://test/tree/abc/document/abc")
        assertTrue(ReceiveLocation.open(app, custom))
        assertPicker(shadowOf(app).nextStartedActivity, custom)
    }
}
