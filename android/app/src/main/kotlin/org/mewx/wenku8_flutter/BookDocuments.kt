package org.mewx.wenku8_flutter

import android.app.Activity
import android.content.Intent
import android.content.ContentResolver
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.os.Build
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/** Offline-first Android SAF document picker and local book importer for Yohaku. */
class BookDocuments internal constructor(
    private val activity: Activity,
    private val imports: BookDocumentImportSession<Uri>,
    private val opens: BookOpenRequests,
) : MethodChannel.MethodCallHandler {
    private val io = Executors.newSingleThreadExecutor()
    private data class Pending(
        val method: String,
        val result: MethodChannel.Result,
        val deferred: Boolean = false,
        val linkText: Boolean = false,
        val linkOriginals: Boolean = false,
    )
    private var pending: Pending? = null
    private var closed = false
    private val root = File(activity.cacheDir, "book-documents").apply { mkdirs() }
    private val importRoot get() = imports.root
    private val links = BookTextLinks(activity)

    companion object {
        private const val REQUEST = 8020
    }

    private fun name(uri: Uri, fallback: String = "book.epub"): String =
        activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        } ?: fallback

    private fun copy(uri: Uri, target: File, max: Long) =
        copySelectedBookDocument(activity.contentResolver, uri, target, max)

    private fun bookTextFile(path: String): File {
        val candidate = File(path).canonicalFile
        require(
            candidate.isFile && (
                candidate.parentFile == root.canonicalFile ||
                    (imports.initialized && candidate.parentFile == importRoot.canonicalFile)
                )
        ) { "文件路径无效" }
        return candidate
    }

    private fun background(result: MethodChannel.Result, linked: Boolean = false, action: () -> Any?) {
        if (closed) {
            result.error("closed", "文件页面已关闭，请返回书库后重试", null)
            return
        }
        io.execute {
            try {
                val value = action()
                activity.runOnUiThread {
                    if (closed) result.error("closed", "文件页面已关闭，请返回书库后重试", null)
                    else result.success(value)
                }
            } catch (error: Exception) {
                activity.runOnUiThread {
                    result.error(
                        if (error is BookOpenMoveFailure) error.code else "document",
                        if (linked) bookImportMessage(error) else error.message ?: "文件操作失败，请重试",
                        nativeErrorDetails(error),
                    )
                }
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pendingBookOpen" -> background(result) { opens.pending() }
            "resolveBookOpen" -> background(result) {
                opens.resolve(call.argument<String>("id") ?: "", call.argument<Boolean>("copy") == true, links, imports)
            }
            "finishBookOpen" -> background(result) { opens.finish(call.argument<String>("id") ?: "", links); null }
            "deleteBookOpenSource" -> background(result) {
                opens.deleteSource(call.argument<String>("id") ?: "", call.argument<String>("path") ?: ""); null
            }
            "pickBookOpenReference" -> {
                if (pending != null) { result.error("busy", "请先完成当前文件选择", null); return }
                val initial = try { opens.initialUri(call.argument<String>("id") ?: "") }
                    catch (_: Exception) { result.error("document", "文件请求已结束，请重新打开", null); return }
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                    if (Build.VERSION.SDK_INT >= 26) putExtra(DocumentsContract.EXTRA_INITIAL_URI, initial)
                }
                pending = Pending("pickOriginalReference", result, linkText = true)
                try { @Suppress("DEPRECATION") activity.startActivityForResult(intent, REQUEST) }
                catch (_: Exception) { pending = null; result.error("picker", "系统文件选择器不可用", null) }
            }
            "pickBook", "pickBooks", "pickDictionaryFiles", "pickTextReference", "pickOriginalReference", "pickFont", "pickImage" -> {
                if (pending != null) { result.error("busy", "请先完成当前文件选择", null); return }
                val choosingImage = call.method == "pickImage"
                val choosingDictionaries = call.method == "pickDictionaryFiles"
                val choosingBooks = call.method == "pickBook" || call.method == "pickBooks"
                val linkText = call.method in setOf("pickTextReference", "pickOriginalReference") ||
                    call.argument<Boolean>("linkText") == true ||
                    call.argument<Boolean>("linkOriginals") == true
                val intent = Intent(
                    if ((choosingBooks && !linkText) || choosingImage || choosingDictionaries) Intent.ACTION_GET_CONTENT
                    else Intent.ACTION_OPEN_DOCUMENT
                ).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = if (choosingImage) "image/*" else "*/*"
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                    if (choosingBooks) {
                        putExtra(
                            Intent.EXTRA_MIME_TYPES,
                            arrayOf(
                                "application/epub+zip",
                                "text/plain",
                                "text/*",
                                "application/zip",
                                "application/x-zip-compressed",
                                "application/x-mobipocket-ebook",
                                "application/vnd.amazon.ebook",
                                "application/octet-stream",
                            )
                        )
                        if (call.method == "pickBooks") putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                    }
                    if (choosingDictionaries) putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                }
                pending = Pending(
                    call.method,
                    result,
                    deferred = call.argument<Boolean>("deferred") == true,
                    linkText = linkText,
                    linkOriginals = call.argument<Boolean>("linkOriginals") == true,
                )
                try {
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(
                        if (choosingBooks || choosingImage || choosingDictionaries)
                            Intent.createChooser(intent, if (choosingImage) "选择图片" else "选择电子书文件")
                        else intent,
                        REQUEST,
                    )
                } catch (_: Exception) {
                    pending = null
                    result.error("picker", "系统文件选择器不可用", null)
                }
            }
            "inspectLinkedText" -> background(result, linked = true) {
                links.inspect(call.argument<String>("reference") ?: "", call.argument<String>("encoding") ?: "auto")
            }
            "readLinkedText" -> background(result, linked = true) {
                links.block(
                    call.argument<String>("reference") ?: "",
                    call.argument<String>("encoding") ?: "UTF-8",
                    call.argument<Number>("offset")!!.toLong(),
                    call.argument<Number>("size")!!.toLong(),
                    call.argument<Number>("modified")!!.toLong(),
                )
            }
            "readLinkedBytes" -> background(result, linked = true) {
                links.bytes(
                    call.argument<String>("reference") ?: "",
                    call.argument<Number>("offset")!!.toLong(),
                    call.argument<Number>("size")!!.toLong(),
                    call.argument<Number>("modified")!!.toLong(),
                )
            }
            "releaseLinkedText" -> background(result) { links.release(call.argument<String>("reference") ?: ""); null }
            "openLinkedDocument" -> background(result, linked = true) {
                links.openDocument(
                    call.argument<String>("reference") ?: "",
                    call.argument<Number>("size")?.toLong(),
                    call.argument<Number>("modified")?.toLong(),
                    call.argument<String>("purpose"),
                )
            }
            "closeLinkedDocument" -> background(result) { links.closeDocument(call.argument<String>("lease") ?: ""); null }
            "prepareLinkedDocument" -> background(result, linked = true) {
                val lease = links.openDocument(call.argument<String>("reference") ?: "")
                try {
                    BookArchiveImport(importRoot).prepare(
                        call.argument<String>("name") ?: "",
                        if (lease["descriptor"] is Int) BookDocumentInput(lease["descriptor"] as Int, lease["size"] as Long)
                        else BookDocumentInput(File(lease["path"] as String)),
                    )
                } finally {
                    links.closeDocument(lease["lease"] as String)
                }
            }
            "stagedTextReference" -> background(result) {
                links.remember(Uri.fromFile(bookTextFile(call.argument<String>("path") ?: "")))
            }
            "stageImportBook" -> background(result) {
                try { imports.queue.stage(call.argument<String>("token") ?: "") }
                catch (error: Exception) { throw IllegalArgumentException(bookImportMessage(error), error) }
            }
            "releaseBooks" -> background(result) {
                for (path in (call.argument<List<String>>("paths") ?: emptyList()).distinct()) {
                    releaseSelectedBookDocument(path, root, if (imports.initialized) importRoot else null)
                }
                if (imports.initialized) imports.queue.release(call.argument<List<String>>("tokens") ?: emptyList())
                null
            }
            "prepareBook" -> background(result) {
                val source = bookTextFile(call.argument<String>("path") ?: "")
                val staging = if (imports.initialized && source.parentFile == importRoot.canonicalFile) importRoot else root
                BookArchiveImport(staging).prepare(call.argument<String>("name") ?: "", source)
            }
            "decodeText" -> background(result) {
                val source = bookTextFile(call.argument<String>("path") ?: "")
                require(source.length() <= 40L * 1024 * 1024) { "单本 TXT 不能超过 40 MiB" }
                BookTextDecoder.decode(source.readBytes(), call.argument<String>("encoding") ?: "auto")
            }
            "decodeTextFile" -> background(result) {
                val source = bookTextFile(call.argument<String>("path") ?: "")
                val staging = if (imports.initialized && source.parentFile == importRoot.canonicalFile) importRoot else root
                val target = File.createTempFile("import-", ".source", staging)
                try { BookTextDecoder.normalize(source, target, call.argument<String>("encoding") ?: "auto") }
                catch (failure: Exception) {
                    target.delete()
                    if (failure is java.nio.charset.CharacterCodingException) error("文本编码无法识别，请在设置中选择正确的 TXT 编码后重试")
                    throw IllegalArgumentException(bookImportMessage(failure), failure)
                }
                target.path
            }
            else -> result.notImplemented()
        }
    }

    fun onActivityResult(request: Int, code: Int, data: Intent?): Boolean {
        if (request != REQUEST) return false
        val operation = pending ?: return true
        pending = null
        if (code != Activity.RESULT_OK || data == null) { operation.result.success(null); return true }
        val uris = linkedSetOf<Uri>()
        if (operation.method == "pickBooks" || operation.method == "pickDictionaryFiles") {
            data.clipData?.let { clip ->
                for (index in 0 until clip.itemCount) uris.add(clip.getItemAt(index).uri)
            }
        }
        data.data?.let(uris::add)
        if (uris.isEmpty()) { operation.result.success(null); return true }
        val uri = uris.first()
        background(operation.result) {
            when (operation.method) {
                "pickImage" -> {
                    val display = name(uri, "图片")
                    val target = File.createTempFile("artwork-", ".image", root)
                    try { copy(uri, target, 20L * 1024 * 1024) }
                    catch (error: Exception) { target.delete(); throw error }
                    mapOf("name" to display, "path" to target.path)
                }
                "pickFont" -> {
                    val display = name(uri, "font.ttf")
                    require(display.substringAfterLast('.').lowercase() in setOf("ttf", "otf")) { "请选择 TTF 或 OTF 字体" }
                    val target = File.createTempFile("import-", ".source", root)
                    try { copy(uri, target, 32L * 1024 * 1024) }
                    catch (error: Exception) { target.delete(); throw error }
                    mapOf("name" to display, "path" to target.path)
                }
                "pickDictionaryFiles" -> {
                    require(uris.size <= 64) { "一次最多选择 64 个词典文件" }
                    uris.map { selected ->
                        var display = "所选词典"
                        var target: File? = null
                        try {
                            display = name(selected, "dict")
                            require(dictionaryFileName(display)) { "请选择 MDX、MDD、MOBI 词典、StarDict 文件或 ZIP 词典包" }
                            val destination = File.createTempFile("import-", ".source", root)
                            target = destination
                            copy(selected, destination, 512L * 1024 * 1024)
                            mapOf("name" to display, "path" to destination.path)
                        } catch (error: Exception) {
                            target?.delete()
                            mapOf("name" to display, "error" to (error.message ?: "无法读取所选词典"))
                        }
                    }
                }
                "pickBooks" -> {
                    uris.map { selected ->
                        var display = "所选文件"
                        var target: File? = null
                        try {
                            display = name(selected, "book.epub")
                            require(BookArchiveImport.supported(display)) { "请选择支持的电子书（EPUB、TXT、MOBI、ZIP）" }
                            if ((operation.linkOriginals && BookArchiveImport.supported(display)) ||
                                (operation.linkText && display.endsWith(".txt", true))
                            ) {
                                try {
                                    activity.contentResolver.takePersistableUriPermission(selected, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                } catch (_: SecurityException) {
                                    error("文件提供方未授予长期读取权限，请选择「复制到应用」导入")
                                }
                                return@map mapOf("name" to display, "reference" to links.remember(selected, selected))
                            }
                            if (operation.deferred) return@map imports.queue.select(selected, display, BookArchiveImport.limit(display))
                            val destination = File.createTempFile("import-", ".source", root)
                            target = destination
                            copy(selected, destination, BookArchiveImport.limit(display))
                            mapOf("name" to display, "path" to destination.path)
                        } catch (error: Exception) {
                            target?.delete()
                            mapOf("name" to display, "error" to bookImportMessage(error))
                        }
                    }
                }
                "pickTextReference", "pickOriginalReference" -> {
                    val display = name(uri, "book")
                    require(
                        if (operation.method == "pickTextReference") display.endsWith(".txt", true)
                        else BookArchiveImport.supported(display)
                    ) { "请选择原来的书籍文件" }
                    activity.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    mapOf("name" to display, "reference" to links.remember(uri, uri))
                }
                "pickBook" -> {
                    val display = name(uri, "book.epub")
                    require(BookArchiveImport.supported(display)) { "请选择支持的电子书（EPUB、TXT、MOBI、ZIP）" }
                    val target = File(root, "import-source")
                    copy(uri, target, BookArchiveImport.limit(display))
                    mapOf("name" to display, "path" to target.path)
                }
                else -> null
            }
        }
        return true
    }

    fun onRequestPermissionsResult(request: Int): Boolean = false

    fun close() {
        links.close()
        closed = true
        pending?.result?.error("closed", "页面已关闭，请重试", null)
        pending = null
        io.shutdown()
    }
}

internal fun dictionaryFileName(name: String): Boolean =
    Regex("\\.(mdx|mdd|mobi|ifo|idx(?:\\.gz)?|dict(?:\\.dz)?|syn|zip)$", RegexOption.IGNORE_CASE).containsMatchIn(name)

internal fun releaseSelectedBookDocument(path: String, pickerRoot: File, importRoot: File? = null) {
    val source = File(path).canonicalFile
    val fromPicker = source.parentFile == pickerRoot.canonicalFile
    val bookCopy = source.name.startsWith("import-") && source.name.endsWith(".source") &&
        (fromPicker || importRoot != null && source.parentFile == importRoot.canonicalFile)
    val imageCopy = fromPicker && source.name.startsWith("artwork-") && source.name.endsWith(".image")
    require(bookCopy || imageCopy) { "文件路径无效" }
    check(!source.exists() || source.isFile && source.delete()) { "清理临时文件失败" }
}

internal fun copySelectedBookDocument(resolver: ContentResolver, uri: Uri, target: File, max: Long) {
    val partial = File(target.path + ".part")
    try {
        resolver.openInputStream(uri)?.use { input ->
            partial.outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                var size = 0L
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    size += count
                    require(size <= max) { "文件超过 ${max / (1024 * 1024)} MiB 大小限制" }
                    output.write(buffer, 0, count)
                }
                output.fd.sync()
            }
        } ?: error("无法读取所选文件")
        check(partial.renameTo(target)) { "保存临时文件失败" }
    } finally {
        partial.delete()
    }
}
