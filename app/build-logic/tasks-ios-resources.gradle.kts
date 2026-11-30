import java.security.MessageDigest
import java.util.zip.CRC32
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

val iosResourceOutput = layout.buildDirectory.dir("generated/ios-nine-key-resources")
val iosArchive = iosResourceOutput.map { it.file("CayboardNineKeyResources.zip") }
val iosManifest = iosResourceOutput.map { it.file("bundle.manifest") }
val iosRevision = iosResourceOutput.map { it.file("bundle.revision") }
val iosSourceManifest = layout.buildDirectory.file("generated/ios-input-manifest/cayboard-input-manifest.tsv")
val iosGrammar = layout.buildDirectory.file("generated/t9-grammar/cayboard_chinese/wanxiang-lts-zh-hans.gram")

val prepareIosInputManifest by tasks.registering {
    group = "build setup"
    description = "Resolves only the offline resources required by the iOS nine-key schema."
    dependsOn("prepareChineseDictionaries", "applyCayboardSourcePatches")
    val sourceRoots = listOf(
        "cayboard_base" to file("src/main/assets/cayboard_base"),
        "cayboard_pinyin" to layout.buildDirectory.dir("generated/chinese-assets/cayboard_pinyin").get().asFile,
        "cayboard_chinese" to file("src/main/assets/cayboard_chinese"),
    )
    inputs.files(sourceRoots.map { it.second })
    outputs.file(iosSourceManifest)
    doLast {
        val lines = sortedMapOf<String, String>()
        for ((name, sourceRoot) in sourceRoots) {
            sourceRoot.walkTopDown().filter { it.isFile }.forEach { source ->
                val relative = source.relativeTo(sourceRoot).invariantSeparatorsPath
                if (name == "cayboard_base" && relative !in setOf("symbols.yaml")) return@forEach
                if (name == "cayboard_pinyin" && relative == "opencc/emoji.txt") return@forEach
                if (name == "cayboard_pinyin" && (relative.endsWith(".schema.yaml") && relative != "cayboard_pinyin.schema.yaml" ||
                    relative in setOf("double_pinyin_flypy.schema.yaml", "radical_pinyin.schema.yaml", "melt_eng.schema.yaml"))) return@forEach
                if (relative.endsWith(".md") || relative == "LICENSE" || relative == "README.md" ||
                    relative.startsWith("LICENSE-") || relative.endsWith(".custom.yaml")) return@forEach
                val digest = MessageDigest.getInstance("SHA-256")
                source.inputStream().use { input ->
                    val buffer = ByteArray(65536)
                    while (true) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        digest.update(buffer, 0, read)
                    }
                }
                val hash = digest.digest().joinToString("") { "%02x".format(it) }
                lines["$name/$relative"] = "$hash\t${source.length()}\t$name/$relative\t$relative"
            }
        }
        val output = iosSourceManifest.get().asFile.apply { parentFile.mkdirs() }
        output.writeText(lines.values.joinToString("\n", postfix = "\n"))
    }
}

val prepareIosNineKeyResources by tasks.registering {
    group = "build setup"
    description = "Packages the offline nine-key resources used by the iOS keyboard."
    dependsOn(prepareIosInputManifest, "prepareT9Grammar")
    inputs.file(iosSourceManifest)
    inputs.file(iosGrammar)
    inputs.file(file("src/main/assets/cayboard_base/default.yaml"))
    inputs.file(file("src/main/assets/licenses/Boost-1.0.txt"))
    inputs.files(fileTree("src/main/assets/cayboard_chinese") { include("opencc/**") })
    inputs.dir(layout.buildDirectory.dir("generated/chinese-assets/cayboard_pinyin/opencc"))
    outputs.files(iosArchive, iosManifest, iosRevision)

    doLast {
        val root = iosResourceOutput.get().asFile.apply { mkdirs() }
        val roots = mapOf(
            "cayboard_base" to file("src/main/assets/cayboard_base"),
            "cayboard_pinyin" to layout.buildDirectory.dir("generated/chinese-assets/cayboard_pinyin").get().asFile,
            "cayboard_chinese" to file("src/main/assets/cayboard_chinese"),
        )
        val selected = sortedMapOf<String, File>()
        val manifestFile = iosSourceManifest.get().asFile
        check(manifestFile.isFile) { "Input asset manifest missing: ${manifestFile.absolutePath}" }
        val manifestSources = mutableSetOf<String>()

        for (line in manifestFile.readLines()) {
            val fields = line.split('\t')
            if (fields.size < 4) continue
            val source = fields[2]
            manifestSources += source
            val rootName = source.substringBefore('/')
            val relative = source.substringAfter('/', "")
            val include = when (rootName) {
                "cayboard_base" -> relative == "symbols.yaml" ||
                    (relative.startsWith("opencc/") && relative !in setOf("opencc/emoji.txt", "opencc/emoji.json"))
                "cayboard_pinyin" -> relative == "cayboard_pinyin.schema.yaml" ||
                    relative == "cayboard_pinyin.dict.yaml" || relative == "cayboard_t9_english.dict.yaml" ||
                    relative in setOf("symbols_v.yaml", "symbols_caps_v.yaml") ||
                    relative in setOf("cayboard_di.dict.yaml", "cayboard_mixed.dict.yaml", "cayboard_terms.dict.yaml",
                        "cayboard_cn_en.dict.yaml", "cayboard_rare.txt", "cayboard_readings.txt") ||
                    relative.startsWith("cn_dicts/") || relative.startsWith("lua/") ||
                    (relative.startsWith("opencc/") && relative !in setOf("opencc/emoji.txt", "opencc/emoji.json"))
                "cayboard_chinese" -> relative in setOf(
                    "t9_pinyin.schema.yaml", "cayboard_t9_english.schema.yaml",
                    "cayboard_particle_shortcuts.yaml", "cayboard_corpus.dict.yaml",
                    "fixed_ice.dict.yaml", "fixed_zhwiki.dict.yaml", "fixed_baidu.dict.yaml",
                    "T9-GRAMMAR-NOTICE.md", "LICENSE-t9-grammar", "T9-SENTENCE-NOTICE.md",
                    "LICENSE-t9-sentence", "NOTICE.md") || relative.startsWith("opencc/")
                else -> false
            }
            if (!include) continue
            val sourceRoot = roots[rootName] ?: error("Unknown source root: $rootName")
            val sourceFile = sourceRoot.resolve(relative).normalize()
            check(sourceFile.toPath().startsWith(sourceRoot.toPath().normalize())) { "Invalid source path: $source" }
            check(sourceFile.isFile) { "Missing iOS resource: $source" }
            val destination = "shared/$relative"
            val previous = selected.putIfAbsent(destination, sourceFile)
            check(previous == null || previous.readBytes().contentEquals(sourceFile.readBytes())) {
                "Conflicting duplicate destination: $destination"
            }
        }

        val trimmedSchema = File(root, "t9_pinyin.schema.yaml").apply {
            val source = file("src/main/assets/cayboard_chinese/t9_pinyin.schema.yaml").readText()
            // The Android layout's optional ONNX/CyLM refinement is unavailable on Apple builds.
            var result = source.replace(Regex("(?s)^cylm:\\n.*?(?=^t9:)", RegexOption.MULTILINE), "")
            val iceSchema = File(roots.getValue("cayboard_pinyin"), "cayboard_pinyin.schema.yaml").readText()
            val switches = Regex("(?s)^switches:\\n.*?(?=^# 输入引擎)", RegexOption.MULTILINE)
            val punctuation = Regex("(?s)^punctuator:\\n.*?(?=^recognizer:)", RegexOption.MULTILINE)
            val asciiSwitches = switches.find(iceSchema)?.value
                ?: error("Rime-Ice schema no longer has a parseable switch section")
            val icePunctuation = punctuation.find(iceSchema)?.value
                ?: error("Rime-Ice schema no longer has a parseable punctuation section")
            result = switches.replace(result) { asciiSwitches }
            result = punctuation.replace(result) { icePunctuation }
            result = Regex("(?m)^  dictionary: cayboard_pinyin$").replaceFirst(result,
                """  dictionary: cayboard_pinyin
  user_dict: cayboard_pinyin
  enable_user_dict: true"""
            )
            result = result.replace("reading_table: cayboard_readings", "reading_table: cayboard_pinyin")
            writeText(result, Charsets.UTF_8)
        }
        selected["shared/t9_pinyin.schema.yaml"] = trimmedSchema
        selected["shared/cayboard_pinyin.schema.yaml"] = File(root, "cayboard_pinyin.schema.yaml").apply {
            // The full upstream 26-key schema depends on unrelated translators and
            // dictionaries. This private schema exists only to deploy the shared
            // pinyin table and its normal spelling prism for the T9 processor.
            writeText(
                """schema:
  schema_id: cayboard_pinyin
  name: Cayboard 拼音词典
  version: "1"

engine:
  processors: [ascii_composer, recognizer, key_binder, speller, selector, express_editor]
  segmentors: [ascii_segmentor, matcher, abc_segmentor, fallback_segmentor]
  translators: [script_translator]
  filters: [uniquifier]

speller:
  alphabet: zyxwvutsrqponmlkjihgfedcba
  initials: zyxwvutsrqponmlkjihgfedcba
  delimiter: " '"

translator:
  dictionary: cayboard_pinyin
  prism: cayboard_pinyin
  enable_user_dict: true
  enable_completion: false
  enable_sentence: false
""",
                Charsets.UTF_8
            )
        }
        val defaultYaml = file("src/main/assets/cayboard_base/default.yaml").readText()
        val schemaList = Regex("(?m)^schema_list:\\r?\\n(?:[ \\t][^\\r\\n]*\\r?\\n)+")
        val defaultMenu = Regex("(?m)^menu:\\r?\\n(?:[ \\t][^\\r\\n]*\\r?\\n)+")
        check(schemaList.containsMatchIn(defaultYaml) && defaultMenu.containsMatchIn(defaultYaml)) {
            "Rime default config shape changed; review the iOS resource packager."
        }
        val defaultOutput = File(root, "default.yaml").apply {
            writeText(defaultYaml
                .replace(schemaList, "schema_list:\n  - schema: t9_pinyin\n  - schema: cayboard_pinyin\n  - schema: cayboard_t9_english\n")
                .replace(defaultMenu, "menu:\n  page_size: 20\n"), Charsets.UTF_8)
        }
        selected["shared/default.yaml"] = defaultOutput
        val openccDir = File(root, "opencc").apply { mkdirs() }
        val openccNames = setOf(
            "CJK_Compatibility_Ideographs.ocd2", "STCharacters.ocd2", "STPhrases.ocd2",
            "STPhrases_GeneratedFromRegionalPhrases.ocd2", "TWVariantsPhrases.ocd2", "TWVariants.ocd2",
            "CayboardSurnames.txt", "CayboardTWPhrases.ocd2", "CayboardUserKeep.txt",
            "TSPhrases.ocd2", "TSCharacters.ocd2"
        )
        for ((rootName, sourceRoot) in roots) {
            sourceRoot.resolve("opencc").walkTopDown().filter { it.isFile }.forEach { source ->
                val relative = source.relativeTo(sourceRoot.resolve("opencc")).invariantSeparatorsPath
                if (rootName == "cayboard_pinyin" && relative in setOf("emoji.txt", "emoji.json", "others.txt")) return@forEach
                if (relative !in openccNames && !relative.endsWith(".json")) return@forEach
                val packagedRelative = relative
                val destination = "shared/opencc/$packagedRelative"
                val previous = selected.putIfAbsent(destination, source)
                check(previous == null || previous.readBytes().contentEquals(source.readBytes())) {
                    "Conflicting OpenCC file: $destination"
                }
            }
        }
        selected["shared/symbols.yaml"] = file("src/main/assets/cayboard_base/symbols.yaml")
        selected["shared/wanxiang-lts-zh-hans.gram"] = iosGrammar.get().asFile.also {
            check(it.isFile) { "Bundled T9 grammar is missing" }
        }
        selected["licenses/Cayboard-T9-grammar.md"] = file("src/main/assets/cayboard_chinese/T9-GRAMMAR-NOTICE.md")
        selected["licenses/CC-BY-4.0.txt"] = file("src/main/assets/cayboard_chinese/LICENSE-t9-grammar")
        selected["licenses/Cayboard-T9-Sentence-NOTICE.md"] = file("src/main/assets/cayboard_chinese/T9-SENTENCE-NOTICE.md")
        selected["licenses/Apache-2.0.txt"] = file("src/main/assets/cayboard_chinese/LICENSE-t9-sentence")
        selected["licenses/Cayboard-Input-Data-NOTICE.md"] = file("src/main/assets/cayboard_chinese/NOTICE.md")
        selected["licenses/Rime-Ice-LICENSE"] = layout.buildDirectory.file("generated/chinese-assets/cayboard_pinyin/LICENSE").get().asFile
        val rimeIceReadme = layout.buildDirectory.file("generated/chinese-assets/cayboard_pinyin/README.md").get().asFile
        selected["licenses/Rime-Ice-README.md"] = rimeIceReadme
        selected["licenses/Fixed-Dictionaries-NOTICE.txt"] = file("src/main/assets/fixed-dictionaries/NOTICE.txt")
        selected["licenses/Fixed-Dictionaries-Rime-Ice-LICENSE.txt"] =
            file("src/main/assets/fixed-dictionaries/LICENSE-rime-ice.txt")
        selected["licenses/Fixed-Dictionaries-ZhWiki-Generator-LICENSE.txt"] =
            file("src/main/assets/fixed-dictionaries/LICENSE-zhwiki-generator.txt")
        selected["licenses/Fixed-Dictionaries-Sources.json"] = file("src/main/assets/fixed-dictionaries/sources.json")

        val requiredOpenccFiles = setOf(
            "cayboard_s2tw.json", "cayboard_s2tw_user.json", "cayboard_symbols.json", "emoji.json",
            "cayboard_t2s.json", "CJK_Compatibility_Ideographs.ocd2", "STPhrases.ocd2",
            "STPhrases_GeneratedFromRegionalPhrases.ocd2", "CayboardSurnames.txt", "STCharacters.ocd2",
            "TWVariantsPhrases.ocd2", "TWVariants.ocd2", "CayboardTWPhrases.ocd2", "CayboardUserKeep.txt",
            "cayboard_symbols.txt", "emoji.txt", "others.txt", "TSPhrases.ocd2", "TSCharacters.ocd2",
        )
        for (name in listOf("emoji.json", "emoji.txt", "others.txt")) {
            val chinese = roots.getValue("cayboard_chinese").resolve("opencc/$name")
            val pinyin = roots.getValue("cayboard_pinyin").resolve("opencc/$name")
                if (name != "emoji.txt" && chinese.isFile && pinyin.isFile) {
                check(chinese.readBytes().contentEquals(pinyin.readBytes())) {
                    "Conflicting OpenCC resource from the Chinese and pinyin bundles: $name"
                }
            }
        }
        val availableOpenccFiles = selected.keys.mapNotNull { path ->
            path.removePrefix("shared/opencc/").substringAfterLast('/').takeIf { path.startsWith("shared/opencc/") }
        }.toSet()
        check(requiredOpenccFiles.all { it in availableOpenccFiles }) {
            "Missing OpenCC data: ${(requiredOpenccFiles - availableOpenccFiles).sorted().joinToString() }"
        }

        val nativeLicenses = mapOf(
            "licenses/librime-GPL-3.0.txt" to file("src/main/jni/librime/LICENSE"),
            "licenses/librime-t9-GPL-3.0.txt" to file("src/main/jni/librime/LICENSE"),
            "licenses/librime-octagram-GPL-3.0.txt" to file("src/main/jni/librime-octagram/LICENSE"),
            "licenses/librime-predict-BSD-3-Clause.txt" to file("src/main/jni/librime-predict/LICENSE"),
            "licenses/OpenCC-LICENSE.txt" to file("src/main/jni/librime/deps/opencc/LICENSE"),
            "licenses/LevelDB-LICENSE.txt" to file("src/main/jni/librime/deps/leveldb/LICENSE"),
            "licenses/Snappy-LICENSE.txt" to file("src/main/jni/snappy/COPYING"),
            "licenses/glog-LICENSE.txt" to file("src/main/jni/librime/deps/glog/COPYING"),
            "licenses/yaml-cpp-LICENSE.txt" to file("src/main/jni/librime/deps/yaml-cpp/LICENSE"),
            "licenses/Boost-LICENSE.txt" to file("src/main/assets/licenses/Boost-1.0.txt"),
            "licenses/lua-librime-plugin-BSD-3-Clause.txt" to file("src/main/jni/librime-lua/LICENSE"),
            "licenses/marisa-COPYING.md" to file("src/main/jni/librime/deps/marisa-trie/COPYING.md"),
            "licenses/DARTS-COPYING.md" to file("src/main/jni/librime/deps/opencc/deps/darts-clone-0.32h/COPYING.md"),
        )
        nativeLicenses.forEach { (path, license) ->
            check(license.isFile) { "Missing license: ${license.absolutePath}" }
            selected[path] = license
        }
        check(selected.containsKey("shared/t9_pinyin.schema.yaml"))
        check(selected.containsKey("shared/cayboard_t9_english.schema.yaml"))
        check(selected.containsKey("shared/cayboard_pinyin.dict.yaml"))
        for (dictionary in listOf("8105", "base", "ext", "tencent", "others")) {
            check(selected.containsKey("shared/cn_dicts/$dictionary.dict.yaml")) {
                "Missing pinyin table dependency: cn_dicts/$dictionary.dict.yaml"
            }
        }
        check(selected.containsKey("shared/cn_dicts/tencent.dict.yaml"))
        check(selected.containsKey("shared/fixed_baidu.dict.yaml"))
        val requiredManifestSources = setOf(
            "cayboard_pinyin/cayboard_di.dict.yaml",
            "cayboard_pinyin/cayboard_mixed.dict.yaml",
            "cayboard_pinyin/cayboard_terms.dict.yaml",
            "cayboard_pinyin/cayboard_readings.txt",
            "cayboard_pinyin/cayboard_cn_en.dict.yaml",
        )
        check(requiredManifestSources.all { it in manifestSources }) {
            "Missing generated nine-key input data: ${(requiredManifestSources - manifestSources).sorted().joinToString()}"
        }
        check(trimmedSchema.readText().contains("reading_table: cayboard_pinyin"))
        check(selected.containsKey("shared/cayboard_readings.txt") ||
            File(root, "t9_pinyin.schema.yaml").readText().contains("reading_table: cayboard_pinyin")) {
            "The iOS T9 schema references a reading dictionary that is not bundled"
        }

        val uncompressedBytes = selected.values.sumOf { it.length() }
        check(uncompressedBytes <= 1_073_741_824L) {
            "Offline iOS resources exceed the host app's 1 GiB verified extraction limit: $uncompressedBytes bytes"
        }

        fun sha256(source: File): Pair<String, Long> {
            val digest = MessageDigest.getInstance("SHA-256")
            var size = 0L
            source.inputStream().buffered().use { input ->
                val buffer = ByteArray(65536)
                while (true) {
                    val read = input.read(buffer)
                    if (read < 0) break
                    digest.update(buffer, 0, read)
                    size += read
                }
            }
            return digest.digest().joinToString("") { "%02x".format(it) } to size
        }

        val manifestText = selected.map { (path, source) ->
            val (digest, size) = sha256(source)
            "$digest\t$size\t$path"
        }.joinToString("\n", postfix = "\n")
        val revision = MessageDigest.getInstance("SHA-256")
            .digest(manifestText.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
        val manifestOut = iosManifest.get().asFile.apply { writeText(manifestText, Charsets.UTF_8) }
        val revisionOut = iosRevision.get().asFile.apply { writeText("$revision\n", Charsets.UTF_8) }
        val contents = selected + mapOf("bundle.manifest" to manifestOut, "bundle.revision" to revisionOut)

        val archive = iosArchive.get().asFile
        archive.parentFile.mkdirs()
        val pending = File(archive.parentFile, "${archive.name}.tmp")
        ZipOutputStream(pending.outputStream().buffered()).use { zip ->
            contents.toSortedMap().forEach { (path, source) ->
                val crc = CRC32()
                source.inputStream().buffered().use { input ->
                    val buffer = ByteArray(65536)
                    while (true) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        crc.update(buffer, 0, read)
                    }
                }
                val entry = ZipEntry(path).apply {
                    method = ZipEntry.STORED
                    size = source.length()
                    compressedSize = source.length()
                    this.crc = crc.value
                    time = 0L
                }
                zip.putNextEntry(entry)
                source.inputStream().buffered().use { it.copyTo(zip) }
                zip.closeEntry()
            }
        }
        if (archive.exists()) check(archive.delete()) { "Unable to replace prior iOS resource archive" }
        check(pending.renameTo(archive)) { "Unable to finalize iOS resource archive" }
        println("iOS offline resource bundle: ${selected.size} files, ${uncompressedBytes / (1024 * 1024)} MiB uncompressed")
    }
}
