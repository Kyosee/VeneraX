package io.github.kyosee.venera

import android.appwidget.AppWidgetManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.drawable.BitmapDrawable
import android.os.Bundle
import android.view.View
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.RemoteViews
import io.flutter.plugin.common.BinaryMessenger
import java.io.File
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.ArgumentCaptor
import org.mockito.ArgumentMatchers.anyInt
import org.mockito.Mockito.*
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class ReadingWidgetsTest {
    private val context: Context get() = RuntimeEnvironment.getApplication()
    private val snapshot = ReadingWidgetSnapshot(
        "Latest check", "No updates", (1..6).map {
            ReadingWidgetItem("book$it", 1, "Sample book $it", "Chapter 2", "", badge = "New")
        }, ReadingKind.UPDATES, "Last checked today",
    )

    @Before
    fun setUp() {
        context.getSharedPreferences("reading_widgets", Context.MODE_PRIVATE)
            .edit().clear().putBoolean("locked", false).commit()
        File(context.filesDir, "appdata.json").writeText("{\"settings\":{\"authorizationRequired\":false}}")
    }

    private fun render(
        height: Int, covers: Boolean = false, data: ReadingWidgetSnapshot = snapshot, width: Int = 320,
    ): View {
        val manager = mock(AppWidgetManager::class.java)
        val options = Bundle().apply {
            putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, width)
            putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, height)
        }
        `when`(manager.getAppWidgetOptions(anyInt())).thenReturn(options)
        ReadingWidgets.render(context, manager, 1, covers, data)
        val captor = ArgumentCaptor.forClass(RemoteViews::class.java)
        verify(manager).updateAppWidget(eq(1), captor.capture())
        val view = captor.value.apply(context, null)
        val density = context.resources.displayMetrics.density
        fun spec(dp: Int) = View.MeasureSpec.makeMeasureSpec((dp * density).toInt(), View.MeasureSpec.EXACTLY)
        view.measure(spec(width), spec(height))
        view.layout(0, 0, view.measuredWidth, view.measuredHeight)
        return view
    }

    @Test
    fun listUsesAvailableHeightAndResizesWithoutClippingRows() {
        for ((height, count) in listOf(180 to 1, 300 to 3, 440 to 5)) {
            val view = render(height)
            val items = view.findViewById<LinearLayout>(R.id.reading_widget_items)
            assertEquals(count, items.childCount)
            assertTrue("Rows fit within the card", items.bottom <= view.height - view.paddingBottom)
        }
    }

    @Test
    fun wideCoverCardShowsThreeBooks() {
        assertEquals(3, render(300, covers = true).findViewById<LinearLayout>(R.id.reading_widget_items).childCount)
    }

    @Test
    @Config(sdk = [28, 31])
    fun portraitCoversKeepTheirSizeWhenBooksAreMissing() {
        val file = File(context.cacheDir, "portrait.png")
        val bitmap = Bitmap.createBitmap(144, 200, Bitmap.Config.ARGB_8888)
        file.outputStream().use { assertTrue(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }
        bitmap.recycle()
        for ((width, height) in listOf(160 to 160, 240 to 300, 320 to 180, 360 to 320)) {
            for (path in listOf(file.path, "")) {
                var firstSize: Pair<Int, Int>? = null
                for (count in 1..3) {
                    val books = snapshot.items.take(count).mapIndexed { i, book ->
                        book.copy(coverPath = path, badge = if (i == 0) "" else "New chapters", pageProgress = 50)
                    }
                    val view = render(height, true, snapshot.copy(items = books), width)
                    val items = view.findViewById<LinearLayout>(R.id.reading_widget_items)
                    assertEquals(minOf(count, if (width >= 300) 3 else 2), items.childCount)
                    assertTrue(items.bottom <= view.height - view.paddingBottom)
                    for (i in 0 until items.childCount) {
                        val item = items.getChildAt(i)
                        val image = item.findViewById<ImageView>(R.id.reading_widget_image)
                        val size = image.width to image.height
                        val frame = item.findViewById<View>(R.id.reading_widget_cover_frame)
                        if (path.isNotEmpty()) assertTrue(image.drawable is BitmapDrawable)
                        assertEquals(item.width / 2.0, frame.left + image.left + image.width / 2.0, 1.0)
                        assertTrue("Card ${width}x$height with $count books: $size", image.width in 1 until image.height)
                        assertTrue(image.width <= item.width)
                        assertEquals(ImageView.ScaleType.FIT_CENTER, image.scaleType)
                        if (firstSize == null) firstSize = size
                        assertEquals(firstSize, size)
                    }
                }
            }
        }
    }

    @Test
    fun missingSettingsAndLockedSnapshotsNeverShowBooks() {
        assertEquals(0, render(300, data = snapshot.copy(locked = true))
            .findViewById<LinearLayout>(R.id.reading_widget_items).childCount)
        File(context.filesDir, "appdata.json").delete()
        assertEquals(0, render(300).findViewById<LinearLayout>(R.id.reading_widget_items).childCount)
    }

    @Test
    fun privacyChangeDuringDeliveryClearsTheInFlightContent() {
        val manager = mock(AppWidgetManager::class.java)
        `when`(manager.getAppWidgetOptions(anyInt())).thenReturn(Bundle())
        val delivered = mutableListOf<RemoteViews>()
        doAnswer { invocation ->
            delivered.add(invocation.getArgument(1))
            context.getSharedPreferences("reading_widgets", Context.MODE_PRIVATE)
                .edit().putBoolean("locked", true).commit()
            null
        }.`when`(manager).updateAppWidget(eq(1), any(RemoteViews::class.java))
        ReadingWidgets.render(context, manager, 1, false, snapshot)
        assertEquals(2, delivered.size)
        assertEquals(0, delivered.last().apply(context, null)
            .findViewById<LinearLayout>(R.id.reading_widget_items).childCount)
    }

    @Test
    fun publicationUsesFlutterBackgroundTaskQueue() {
        val messenger = mock(BinaryMessenger::class.java)
        val queue = mock(BinaryMessenger.TaskQueue::class.java)
        `when`(messenger.makeBackgroundTaskQueue()).thenReturn(queue)
        ReadingWidgets.register(context, messenger)
        verify(messenger).setMessageHandler(eq("venera/reading_widget"), any(), eq(queue))
    }
}
