package com.cayboard.settings

import java.io.File
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class CloudBackupTransferTest {
    @get:Rule val folder = TemporaryFolder()
    private val requests = mutableListOf<Request>()
    private val objects = mutableMapOf<String, ByteArray>()
    private var directoryExists = false
    private var quotaExhausted = false
    private val client = OkHttpClient.Builder().addInterceptor { chain ->
        val request = chain.request()
        requests += request
        val path = request.url.encodedPath
        var payload = ByteArray(0)
        val status = when (request.method) {
            "PROPFIND" -> if (directoryExists) 207 else 404
            "MKCOL" -> { directoryExists = true; 201 }
            "PUT" -> if (quotaExhausted && !path.endsWith(".manifest")) {
                payload = "<s:exception>TrafficRateExhausted</s:exception>".toByteArray()
                403
            } else {
                objects[path] = Buffer().also { sink -> request.body!!.writeTo(sink) }.readByteArray()
                201
            }
            "GET" -> objects[path]?.let { payload = it; 200 } ?: 404
            "DELETE" -> { objects.remove(path); 204 }
            else -> 405
        }
        Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(status)
            .message("WebDAV test").body(payload.toResponseBody()).build()
    }.build()
    private val transfer = CloudBackupTransfer("demo", "temporary", client, partBytes = 4)

    @Test fun nutstoreRootCreatesAFolderAndPublishesTheManifestLast() {
        val url = "https://dav.jianguoyun.com/dav/"
        val source = folder.newFile().apply { writeText("backup") }
        val target = folder.newFile()
        transfer.upload(transfer.prepareUpload(url), source)
        assertTrue(requests.any { it.method == "MKCOL" && it.url.encodedPath == "/dav/Cayboard/" })
        val puts = requests.filter { it.method == "PUT" }
        assertEquals(3, puts.size)
        assertTrue(puts.last().url.encodedPath.endsWith(".manifest"))
        transfer.download(url, target)
        assertEquals("backup", target.readText())
    }

    @Test fun customProviderRestoresLegacyPartsByTheirOwnPaths() {
        val url = "https://dav.mypikpak.com/backups/"
        objects["/backups/Cayboard-full-backup.manifest"] = "2\n6\n".toByteArray()
        objects["/backups/Cayboard-full-backup.zip.part-001-of-002"] = "back".toByteArray()
        objects["/backups/Cayboard-full-backup.zip.part-002-of-002"] = "up".toByteArray()
        val target = folder.newFile()
        transfer.download(url, target)
        assertEquals("backup", target.readText())
        assertEquals(3, requests.map { it.url.encodedPath }.distinct().size)
    }

    @Test fun quotaFailurePreservesThePriorBackupAndReportsTheActualReason() {
        val url = "https://dav.jianguoyun.com/dav/Cayboard/"
        val previous = folder.newFile().apply { writeText("old") }
        val directory = transfer.prepareUpload(url)
        transfer.upload(directory, previous)
        val published = objects.toMap()
        quotaExhausted = true
        val update = folder.newFile().apply { writeText("replacement") }
        val error = runCatching { transfer.upload(directory, update) }.exceptionOrNull()
        assertEquals("云盘剩余上传流量不足，无法完成这次备份", error?.message)
        assertEquals(published, objects)
    }

    @Test fun bundledFileIsSkippedOnlyIfItsContentsMatch() {
        val file: File = folder.newFile().apply { writeText("abc") }
        val digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        assertTrue(CloudBackupManager.matchesBundledAsset(file, 3, digest))
        file.writeText("def")
        assertFalse(CloudBackupManager.matchesBundledAsset(file, 3, digest))
    }
}
