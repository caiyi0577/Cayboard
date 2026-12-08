package com.cayboard.settings

import android.content.Context
import android.util.Base64
import com.cayboard.BuildConfig
import java.io.File
import java.security.KeyStore
import java.nio.file.Files
import java.security.MessageDigest
import com.cayboard.speech.SpeechModelCatalog
import com.cayboard.translate.BundledTranslationModel
import org.json.JSONArray
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

/** Full application-data backup stored directly on a WebDAV service such as Nutstore. */
object CloudBackupManager {
    const val DEFAULT_URL = "https://dav.jianguoyun.com/dav/"
    private const val KEY_ALIAS = "cayboard-cloud-backup"

    fun verifyCredentials(baseUrl: String, username: String, password: String): Result<Unit> = runCatching {
        transfer(username, password).verifyCredentials(baseUrl)
    }

    fun backup(context: Context, baseUrl: String, username: String, password: String): Result<Long> = runCatching {
        val transfer = transfer(username, password)
        val folder = transfer.prepareUpload(baseUrl)
        val temp = File.createTempFile("cayboard-backup-", ".zip", context.cacheDir)
        try {
            writeArchive(context, temp)
            transfer.upload(folder, temp)
            temp.length()
        } finally { temp.delete() }
    }

    fun restore(context: Context, baseUrl: String, username: String, password: String): Result<Long> = runCatching {
        val temp = File.createTempFile("cayboard-restore-", ".zip", context.cacheDir)
        try {
            transfer(username, password).download(baseUrl, temp)
            restoreArchive(context, temp)
            temp.length()
        } finally { temp.delete() }
    }

    private fun transfer(username: String, password: String): CloudBackupTransfer {
        require(username.isNotBlank() && password.isNotBlank()) { "请输入坚果云注册邮箱和第三方应用密码" }
        return CloudBackupTransfer(username.trim(), password)
    }

    private fun writeArchive(context: Context, target: File) {
        ZipOutputStream(target.outputStream().buffered()).use { zip ->
            val manifest = "Cayboard\nformat=full-1\nversion=${BuildConfig.VERSION_NAME}\ncreatedAt=${System.currentTimeMillis()}\n"
            zip.putNextEntry(ZipEntry("_cayboard_backup/manifest.txt")); zip.write(manifest.toByteArray()); zip.closeEntry()
            val dataRoot = context.dataDir
            val resources = reproducibleAssets(context)
            dataRoot.listFiles().orEmpty().filterNot { it.name in setOf("cache", "code_cache", "shared_prefs") }.forEach { root ->
                addTree(zip, root, dataRoot, resources)
            }
            val prefs = File(dataRoot, "shared_prefs")
            prefs.listFiles().orEmpty().filterNot { it.name == "cloud_backup.xml" }.forEach { addTree(zip, it, dataRoot, resources) }
        }
    }

    private fun reproducibleAssets(context: Context): Map<String, Pair<Long, String>> = buildMap {
        context.assets.open("cayboard-bundled-manifest.tsv").bufferedReader().useLines { lines ->
            lines.forEach { line ->
                val columns = line.split('\t')
                if (columns.size == 4) {
                    columns[1].toLongOrNull()?.let { put("files/cayboard_input/${columns[3]}", it to columns[0]) }
                }
            }
        }
        val speech = JSONArray(context.assets.open("builtin-speech/manifest.json").bufferedReader().use { it.readText() })
        for (index in 0 until speech.length()) {
            val model = speech.getJSONObject(index)
            put("files/models/${SpeechModelCatalog.XASR}/${model.getString("name")}",
                model.getLong("bytes") to model.getString("sha256"))
        }
        val translation = BundledTranslationModel.file(context).relativeTo(context.dataDir).invariantSeparatorsPath
        put(translation, BundledTranslationModel.SIZE to BundledTranslationModel.SHA256)
    }

    private fun addTree(zip: ZipOutputStream, file: File, root: File, assets: Map<String, Pair<Long, String>>) {
        val relative = file.relativeTo(root).invariantSeparatorsPath
        if (relative == "files/cayboard_input/build") return
        if (file.isDirectory) {
            file.listFiles().orEmpty().forEach { addTree(zip, it, root, assets) }
            return
        }
        if (assets[relative]?.let { (size, sha) -> matchesBundledAsset(file, size, sha) } == true) return
        zip.putNextEntry(ZipEntry("data/$relative"))
        file.inputStream().buffered().use { it.copyTo(zip) }
        zip.closeEntry()
    }

    internal fun matchesBundledAsset(file: File, size: Long, sha256: String): Boolean {
        if (file.length() != size) return false
        val hash = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(128 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                hash.update(buffer, 0, count)
            }
        }
        return hash.digest().joinToString("") { "%02x".format(it) }.equals(sha256, ignoreCase = true)
    }

    private fun restoreArchive(context: Context, archive: File) {
        val stage = File(context.cacheDir, "cayboard-restore-stage-${System.currentTimeMillis()}").apply { mkdirs() }
        try {
            var manifest = false
            ZipInputStream(archive.inputStream().buffered()).use { input ->
                while (true) {
                    val entry = input.nextEntry ?: break
                    require(!entry.name.contains("..") && !entry.name.startsWith("/")) { "备份包路径无效" }
                    if (entry.name == "_cayboard_backup/manifest.txt") { manifest = true; input.closeEntry(); continue }
                    require(entry.name.startsWith("data/")) { "备份包格式不受支持" }
                    val target = File(stage, entry.name.removePrefix("data/")).canonicalFile
                    require(target.path.startsWith(stage.canonicalPath + File.separator)) { "备份包路径越界" }
                    if (entry.isDirectory) target.mkdirs() else {
                        target.parentFile?.mkdirs()
                        target.outputStream().buffered().use { output -> input.copyTo(output) }
                    }
                    input.closeEntry()
                }
            }
            check(manifest) { "不是 Cayboard 全量备份" }
            val dataRoot = context.dataDir
            val credentials = File(dataRoot, "shared_prefs/cloud_backup.xml")
            if (credentials.isFile) {
                credentials.copyTo(File(stage, "shared_prefs/cloud_backup.xml"), overwrite = true)
            }
            replaceBackupFiles(dataRoot, stage, context.cacheDir)
        } finally { stage.deleteRecursively() }
    }

    private fun replaceBackupFiles(dataRoot: File, stage: File, cache: File) {
        val rollback = Files.createTempDirectory(cache.toPath(), "cayboard-restore-rollback-").toFile()
        val replaced = mutableListOf<File>()
        var rollbackFailed = false
        try {
            stage.listFiles().orEmpty().filterNot { it.name in setOf("cache", "code_cache") }.forEach { source ->
                val target = File(dataRoot, source.name)
                if (target.exists()) Files.move(target.toPath(), File(rollback, source.name).toPath())
                replaced += target
                Files.move(source.toPath(), target.toPath())
            }
        } catch (error: Exception) {
            for (target in replaced.asReversed()) {
                try {
                    val replacement = File(stage, target.name)
                    if (target.exists()) Files.move(target.toPath(), replacement.toPath())
                    val previous = File(rollback, target.name)
                    if (previous.exists()) Files.move(previous.toPath(), target.toPath())
                } catch (rollbackError: Exception) {
                    rollbackFailed = true
                    error.addSuppressed(rollbackError)
                }
            }
            throw error
        } finally {
            // Preserve recovery files if the rollback could not put them back.
            if (!rollbackFailed) rollback.deleteRecursively()
        }
    }

    fun encryptCredential(context: Context, value: String): String {
        if (value.isBlank()) return ""
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        if (!keyStore.containsAlias(KEY_ALIAS)) {
            val generator = KeyGenerator.getInstance("AES", "AndroidKeyStore")
            generator.init(android.security.keystore.KeyGenParameterSpec.Builder(KEY_ALIAS,
                android.security.keystore.KeyProperties.PURPOSE_ENCRYPT or android.security.keystore.KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(android.security.keystore.KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(android.security.keystore.KeyProperties.ENCRYPTION_PADDING_NONE).build())
            generator.generateKey()
        }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, keyStore.getKey(KEY_ALIAS, null)) }
        return Base64.encodeToString(cipher.iv + cipher.doFinal(value.toByteArray()), Base64.NO_WRAP)
    }

    fun decryptCredential(context: Context, encoded: String): String = runCatching {
        if (encoded.isBlank()) return ""
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val bytes = Base64.decode(encoded, Base64.NO_WRAP)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(Cipher.DECRYPT_MODE, keyStore.getKey(KEY_ALIAS, null), GCMParameterSpec(128, bytes.copyOfRange(0, 12)))
        }
        String(cipher.doFinal(bytes.copyOfRange(12, bytes.size)))
    }.getOrDefault("")
}
