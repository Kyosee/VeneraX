package io.github.kyosee.venera

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowActivityManager.ApplicationExitInfoBuilder

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [30])
class ProcessExitDetailsTest {
    private val context: Context get() = RuntimeEnvironment.getApplication()
    private val manager get() = shadowOf(context.getSystemService(ActivityManager::class.java))

    @Test
    @Config(sdk = [28])
    fun noSystemRecordOnOlderAndroid() {
        assertNull(ProcessExit.last(context, withTrace = false))
    }

    @Test
    fun reportsTheMainProcessSamplesWithoutRescaling() {
        manager.addApplicationExitInfo(
            ApplicationExitInfoBuilder.newBuilder()
                .setProcessName(context.packageName)
                .setPid(35)
                .setTimestamp(1700000000400L)
                .setReason(ApplicationExitInfo.REASON_LOW_MEMORY)
                .setPss(12345L)
                .setRss(67890L)
                .setStatus(9)
                .build(),
        )
        manager.addApplicationExitInfo(
            ApplicationExitInfoBuilder.newBuilder()
                .setProcessName("${context.packageName}:worker")
                .setPid(36)
                .setTimestamp(1700000000500L)
                .setReason(ApplicationExitInfo.REASON_CRASH)
                .build(),
        )

        val exit = requireNotNull(ProcessExit.last(context, withTrace = false))
        assertEquals("LOW_MEMORY", exit["name"])
        assertEquals(1700000000400L, exit["at"])
        assertEquals(12345L, exit["pssKb"])
        assertEquals(67890L, exit["rssKb"])
        assertEquals(9, exit["status"])
        assertNull(exit["trace"])
    }

    @Test
    fun missingSamplesStayUnknownAndOnlyTheMatchingTraceIsRead() {
        val trace = "main thread".toByteArray()
        manager.addApplicationExitInfo(
            ApplicationExitInfoBuilder.newBuilder()
                .setProcessName(context.packageName)
                .setPid(37)
                .setTimestamp(1700000000600L)
                .setReason(ApplicationExitInfo.REASON_ANR)
                .setTraceInputStream(trace.inputStream())
                .build(),
        )
        val exit = requireNotNull(ProcessExit.last(context, withTrace = false))
        assertEquals("ANR", exit["name"])
        assertNull(exit["pssKb"])
        assertNull(exit["rssKb"])
        assertEquals(0, exit["status"])
        assertNull(exit["trace"])
        assertNull(ProcessExit.last(context, withTrace = true, expectedAt = 1700000000700L))
        val same = requireNotNull(ProcessExit.last(context, withTrace = true, expectedAt = 1700000000600L))
        assertArrayEquals(trace, same["trace"] as ByteArray)
    }
}
