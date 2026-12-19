package com.hashare.hashare

import android.content.Context
import android.content.res.Configuration
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.ClipDrawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.LayerDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.text.TextUtils
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.animation.DecelerateInterpolator
import android.widget.Button
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.TextView
import androidx.core.view.doOnLayout
import kotlin.math.roundToInt

internal data class ReceivePanelState(
    val id: Long,
    val phase: String,
    val title: String,
    val subtitle: String,
    val info: String,
    val size: String,
    val progress: Int?,
    val deadline: Long?,
    val folderUri: String?
)

internal class ReceiveConfirmationOverlay(
    private val context: Context,
    private val onDecision: (Long, Boolean) -> Unit,
    private val onOpenFolder: (Long) -> Unit,
    private val onClose: (Long) -> Unit
) {
    private val windowManager = context.getSystemService(WindowManager::class.java)
    private val handler = Handler(Looper.getMainLooper())
    private var visible: Panel? = null

    private data class Panel(
        var state: ReceivePanelState,
        val root: FrameLayout,
        var content: Content
    )

    private data class Content(
        val view: ScrollView,
        val card: LinearLayout,
        val subtitle: TextView,
        val size: TextView,
        val progress: ProgressBar
    )

    fun show(state: ReceivePanelState) {
        if (!Settings.canDrawOverlays(context) ||
            (state.deadline?.let { it <= SystemClock.elapsedRealtime() } == true)
        ) {
            dismiss()
            return
        }
        val current = visible
        if (current?.state?.id == state.id) {
            val previous = current.state
            current.state = state
            if (previous.phase != state.phase) {
                current.content.card.animate().cancel()
                current.root.removeAllViews()
                current.content = createContent(state)
                current.root.addView(current.content.view, FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
            }
            refresh(current)
            return
        }
        dismiss()
        val content = createContent(state)
        val root = FrameLayout(context)
        root.addView(content.view, FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
        val panel = Panel(state, root, content)
        val params = WindowManager.LayoutParams(
            minOf(context.resources.displayMetrics.widthPixels - dp(28), dp(540)),
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
            y = dp(14)
            setTitle("HiShare · 接收确认")
        }
        try {
            windowManager.addView(panel.root, params)
        } catch (error: RuntimeException) {
            Log.w("HiShare", "Cannot open background receive confirmation", error)
            return
        }
        visible = panel
        panel.root.doOnLayout { root ->
            if (visible === panel) {
                panel.content.card.translationY = root.height.toFloat()
                panel.content.card.animate()
                    .translationY(0f)
                    .setInterpolator(DecelerateInterpolator())
                    .setDuration(280L)
                    .start()
            }
        }
        refresh(panel)
    }

    fun dismiss() {
        handler.removeCallbacks(updateTimer)
        val panel = visible ?: return
        visible = null
        panel.content.card.animate().cancel()
        try {
            windowManager.removeViewImmediate(panel.root)
        } catch (_: IllegalArgumentException) {
            // Android may already have removed the view after permission was revoked.
        }
    }

    private val updateTimer = Runnable { visible?.let(::refresh) }

    private fun refresh(panel: Panel) {
        handler.removeCallbacks(updateTimer)
        val state = panel.state
        val content = panel.content
        val remaining = state.deadline?.minus(SystemClock.elapsedRealtime())
        if (!Settings.canDrawOverlays(context) || (remaining != null && remaining <= 0)) {
            dismiss()
            return
        }
        if (remaining != null) {
            val seconds = (remaining + 999) / 1000
            val countdown = "剩余 ${seconds} 秒自动拒绝"
            content.subtitle.text = listOf(state.subtitle, countdown).filter { it.isNotEmpty() }.joinToString(" · ")
            content.progress.progress = (remaining * 1000 / CONFIRMATION_DURATION_MS).toInt().coerceIn(0, 1000)
            handler.postDelayed(updateTimer, minOf(remaining, 250L))
        } else {
            content.size.text = state.size
            if (state.progress != null) content.progress.progress = state.progress
        }
    }

    private fun createContent(state: ReceivePanelState): Content {
        val theme = context.getSharedPreferences(SharePlatform.PREFS_NAME, Context.MODE_PRIVATE)
            .getString(SharePlatform.KEY_THEME_MODE, "system")
        val night = when (theme) {
            "dark" -> true
            "light" -> false
            else -> context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK ==
                Configuration.UI_MODE_NIGHT_YES
        }
        val cardColor = if (night) 0xF0292C38.toInt() else 0xF0F0F1F6.toInt()
        val innerColor = if (night) 0xFF3A3E50.toInt() else 0xFFE3E4EB.toInt()
        val borderColor = if (night) 0xFF464B5D.toInt() else 0xFFD4D6E0.toInt()
        val textColor = if (night) 0xFFF5F5FA.toInt() else 0xFF15171C.toInt()
        val secondary = if (night) 0xFFB4B8C8.toInt() else 0xFF555D71.toInt()
        val accent = if (night) 0xFFAAB6FF.toInt() else 0xFF354EE8.toInt()
        val primary = 0xFF3B55EF.toInt()

        val card = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20), dp(19), dp(20), dp(19))
            background = rounded(cardColor, 27, borderColor)
        }
        val scroll = ScrollView(context).apply {
            overScrollMode = View.OVER_SCROLL_IF_CONTENT_SCROLLS
            addView(card, FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
        }

        val header = LinearLayout(context).apply { gravity = Gravity.CENTER_VERTICAL }
        val icon = ImageView(context).apply {
            setImageResource(android.R.drawable.stat_sys_download)
            setColorFilter(if (night) 0xFFCAD2FF.toInt() else 0xFF384274.toInt())
            background = rounded(if (night) 0xFF414B75.toInt() else 0xFFDCDEF9.toInt(), 15)
            val padding = dp(11)
            setPadding(padding, padding, padding, padding)
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        header.addView(icon, LinearLayout.LayoutParams(dp(47), dp(47)).apply { marginEnd = dp(13) })
        val headerText = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }
        val title = label(state.title, 18f, textColor, bold = true).apply {
            maxLines = 3
            ellipsize = TextUtils.TruncateAt.END
            if (android.os.Build.VERSION.SDK_INT >= 28) isAccessibilityHeading = true
        }
        val subtitle = label(state.subtitle, 12f, secondary)
        headerText.addView(title)
        if (state.subtitle.isNotEmpty() || state.phase == "confirm") {
            headerText.addView(subtitle, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply {
                topMargin = dp(3)
            })
        }
        header.addView(headerText, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
        card.addView(header, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))

        val info = LinearLayout(context).apply {
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(48)
            setPadding(dp(13), dp(8), dp(13), dp(8))
            background = rounded(innerColor, 16)
        }
        info.addView(label(state.info, 14f, textColor, bold = true), LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
        val size = label(state.size, 14f, accent, bold = true)
        if (state.size.isNotEmpty()) {
            info.addView(size, LinearLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT).apply { marginStart = dp(10) })
        }
        card.addView(info, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = dp(16) })

        val track = LayerDrawable(arrayOf(
            rounded(innerColor, 4),
            ClipDrawable(rounded(primary, 4), Gravity.START, ClipDrawable.HORIZONTAL)
        )).apply {
            setId(0, android.R.id.background)
            setId(1, android.R.id.progress)
        }
        val progress = ProgressBar(context, null, android.R.attr.progressBarStyleHorizontal).apply {
            isIndeterminate = state.phase != "confirm" && state.progress == null
            max = 1000
            progressDrawable = track
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        if (state.phase != "finished") {
            card.addView(progress, LinearLayout.LayoutParams(MATCH_PARENT, dp(5)).apply { topMargin = dp(11) })
        }

        val actions = LinearLayout(context)
        fun addAction(button: Button) {
            if (actions.childCount > 0) {
                (actions.getChildAt(0).layoutParams as LinearLayout.LayoutParams).marginEnd = dp(11)
            }
            actions.addView(button, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
        }
        if (state.phase == "confirm") {
            addAction(action("拒绝", Color.TRANSPARENT, accent, borderColor) { onDecision(state.id, false) })
            addAction(action("接收", primary, Color.WHITE) { onDecision(state.id, true) })
        } else if (state.phase == "finished") {
            addAction(action("关闭", Color.TRANSPARENT, accent, borderColor) { onClose(state.id) })
            if (state.folderUri != null) {
                addAction(action("打开保存位置", primary, Color.WHITE) { onOpenFolder(state.id) })
            }
        }
        if (actions.childCount > 0) {
            card.addView(actions, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = dp(17) })
        }
        return Content(scroll, card, subtitle, size, progress)
    }

    private fun action(text: String, color: Int, ink: Int, border: Int? = null, onClick: () -> Unit): Button =
        Button(context).apply {
            this.text = text
            isAllCaps = false
            setTextColor(ink)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            minimumHeight = dp(49)
            setPadding(dp(9), dp(8), dp(9), dp(8))
            stateListAnimator = null
            backgroundTintList = null
            background = RippleDrawable(
                ColorStateList.valueOf(0x20384A94),
                rounded(color, 16, border),
                rounded(Color.WHITE, 16)
            )
            setOnClickListener { onClick() }
        }

    private fun label(text: String, size: Float, color: Int, bold: Boolean = false): TextView =
        TextView(context).apply {
            this.text = text
            setTextSize(TypedValue.COMPLEX_UNIT_SP, size)
            setTextColor(color)
            if (bold) setTypeface(typeface, Typeface.BOLD)
        }

    private fun rounded(color: Int, radius: Int, border: Int? = null): GradientDrawable =
        GradientDrawable().apply {
            setColor(color)
            cornerRadius = dp(radius).toFloat()
            if (border != null) setStroke(dp(1), border)
        }

    private fun dp(value: Int): Int = (value * context.resources.displayMetrics.density).roundToInt()

    private companion object {
        const val CONFIRMATION_DURATION_MS = 30_000L
        const val MATCH_PARENT = WindowManager.LayoutParams.MATCH_PARENT
        const val WRAP_CONTENT = WindowManager.LayoutParams.WRAP_CONTENT
    }
}

