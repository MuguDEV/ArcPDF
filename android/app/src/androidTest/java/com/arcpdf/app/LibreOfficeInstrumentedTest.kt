package com.arcpdf.app

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.graphics.pdf.PdfRenderer
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.ParcelFileDescriptor
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class LibreOfficeInstrumentedTest {
    @Test
    fun convertsFilesInThePrivateOfficeProcess() {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val responses = ArrayBlockingQueue<Bundle>(1)
        val connectionEvents = ArrayBlockingQueue<IBinder>(1)
        val replies = Messenger(Handler(Looper.getMainLooper()) {
            responses.offer(it.data)
            true
        })
        val connection = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName, service: IBinder) {
                connectionEvents.offer(service)
            }

            override fun onServiceDisconnected(name: ComponentName) = Unit
        }
        val testFiles = InstrumentationRegistry.getInstrumentation().context.assets
        val folder = app.cacheDir.resolve("libreoffice-runtime-test").apply { mkdirs() }
        assertTrue(app.bindService(
            Intent(app, LibreOfficeService::class.java), connection, Context.BIND_AUTO_CREATE,
        ))
        try {
            val binder = connectionEvents.poll(30, TimeUnit.SECONDS)
            assertNotNull("LibreOffice service did not bind", binder)
            val worker = Messenger(binder)
            val fixtures = testFiles.list("office-fixtures").orEmpty()
            assertEquals(8, fixtures.size)
            for (fixture in fixtures.sortedBy { it == "encrypted.docx" }) {
                val source = File(folder, fixture)
                testFiles.open("office-fixtures/$fixture").use { input ->
                    source.outputStream().use { output -> input.copyTo(output) }
                }
                fun convert(password: String? = null, sheet: Int? = null): Bundle {
                    worker.send(Message.obtain().apply {
                        replyTo = replies
                        data = Bundle().apply {
                            putString("path", source.path)
                            putString("password", password)
                            if (sheet != null) putInt("sheet", sheet)
                        }
                    })
                    val reply = responses.poll(90, TimeUnit.SECONDS)
                    assertNotNull("No response for $fixture", reply)
                    return reply!!
                }
                val response = if (fixture == "encrypted.docx") {
                    assertEquals("password", convert().getString("error"))
                    assertEquals("wrong_password", convert("wrong").getString("error"))
                    convert("ArcPDF-fixture-2026")
                } else {
                    convert()
                }
                val preview = response.getString("preview")
                assertNotNull("Conversion failed for $fixture: ${response.getString("error")}", preview)
                try {
                    val descriptor = ParcelFileDescriptor.open(File(preview!!), ParcelFileDescriptor.MODE_READ_ONLY)
                    PdfRenderer(descriptor).use {
                        assertTrue("No pages in $fixture", it.pageCount > 0)
                        if (fixture.startsWith("two-slides.")) assertEquals(fixture, 2, it.pageCount)
                    }
                } finally {
                    discardOfficePreview(app.cacheDir, preview)
                }
                if (fixture == "modern.xlsx" || fixture == "legacy.xls") {
                    val sheet = convert(sheet = if (fixture == "modern.xlsx") 1 else 0)
                    val csv = sheet.getString("sheetPath")
                    assertNotNull("Cell export failed for $fixture: ${sheet.getString("error")}", csv)
                    try {
                        val contents = File(csv!!).readText()
                        assertTrue("Empty sheet: $fixture", contents.isNotBlank())
                        if (fixture == "modern.xlsx") {
                            assertEquals(listOf("Budget", "Summary"), sheet.getStringArrayList("sheetNames"))
                            assertTrue("The grid exported the wrong sheet", contents.contains("DistinctWorkbookValue"))
                        }
                    } finally {
                        discardOfficePreview(app.cacheDir, csv)
                    }
                }
            }
        } finally {
            app.unbindService(connection)
            folder.deleteRecursively()
        }
    }
}
