package com.hashare.hashare

import android.app.Activity
import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
import android.provider.MediaStore
import androidx.core.content.FileProvider
import com.google.zxing.BinaryBitmap
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import io.flutter.plugin.common.MethodChannel
import java.io.File

// The system camera grants a single capture, without persistent camera permission.
internal class PairScanner(private val activity: Activity) {
    private var pending: MethodChannel.Result? = null
    private var capture: File? = null
    private val code = 9128

    fun start(gallery: Boolean, result: MethodChannel.Result) {
        if (pending != null) return result.error("BUSY", "请先完成当前扫码", null)
        pending = result
        try {
            val intent = if (gallery) {
                Intent(Intent.ACTION_OPEN_DOCUMENT).setType("image/*").addCategory(Intent.CATEGORY_OPENABLE)
            } else {
                val file = File.createTempFile("pair_", ".jpg", activity.cacheDir)
                capture = file
                val uri = FileProvider.getUriForFile(activity, activity.packageName + ".fileprovider", file)
                Intent(MediaStore.ACTION_IMAGE_CAPTURE).putExtra(MediaStore.EXTRA_OUTPUT, uri)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            }
            activity.startActivityForResult(intent, code)
        } catch (_: Exception) {
            pending = null
            capture?.delete()
            capture = null
            result.error("CAMERA", "无法启动相机，请从相册选择二维码", null)
        }
    }

    fun consume(request: Int, status: Int, data: Intent?): Boolean {
        if (request != code) return false
        val uri = capture?.let { Uri.fromFile(it) } ?: data?.data
        if (status != Activity.RESULT_OK || uri == null) {
            close()
        } else {
            Thread {
                val text = runCatching { decode(uri) }.getOrNull()
                activity.runOnUiThread {
                    val result = pending
                    pending = null
                    close()
                    if (text == null) result?.error("QR", "未识别到二维码，请靠近后重拍", null)
                    else result?.success(text)
                }
            }.start()
        }
        return true
    }

    private fun decode(uri: Uri): String {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        fun read() = activity.contentResolver.openInputStream(uri)?.use {
            BitmapFactory.decodeStream(it, null, options)
        }
        read()
        require(options.outWidth > 0 && options.outHeight > 0)
        options.inJustDecodeBounds = false
        while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize.coerceAtLeast(1) > 2048)
            options.inSampleSize = options.inSampleSize.coerceAtLeast(1) * 2
        val bitmap = requireNotNull(read())
        val w = bitmap.width
        val h = bitmap.height
        val pixels = IntArray(w*h)
        bitmap.getPixels(pixels,0,w,0,0,w,h)
        bitmap.recycle()
        return QRCodeReader().decode(BinaryBitmap(HybridBinarizer(RGBLuminanceSource(w,h,pixels)))).text
    }

    fun close() {
        capture?.delete()
        capture = null
        pending?.success(null)
        pending = null
    }
}
