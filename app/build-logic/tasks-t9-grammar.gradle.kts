import java.net.HttpURLConnection
import java.net.URI
import java.security.MessageDigest

// Pin the release content by digest so a moved or replaced tag cannot change the build.
// Data: amzxyz/rime-wanxiang-data, CC-BY-4.0, unmodified.
val grammarSha = "e9ddd501b7d536bc5ea1346f8f900ae49a719a05be349e0a17cb27e717143ca5"
val grammarUrl = "https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.gram"
val grammarName = "wanxiang-lts-zh-hans.gram"
val grammarOutput = layout.buildDirectory.dir("generated/t9-grammar/cayboard_chinese")
val prepareT9Grammar by tasks.registering {
    inputs.property("sha256", grammarSha)
    inputs.property("url", grammarUrl)
    outputs.dir(grammarOutput)
    doLast {
        fun sha(file: File): String {
            val digest = MessageDigest.getInstance("SHA-256")
            file.inputStream().use { input ->
                val buffer = ByteArray(65536)
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    digest.update(buffer, 0, count)
                }
            }
            return digest.digest().joinToString("") { "%02x".format(it) }
        }
        val cached = rootProject.file(".gradle/t9-grammar/$grammarName")
        if (!cached.isFile || sha(cached) != grammarSha) {
            check(!gradle.startParameter.isOffline) { "Run prepareT9Grammar once online." }
            cached.parentFile.mkdirs()
            val pending = File(cached.parentFile, "$grammarName.download")
            val connection = URI(grammarUrl).toURL().openConnection() as HttpURLConnection
            connection.instanceFollowRedirects = true
            connection.setRequestProperty("User-Agent", "Cayboard-iOS-build")
            connection.setRequestProperty("Accept", "application/octet-stream")
            connection.connectTimeout = 30000
            connection.readTimeout = 600000
            try {
                val status = connection.responseCode
                check(status == HttpURLConnection.HTTP_OK) {
                    "Grammar download failed with HTTP $status from ${connection.url.host}"
                }
                connection.inputStream.use { i -> pending.outputStream().use { i.copyTo(it) } }
                check(sha(pending) == grammarSha) { "T9 grammar checksum mismatch" }
                pending.copyTo(cached, overwrite = true)
            } finally {
                connection.disconnect()
                pending.delete()
            }
        }
        val output = grammarOutput.get().asFile.apply { mkdirs() }
        cached.copyTo(File(output, grammarName), overwrite = true)
    }
}
// Kept as an explicit preparation task for native replay/development. The grammar
// is an optional download in both APK editions, not a prerequisite for packaging.
