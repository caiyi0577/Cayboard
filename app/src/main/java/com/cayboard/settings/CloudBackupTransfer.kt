package com.cayboard.settings

import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.util.Locale
import java.util.UUID
import java.util.concurrent.TimeUnit
import okhttp3.Credentials
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.asRequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response

/** Nutstore exposes a virtual account root. Backup files belong in a sync folder. */
internal class CloudBackupTransfer(
    username: String,
    password: String,
    private val client: OkHttpClient = CLIENT,
    private val partBytes: Long = 400L * 1024 * 1024,
) {
    private val authorization = Credentials.basic(username, password, Charsets.UTF_8)

    fun verifyCredentials(base: String) {
        val status = directoryStatus(directory(base))
        check(status in 200..299) { message("目录验证", status) }
    }

    fun prepareUpload(base: String): HttpUrl {
        val folder = backupDirectory(directory(base))
        val status = directoryStatus(folder)
        if (status in 200..299) return folder
        check(status == 404) { message("目录验证", status) }
        call(folder, "MKCOL", EMPTY_BODY).use { response ->
            check(response.isSuccessful || response.code == 405) { message("创建备份目录", response) }
        }
        val created = directoryStatus(folder)
        check(created in 200..299) { message("目录验证", created) }
        return folder
    }

    fun upload(folder: HttpUrl, archive: File) {
        val size = archive.length()
        val next = Manifest(partCount(size), size, UUID.randomUUID().toString())
        val previous = runCatching { readManifest(folder) }.getOrNull()
        val uploaded = mutableListOf<String>()
        try {
            archive.inputStream().buffered().use { input ->
                for (index in 1..next.count) {
                    val name = next.partName(index)
                    val part = File.createTempFile("cayboard-part-", ".zip", archive.parentFile)
                    try {
                        val length = minOf(partBytes, size - (index - 1) * partBytes)
                        part.outputStream().buffered().use { copyPart(input, it, length) }
                        put(folder, name, part.asRequestBody(ZIP_TYPE))
                        uploaded += name
                    } finally {
                        part.delete()
                    }
                }
            }
        } catch (error: Exception) {
            uploaded.forEach { deletePart(folder, it) }
            throw error
        }
        // Publish the manifest only after every part exists. A lost response to this
        // PUT is ambiguous, so the new parts remain available for recovery.
        put(folder, MANIFEST_FILE, next.encode().toRequestBody(TEXT_TYPE))
        previous?.takeIf { it.generation != null }?.let { old ->
            for (index in 1..old.count) deletePart(folder, old.partName(index))
        }
    }

    fun download(base: String, target: File) {
        val configured = directory(base)
        val preferred = backupDirectory(configured)
        val current = readManifest(preferred)
        val folder = if (current == null) configured else preferred
        val manifest = current ?: configured.takeIf { it != preferred }?.let(::readManifest)
        checkNotNull(manifest) { "云端目录中没有找到 Cayboard 备份" }
        target.outputStream().buffered().use { output ->
            for (index in 1..manifest.count) {
                val name = manifest.partName(index)
                val expected = minOf(partBytes, manifest.size - (index - 1) * partBytes)
                call(folder.resolveFile(name), "GET").use { response ->
                    check(response.isSuccessful) { message("下载备份分片", response) }
                    response.body.byteStream().use { input ->
                        copyPart(input, output, expected)
                        check(input.read() == -1) { "云端备份分片大小不符" }
                    }
                }
            }
        }
    }

    private fun readManifest(folder: HttpUrl): Manifest? = call(folder.resolveFile(MANIFEST_FILE), "GET").use { response ->
        if (response.code == 404) return null
        check(response.isSuccessful) { message("读取备份清单", response) }
        val source = response.body.source()
        val count = source.readUtf8LineStrict(32).toIntOrNull()
        val size = source.readUtf8LineStrict(32).toLongOrNull()
        val generation = if (source.exhausted()) null else source.readUtf8LineStrict(64)
        check(size != null && size in 1..MAX_BACKUP_BYTES && count == partCount(size) &&
            (generation == null || GENERATION.matches(generation))) { "云端备份清单损坏" }
        Manifest(checkNotNull(count), size, generation)
    }

    private fun directoryStatus(folder: HttpUrl): Int =
        call(folder, "PROPFIND", EMPTY_BODY).use { it.code }

    private fun put(folder: HttpUrl, name: String, body: RequestBody) =
        call(folder.resolveFile(name), "PUT", body).use {
            check(it.isSuccessful) { message("上传备份", it) }
        }

    private fun deletePart(folder: HttpUrl, name: String) {
        runCatching { call(folder.resolveFile(name), "DELETE").close() }
    }

    private fun call(url: HttpUrl, method: String, body: RequestBody? = null): Response {
        val request = Request.Builder().url(url).method(method, body).header("Authorization", authorization)
        if (method == "PROPFIND") request.header("Depth", "0")
        return client.newCall(request.build()).execute()
    }

    private fun directory(value: String): HttpUrl {
        val url = value.trim().toHttpUrl()
        require(url.isHttps && url.username.isEmpty() && url.password.isEmpty() &&
            url.query == null && url.fragment == null) { "请输入有效的 HTTPS WebDAV 目录地址" }
        return (url.toString().trimEnd('/') + "/").toHttpUrl()
    }

    private fun backupDirectory(folder: HttpUrl): HttpUrl =
        if (folder.host == "dav.jianguoyun.com" && folder.encodedPath == "/dav/") {
            checkNotNull(folder.resolve("Cayboard/"))
        } else {
            folder
        }

    private fun HttpUrl.resolveFile(name: String): HttpUrl = checkNotNull(resolve(name))

    private fun partCount(size: Long): Int {
        require(size in 1..MAX_BACKUP_BYTES) { "备份包大小超过支持范围" }
        return ((size - 1) / partBytes + 1).toInt()
    }

    private data class Manifest(val count: Int, val size: Long, val generation: String?) {
        fun encode() = "$count\n$size\n$generation\n"

        fun partName(index: Int): String {
            val prefix = if (generation == null) "Cayboard-full-backup.zip" else "Cayboard-full-backup-$generation.zip"
            return "$prefix.part-%03d-of-%03d".format(Locale.ROOT, index, count)
        }
    }

    companion object {
        private const val MAX_BACKUP_BYTES = 4L * 1024 * 1024 * 1024
        private const val MANIFEST_FILE = "Cayboard-full-backup.manifest"
        private val GENERATION = Regex("[0-9a-f-]{36}")
        private val ZIP_TYPE = "application/zip".toMediaType()
        private val TEXT_TYPE = "text/plain; charset=utf-8".toMediaType()
        private val EMPTY_BODY = ByteArray(0).toRequestBody()
        private val CLIENT = OkHttpClient.Builder().followRedirects(false)
            .connectTimeout(20, TimeUnit.SECONDS)
            .readTimeout(120, TimeUnit.SECONDS)
            .writeTimeout(120, TimeUnit.SECONDS)
            .build()

        private fun copyPart(input: InputStream, output: OutputStream, size: Long) {
            val buffer = ByteArray(64 * 1024)
            var remaining = size
            while (remaining > 0) {
                val count = input.read(buffer, 0, minOf(remaining, buffer.size.toLong()).toInt())
                check(count >= 0) { "备份分片不完整" }
                output.write(buffer, 0, count)
                remaining -= count
            }
        }

        private fun message(action: String, response: Response): String {
            if (response.code == 403 && response.peekBody(4096).string().contains("TrafficRateExhausted")) {
                return "云盘剩余上传流量不足，无法完成这次备份"
            }
            return message(action, response.code)
        }

        private fun message(action: String, status: Int): String = when (status) {
            401 -> "WebDAV 账号或应用密码无效，请重新登录"
            404 -> "云备份目录不存在，请核对 WebDAV 地址"
            403 -> "云盘拒绝访问，请检查备份目录权限"
            413 -> "备份分片超过云盘允许的文件大小"
            507 -> "云盘剩余空间不足"
            else -> "${action}失败（HTTP $status）"
        }
    }
}
