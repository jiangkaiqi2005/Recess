package io.github.jiangkaiqi2005.recess

// Android 桌面小组件（App Widget）。读取应用共享的
// SharedPreferences 中由 Flutter 侧写入的课次数据，按当前本地时间挑选
// 今天还没结束的课次；今天没有剩余课次时改为显示一条带日期胶囊的
// 下一节课，两种空状态分别提示加载课表与学期结束。每次渲染后用不精确
// 闹钟安排下一次上课、下课或零点的刷新。
//
// 注意：此文件位于 native_templates/android/...，请复制到
// android/app/src/main/java/io/github/jiangkaiqi2005/recess/CourseWidgetProvider.kt
// （package 与真实 applicationId 一致，见 WIDGET_SETUP.md）。

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import java.time.LocalDateTime

open class CourseWidgetProvider : AppWidgetProvider() {

    protected open val layoutId = R.layout.course_widget

    /** 卡片宽高比，与布局里透明垫片的比例一致。 */
    protected open val ratioWidth = 1
    protected open val ratioHeight = 1

    companion object {
        private fun providers() = listOf(
            CourseWidgetProvider(),
            CourseWidget3x2Provider(),
            CourseWidget2x3Provider(),
            CourseWidget4x2Provider(),
            CourseWidget4x4Provider()
        )

        /** App 写入与闹钟到点共用同一条刷新路径。仅在桌面有实例时解析一次。 */
        internal fun refreshAll(context: Context): Boolean {
            val appWidgetManager = AppWidgetManager.getInstance(context)
            var sharedSelection: WidgetSelection? = null
            var success = true
            for (provider in providers()) {
                try {
                    val appWidgetIds = appWidgetManager.getAppWidgetIds(
                        ComponentName(context, provider.javaClass)
                    )
                    if (appWidgetIds.isEmpty()) continue
                    val selection = sharedSelection ?: provider.loadSelection(context).also {
                        sharedSelection = it
                    }
                    provider.updateWidgetsWithSelection(
                        context,
                        appWidgetManager,
                        appWidgetIds,
                        selection
                    )
                } catch (_: RuntimeException) {
                    // 单个尺寸刷新失败时继续更新其余尺寸，并允许下次同步重试。
                    success = false
                }
            }
            sharedSelection?.let { WidgetRefreshScheduler.schedule(context, it.nextRefresh) }
            return success
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == WidgetRefreshScheduler.ACTION_REFRESH) {
            refreshAll(context)
            return
        }
        super.onReceive(context, intent)
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        if (appWidgetIds.isEmpty()) return
        val selection = loadSelection(context)
        updateWidgetsWithSelection(context, appWidgetManager, appWidgetIds, selection)
        // 每次渲染后安排下一次上下课/零点刷新；上面已显式通知数据变化，
        // 闹钟触发时 onReceive 会重新渲染并再次安排，不会越积越多。
        WidgetRefreshScheduler.schedule(context, selection.nextRefresh)
    }

    /** 桌面分配的尺寸变化（换网格、旋转等）后按新尺寸重算卡片。 */
    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle
    ) {
        updateWidgetsWithSelection(
            context,
            appWidgetManager,
            intArrayOf(appWidgetId),
            loadSelection(context)
        )
    }

    /**
     * 把卡片显式设成桌面分配区域里最大的 [ratioWidth] : [ratioHeight] 矩形。
     *
     * 布局里的透明垫片靠 ImageView.adjustViewBounds 缩出比例，但 HyperOS 4 桌面
     * 会让卡片撑满整块区域，垫片失效。小组件不能用自定义 View（启动器进程加载
     * 不到 App 的类），所以在这里按桌面上报的竖屏尺寸算好卡片宽高，用
     * setViewLayoutWidth/Height 设定；该方法需要 API 31，更早的系统和尺寸未知时
     * 仍由垫片兜底。
     */
    private fun applyCardSize(views: RemoteViews, options: Bundle) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        // 竖屏下宽取 MIN_WIDTH、高取 MAX_HEIGHT（AppWidgetManager 的约定），单位 dp。
        val availableWidth = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH)
        val availableHeight = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT)
        if (availableWidth <= 0 || availableHeight <= 0) return
        val (cardWidth, cardHeight) = WidgetRatio.fit(
            availableWidth,
            availableHeight,
            ratioWidth,
            ratioHeight
        )
        views.setViewLayoutWidth(
            android.R.id.background,
            cardWidth.toFloat(),
            TypedValue.COMPLEX_UNIT_DIP
        )
        views.setViewLayoutHeight(
            android.R.id.background,
            cardHeight.toFloat(),
            TypedValue.COMPLEX_UNIT_DIP
        )
    }

    private fun loadSelection(context: Context): WidgetSelection {
        val data = WidgetData.load(context)
        return WidgetSelector.select(
            now = LocalDateTime.now(),
            occurrences = data.occurrences,
            days = data.days,
            loaded = data.loaded
        )
    }

    private fun updateWidgetsWithSelection(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        selection: WidgetSelection
    ) {
        val launchIntent = launchAppIntent(context)
        for (appWidgetId in appWidgetIds) {
            updateAppWidget(context, appWidgetManager, appWidgetId, selection, launchIntent)
        }
        // 仅今日列表可见时才通知 RemoteViewsService 刷新，避免无课/下一节态下重复解析整学期 JSON。
        if (selection.mode == WidgetDisplayMode.TODAY) {
            appWidgetManager.notifyAppWidgetViewDataChanged(appWidgetIds, R.id.widget_list)
        }
    }

    private fun updateAppWidget(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        selection: WidgetSelection,
        launchIntent: PendingIntent
    ) {
        val views = RemoteViews(context.packageName, layoutId)
        applyCardSize(views, appWidgetManager.getAppWidgetOptions(appWidgetId))
        views.setTextViewText(R.id.widget_title, selection.title)
        views.setRemoteAdapter(
            appWidgetId,
            R.id.widget_list,
            Intent(context, CourseWidgetService::class.java)
        )
        // 条目本身只带 fill-in Intent，点击模板负责拉起 App 的课表页。
        // 模板是不可变 PendingIntent，系统会忽略 fill-in Intent 的附加数据，
        // 但条目点击依然会执行模板；这一票不需要深链，所以不改用 FLAG_MUTABLE。
        views.setPendingIntentTemplate(R.id.widget_list, launchIntent)
        // 根布局、兜底条目与空状态点击都拉起 App 的课表页。
        views.setOnClickPendingIntent(android.R.id.background, launchIntent)
        views.setOnClickPendingIntent(R.id.widget_item_root, launchIntent)
        views.setOnClickPendingIntent(R.id.widget_empty, launchIntent)

        when (selection.mode) {
            WidgetDisplayMode.TODAY -> {
                views.setViewVisibility(R.id.widget_list, View.VISIBLE)
                views.setViewVisibility(R.id.widget_fallback, View.GONE)
                views.setViewVisibility(R.id.widget_empty, View.GONE)
            }

            WidgetDisplayMode.NEXT -> {
                views.setViewVisibility(R.id.widget_list, View.GONE)
                views.setViewVisibility(R.id.widget_fallback, View.VISIBLE)
                views.setViewVisibility(R.id.widget_empty, View.GONE)
                renderNextOccurrence(context, views, selection)
            }

            WidgetDisplayMode.SEMESTER_ENDED,
            WidgetDisplayMode.NOT_LOADED -> {
                views.setViewVisibility(R.id.widget_list, View.GONE)
                views.setViewVisibility(R.id.widget_fallback, View.GONE)
                views.setViewVisibility(R.id.widget_empty, View.VISIBLE)
                views.setTextViewText(
                    R.id.widget_empty,
                    if (selection.mode == WidgetDisplayMode.SEMESTER_ENDED) {
                        "本学期课程已结束"
                    } else {
                        "打开 Recess 加载课表"
                    }
                )
            }
        }

        appWidgetManager.updateAppWidget(appWidgetId, views)
    }

    /** 兜底条目与列表条目同构：色条 + 课程名 / 时间段 / 地点，不能滚动。 */
    private fun renderNextOccurrence(
        context: Context,
        views: RemoteViews,
        selection: WidgetSelection
    ) {
        val occurrence = selection.occurrences.first()
        views.setTextViewText(R.id.widget_capsule, selection.capsule.orEmpty())
        views.setTextViewText(R.id.widget_item_name, occurrence.name)
        views.setTextViewText(R.id.widget_item_time, WidgetText.timeLine(occurrence))
        views.setTextViewText(R.id.widget_item_location, occurrence.location)
        views.setInt(
            R.id.widget_item_bar,
            "setBackgroundColor",
            widgetBarColor(context, occurrence)
        )
    }

    /** 点击小组件任意位置打开 App 的课表页（普通启动，不使用深链）。 */
    private fun launchAppIntent(context: Context): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(
            context,
            0,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }
}
