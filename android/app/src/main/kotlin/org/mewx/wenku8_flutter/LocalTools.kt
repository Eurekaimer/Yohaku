package org.mewx.wenku8_flutter

import android.app.Activity
import android.Manifest
import android.content.Intent
import android.content.ClipData
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.OpenableColumns
import android.os.Build
import android.view.WindowManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.util.concurrent.Executors
import androidx.core.content.FileProvider

/** Local document export, file sharing, gallery save, and screen wake lock for Yohaku. */
class LocalTools(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private val io = Executors.newSingleThreadExecutor()

    private enum class OpMode { EXPORT_TEXT, IMPORT_TEXT, EXPORT_FILE, IMPORT_FILE }
    private data class Pending(
        val mode: OpMode,
        val result: MethodChannel.Result,
        val exportText: String? = null,
        val sourceFile: File? = null,
    )

    private var pending: Pending? = null
    private var pendingShare: MethodChannel.Result? = null
    private var galleryAwaitingPermission: BookImageStore.Image? = null
    private var closed = false

    companion object {
        private const val REQUEST = 8019
        private const val GALLERY_PERMISSION_REQUEST = 8022
        private const val MAX_TEXT_BYTES = 16 * 1024 * 1024
        private const val MAX_BINARY_BYTES = 512L * 1024 * 1024
    }

    private fun isSafeAppFile(file: File): Boolean {
        val canonical = file.canonicalFile
        val allowedRoots = listOf(
            activity.filesDir.canonicalFile,
            activity.cacheDir.canonicalFile,
            activity.noBackupFilesDir.canonicalFile,
        )
        return canonical.isFile && allowedRoots.any { root ->
            canonical.path.startsWith(root.path + File.separator)
        }
    }

    private fun sanitizeFileName(raw: String, fallback: String): String {
        val cleaned = raw.trim()
            .replace(Regex("[/\\\\:*?\"<>|\\x00-\\x1F]"), "_")
            .take(180)
            .trim('.')
        return cleaned.ifEmpty { fallback }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getKeepScreenOn" -> result.success(
                activity.window.attributes.flags and WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON != 0
            )
            "keepScreenOn" -> {
                if (call.arguments == true) {
                    activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                } else {
                    activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
                result.success(null)
            }
            "shareText" -> {
                val text = call.argument<String>("text") ?: ""
                if (text.isBlank() || text.length > 20000) {
                    result.error("input", "Invalid share text", null)
                } else try {
                    activity.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply {
                        type = "text/plain"
                        putExtra(Intent.EXTRA_TEXT, text)
                    }, "分享"))
                    result.success(null)
                } catch (_: Exception) {
                    result.error("share", "Share sheet did not open", null)
                }
            }
            "shareFile" -> {
                if (pendingShare != null || pending != null || closed) {
                    result.error("busy", "A document or share operation is already active", null)
                    return
                }
                val path = call.argument<String>("path") ?: ""
                val fileName = sanitizeFileName(call.argument<String>("name") ?: "book.epub", "book.epub")
                val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                val source = File(path)
                if (!isSafeAppFile(source)) {
                    result.error("input", "原始文件不存在或不可访问", null)
                    return
                }
                pendingShare = result
                io.execute {
                    try {
                        val shareDir = File(activity.cacheDir, "shared_books").apply { mkdirs() }
                        shareDir.listFiles()?.filter {
                            it.lastModified() < System.currentTimeMillis() - 12 * 60 * 60 * 1000
                        }?.forEach { it.deleteRecursively() }
                        val slot = File(shareDir, "s-${System.currentTimeMillis()}").apply { mkdirs() }
                        val staged = File(slot, fileName)
                        source.inputStream().use { ins ->
                            staged.outputStream().use { out -> ins.copyTo(out, 65536) }
                        }
                        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", staged)
                        activity.runOnUiThread {
                            if (closed || pendingShare !== result) return@runOnUiThread
                            pendingShare = null
                            try {
                                val intent = Intent(Intent.ACTION_SEND).apply {
                                    type = mimeType
                                    putExtra(Intent.EXTRA_STREAM, uri)
                                    putExtra(Intent.EXTRA_TITLE, fileName)
                                    clipData = ClipData.newUri(activity.contentResolver, fileName, uri)
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                }
                                activity.startActivity(Intent.createChooser(intent, "分享文件"))
                                result.success(true)
                            } catch (_: Exception) {
                                result.error("share", "无法打开系统分享面板", null)
                            }
                        }
                    } catch (_: Exception) {
                        activity.runOnUiThread {
                            if (!closed && pendingShare === result) {
                                pendingShare = null
                                result.error("share", "准备分享文件失败", null)
                            }
                        }
                    }
                }
            }
            "exportFile" -> {
                if (pending != null || pendingShare != null || closed) {
                    result.error("busy", "A document operation is already active", null)
                    return
                }
                val path = call.argument<String>("path") ?: ""
                val fileName = sanitizeFileName(call.argument<String>("name") ?: "export.bin", "export.bin")
                val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                val source = File(path)
                if (!isSafeAppFile(source)) {
                    result.error("input", "待导出文件不存在或不可访问", null)
                    return
                }
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = mimeType
                    putExtra(Intent.EXTRA_TITLE, fileName)
                }
                pending = Pending(OpMode.EXPORT_FILE, result, sourceFile = source)
                try {
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(intent, REQUEST)
                } catch (_: Exception) {
                    pending = null
                    result.error("picker", "系统文件保存选择器不可用", null)
                }
            }
            "importFile" -> {
                if (pending != null || pendingShare != null || closed) {
                    result.error("busy", "A document operation is already active", null)
                    return
                }
                val mimeTypes = call.argument<List<String>>("mimeTypes")
                    ?.filter { it.isNotBlank() }
                    ?.toTypedArray()
                    ?: arrayOf("application/json", "application/zip", "application/x-zip-compressed", "application/octet-stream", "text/plain")
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    type = "*/*"
                    putExtra(Intent.EXTRA_MIME_TYPES, mimeTypes)
                }
                pending = Pending(OpMode.IMPORT_FILE, result)
                try {
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(intent, REQUEST)
                } catch (_: Exception) {
                    pending = null
                    result.error("picker", "系统文件选择器不可用", null)
                }
            }
            "shareImage" -> {
                val bytes = call.argument<ByteArray>("bytes")
                if (pendingShare != null || pending != null || closed) {
                    result.error("busy", "A document or share operation is already active", null)
                    return
                }
                if (!QuoteCardImage.valid(bytes)) {
                    result.error("input", "Invalid excerpt image", null)
                    return
                }
                pendingShare = result
                io.execute {
                    try {
                        val directory = File(activity.cacheDir, "quote_cards").apply { mkdirs() }
                        directory.listFiles()?.filter {
                            it.isFile && it.extension == "png" && it.lastModified() < System.currentTimeMillis() - 24 * 60 * 60 * 1000
                        }?.forEach { it.delete() }
                        val file = File.createTempFile("excerpt-", ".png", directory)
                        file.writeBytes(bytes!!)
                        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", file)
                        activity.runOnUiThread {
                            if (closed || pendingShare !== result) return@runOnUiThread
                            pendingShare = null
                            try {
                                val intent = Intent(Intent.ACTION_SEND).apply {
                                    type = "image/png"
                                    putExtra(Intent.EXTRA_STREAM, uri)
                                    clipData = ClipData.newUri(activity.contentResolver, "阅读摘录", uri)
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                }
                                activity.startActivity(Intent.createChooser(intent, "分享摘录"))
                                result.success(null)
                            } catch (_: Exception) {
                                result.error("share", "Share sheet did not open", null)
                            }
                        }
                    } catch (_: Exception) {
                        activity.runOnUiThread {
                            if (!closed && pendingShare === result) {
                                pendingShare = null
                                result.error("share", "Image could not be prepared", null)
                            }
                        }
                    }
                }
            }
            "saveImageToGallery", "exportImage", "saveBookImage" -> {
                if (pending != null || pendingShare != null || closed) {
                    result.error("busy", "请先完成当前图片、文件或分享操作", null)
                    return
                }
                val image = try {
                    if (call.method == "saveBookImage") {
                        BookImageStore.image(call.argument<ByteArray>("bytes"), call.argument<String>("name"))
                    } else {
                        BookImageStore.renderedImage(call.argument<ByteArray>("bytes"), call.argument<String>("name"))
                    }
                } catch (_: Exception) {
                    result.error("gallery_input", "图片格式或大小无效", null)
                    return
                }
                pendingShare = result
                if (Build.VERSION.SDK_INT <= 28 &&
                    activity.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED
                ) {
                    galleryAwaitingPermission = image
                    try {
                        activity.requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), GALLERY_PERMISSION_REQUEST)
                    } catch (_: Exception) {
                        galleryAwaitingPermission = null
                        pendingShare = null
                        result.error("gallery_permission", "无法获得相册写入权限，请在系统设置中允许后重试", null)
                    }
                } else saveGallery(image, result)
            }
            "exportBackup", "importBackup" -> {
                if (pending != null || pendingShare != null || closed) {
                    result.error("busy", "A document operation is already active", null)
                    return
                }
                val text = if (call.method == "exportBackup") call.argument<String>("text") else null
                if (call.method == "exportBackup" && (text == null || text.toByteArray(Charsets.UTF_8).size > MAX_TEXT_BYTES)) {
                    result.error("size", "Backup exceeds the document limit", null)
                    return
                }
                val intent = Intent(if (text == null) Intent.ACTION_OPEN_DOCUMENT else Intent.ACTION_CREATE_DOCUMENT).apply {
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = if (text == null) "*/*" else "application/json"
                    if (text == null) {
                        putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/json", "text/plain", "application/octet-stream"))
                    } else {
                        putExtra(Intent.EXTRA_TITLE, call.argument<String>("name") ?: "yohaku-backup.json")
                    }
                }
                pending = Pending(if (text == null) OpMode.IMPORT_TEXT else OpMode.EXPORT_TEXT, result, exportText = text)
                try {
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(intent, REQUEST)
                } catch (_: Exception) {
                    pending = null
                    result.error("picker", "Document picker could not open", null)
                }
            }
            else -> result.notImplemented()
        }
    }

    fun onRequestPermissionsResult(request: Int): Boolean {
        if (request != GALLERY_PERMISSION_REQUEST) return false
        val image = galleryAwaitingPermission ?: return true
        galleryAwaitingPermission = null
        val result = pendingShare ?: return true
        if (closed) return true
        if (activity.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED) {
            saveGallery(image, result)
        } else {
            pendingShare = null
            result.error("gallery_permission", "未允许保存到相册，请在系统设置中允许存储权限后重试", null)
        }
        return true
    }

    private fun saveGallery(image: BookImageStore.Image, result: MethodChannel.Result) {
        io.execute {
            var error: Exception? = null
            try { BookImageStore.save(activity, image) } catch (failure: Exception) { error = failure }
            activity.runOnUiThread {
                if (closed || pendingShare !== result) return@runOnUiThread
                pendingShare = null
                when (error) {
                    null -> result.success(true)
                    is SecurityException -> result.error("gallery_permission", "未允许保存到相册，请在系统设置中允许后重试", null)
                    else -> result.error("gallery_save", "图片未保存到相册，请检查可用空间后重试", null)
                }
            }
        }
    }

    private fun queryDisplayName(uri: Uri): String =
        activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        } ?: "import.bin"

    fun onActivityResult(request: Int, code: Int, data: Intent?): Boolean {
        if (request != REQUEST) return false
        val operation = pending ?: return true
        val uri = data?.data
        if (code != Activity.RESULT_OK || uri == null) {
            pending = null
            val cancelled: Any? = when (operation.mode) {
                OpMode.EXPORT_TEXT, OpMode.EXPORT_FILE -> false
                OpMode.IMPORT_TEXT, OpMode.IMPORT_FILE -> null
            }
            operation.result.success(cancelled)
            return true
        }
        io.execute {
            try {
                val response: Any = when (operation.mode) {
                    OpMode.EXPORT_TEXT -> {
                        activity.contentResolver.openOutputStream(uri, "wt")?.use { output ->
                            output.write(operation.exportText!!.toByteArray(Charsets.UTF_8))
                            output.flush()
                        } ?: throw IllegalStateException("Document is not writable")
                        true
                    }
                    OpMode.EXPORT_FILE -> {
                        val source = operation.sourceFile ?: throw IllegalStateException("Missing source file")
                        activity.contentResolver.openOutputStream(uri, "wt")?.use { output ->
                            source.inputStream().use { input -> input.copyTo(output, 65536) }
                            output.flush()
                        } ?: throw IllegalStateException("Document is not writable")
                        true
                    }
                    OpMode.IMPORT_TEXT -> {
                        val bytes = ByteArrayOutputStream()
                        activity.contentResolver.openInputStream(uri)?.use { input ->
                            val buffer = ByteArray(8192)
                            while (true) {
                                val count = input.read(buffer)
                                if (count < 0) break
                                if (bytes.size() + count > MAX_TEXT_BYTES) throw IllegalArgumentException("Document is too large")
                                bytes.write(buffer, 0, count)
                            }
                        } ?: throw IllegalStateException("Document is not readable")
                        Charsets.UTF_8.newDecoder()
                            .onMalformedInput(CodingErrorAction.REPORT)
                            .onUnmappableCharacter(CodingErrorAction.REPORT)
                            .decode(ByteBuffer.wrap(bytes.toByteArray())).toString()
                    }
                    OpMode.IMPORT_FILE -> {
                        val importDir = File(activity.cacheDir, "imported_backups").apply { mkdirs() }
                        val target = File.createTempFile("backup-", ".bin", importDir)
                        var total = 0L
                        try {
                            activity.contentResolver.openInputStream(uri)?.use { input ->
                                target.outputStream().use { out ->
                                    val buffer = ByteArray(65536)
                                    while (true) {
                                        val count = input.read(buffer)
                                        if (count < 0) break
                                        total += count
                                        if (total > MAX_BINARY_BYTES) throw IllegalArgumentException("备份文件超过 512 MiB 上限")
                                        out.write(buffer, 0, count)
                                    }
                                    out.flush()
                                }
                            } ?: throw IllegalStateException("Document is not readable")
                        } catch (e: Exception) {
                            target.delete()
                            throw e
                        }
                        mapOf("path" to target.path, "name" to queryDisplayName(uri), "size" to total)
                    }
                }
                activity.runOnUiThread {
                    if (!closed) {
                        pending = null
                        operation.result.success(response)
                    }
                }
            } catch (error: Exception) {
                activity.runOnUiThread {
                    if (!closed) {
                        pending = null
                        operation.result.error("document", error.message ?: "Document read or write failed", null)
                    }
                }
            }
        }
        return true
    }

    fun close() {
        closed = true
        pending?.result?.error("closed", "Document operation closed", null)
        pending = null
        pendingShare?.error("closed", "Share operation closed", null)
        pendingShare = null
        galleryAwaitingPermission = null
        io.shutdown()
    }
}
