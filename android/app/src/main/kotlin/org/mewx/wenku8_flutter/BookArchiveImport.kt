package org.mewx.wenku8_flutter

import java.io.File
import java.util.zip.ZipFile

/** JNI bridge to libmobi (LGPL-3.0-or-later) compiled via CMake. */
internal object MobiConverter {
    init {
        System.loadLibrary("wenku_mobi")
    }

    external fun exportParts(input: String, output: String): Int
}

/** Local-only book format limits and staging helper (EPUB, TXT, ZIP, MOBI). */
internal class BookArchiveImport(private val staging: File) {
    companion object {
        const val MAX_ARCHIVE = 512L * 1024 * 1024
        const val MAX_TEXT = 128L * 1024 * 1024
        const val MAX_MOBI = 256L * 1024 * 1024
        private val SUPPORTED = setOf("epub", "txt", "zip", "mobi", "azw", "azw3", "prc")

        fun extension(name: String): String = name.substringAfterLast('.', "").lowercase()

        fun supported(name: String): Boolean = extension(name) in SUPPORTED

        fun limit(name: String): Long = when (extension(name)) {
            "txt" -> MAX_TEXT
            "mobi", "azw", "azw3", "prc" -> MAX_MOBI
            else -> MAX_ARCHIVE
        }
    }

    fun prepare(name: String, source: File): List<Map<String, Any?>> =
        prepare(name, BookDocumentInput(source))

    fun prepare(name: String, input: BookDocumentInput): List<Map<String, Any?>> {
        val ext = extension(name)
        val stagedTmp = if (input.file == null) {
            File.createTempFile("import-", ".source", staging).also { tmp ->
                try {
                    input.inputStream().use { ins -> tmp.outputStream().use { ins.copyTo(it) } }
                } catch (error: Exception) {
                    tmp.delete()
                    throw error
                }
            }
        } else {
            null
        }
        val sourceFile = input.file ?: stagedTmp!!
        return when (ext) {
            "epub", "txt" -> listOf(
                mapOf(
                    "name" to name,
                    "path" to sourceFile.path,
                    "temporary" to (stagedTmp != null),
                )
            )
            "zip" -> try {
                extractZipBooks(name, sourceFile)
            } finally {
                stagedTmp?.delete()
            }
            "mobi", "azw", "azw3", "prc" -> try {
                convertMobi(name, sourceFile)
            } finally {
                stagedTmp?.delete()
            }
            else -> {
                stagedTmp?.delete()
                throw IllegalArgumentException("暂不支持的文件格式：.$ext")
            }
        }
    }

    private fun extractZipBooks(archiveName: String, source: File): List<Map<String, Any?>> {
        val results = mutableListOf<Map<String, Any?>>()
        var totalBytes = 0L
        ZipFile(source).use { zip ->
            val entries = zip.entries()
            while (entries.hasMoreElements()) {
                val entry = entries.nextElement()
                if (entry.isDirectory) continue
                val baseName = File(entry.name).name
                val ext = extension(baseName)
                if (ext !in setOf("epub", "txt")) continue
                require(results.size < 200) { "ZIP 内书籍数量超过 200 本上限" }
                val target = File.createTempFile("import-", ".source", staging)
                try {
                    zip.getInputStream(entry).use { ins ->
                        target.outputStream().use { out ->
                            val buf = ByteArray(65536)
                            var size = 0L
                            while (true) {
                                val read = ins.read(buf)
                                if (read < 0) break
                                size += read
                                totalBytes += read
                                require(size <= limit(baseName) && totalBytes <= 1024L * 1024 * 1024) {
                                    "ZIP 解压体积超过安全上限"
                                }
                                out.write(buf, 0, read)
                            }
                        }
                    }
                    results.add(
                        mapOf(
                            "name" to baseName,
                            "path" to target.path,
                            "temporary" to true,
                        )
                    )
                } catch (error: Exception) {
                    target.delete()
                    throw error
                }
            }
        }
        require(results.isNotEmpty()) { "$archiveName 中未找到可导入的 EPUB 或 TXT 文件" }
        return results
    }

    private fun convertMobi(name: String, source: File): List<Map<String, Any?>> {
        val workDir = File(staging, "mobi-${System.nanoTime()}").apply { mkdirs() }
        try {
            val code = MobiConverter.exportParts(source.path, workDir.path)
            require(code == 0) { "无法解析 MOBI 文件（可能受 DRM 加密保护或文件损坏）" }
            val epubFile = File.createTempFile("import-", ".source", staging)
            val title = name.substringBeforeLast('.')
            val writer = BookEpubWriter(workDir, title)
            val htmlFiles = workDir.walkTopDown()
                .filter { it.isFile && it.extension.lowercase() in setOf("html", "xhtml", "htm") }
                .sortedBy { it.path }
                .toList()
            require(htmlFiles.isNotEmpty()) { "MOBI 文件中未提取到正文内容" }
            for (html in htmlFiles) {
                val plain = html.readText(Charsets.UTF_8)
                    .replace(Regex("<script[\\s\\S]*?</script>", RegexOption.IGNORE_CASE), "")
                    .replace(Regex("<style[\\s\\S]*?</style>", RegexOption.IGNORE_CASE), "")
                    .replace(Regex("<br\\s*/?>", RegexOption.IGNORE_CASE), "\n")
                    .replace(Regex("</p>", RegexOption.IGNORE_CASE), "\n")
                    .replace(Regex("<[^>]+>"), "")
                    .replace("&nbsp;", " ")
                    .replace("&amp;", "&")
                    .replace("&lt;", "<")
                    .replace("&gt;", ">")
                    .replace("&quot;", "\"")
                for (line in plain.lineSequence()) {
                    if (line.isNotBlank()) writer.text(line.trim())
                }
            }
            writer.write(epubFile)
            val outName = "$title.epub"
            return listOf(
                mapOf(
                    "name" to outName,
                    "path" to epubFile.path,
                    "temporary" to true,
                )
            )
        } finally {
            workDir.deleteRecursively()
        }
    }
}
