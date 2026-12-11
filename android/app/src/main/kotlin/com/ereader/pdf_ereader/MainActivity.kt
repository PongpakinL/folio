package com.ereader.pdf_ereader

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import androidx.documentfile.provider.DocumentFile
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.ereader.pdf_ereader/saf"
        private const val REQUEST_CODE_OPEN_DOCUMENT_TREE = 41001
    }

    private data class OpenSafDocument(
        val pfd: ParcelFileDescriptor,
        val inputStream: FileInputStream,
        val channel: FileChannel,
        val size: Long
    ) {
        fun closeQuietly() {
            try { channel.close() } catch (_: Exception) {}
            try { inputStream.close() } catch (_: Exception) {}
            try { pfd.close() } catch (_: Exception) {}
        }
    }

    private var pendingPickResult: MethodChannel.Result? = null
    private val ioExecutor = Executors.newCachedThreadPool()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val nextHandleId = AtomicInteger(1)
    private val openDocuments = ConcurrentHashMap<Int, OpenSafDocument>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickFolder" -> handlePickFolder(result)
                    "hasFolderPermission" -> {
                        val treeUriStr = call.argument<String>("treeUri")
                        if (treeUriStr.isNullOrBlank()) {
                            result.success(false)
                        } else {
                            result.success(hasPersistedReadPermission(treeUriStr))
                        }
                    }
                    "scanPdfFiles" -> {
                        val treeUriStr = call.argument<String>("treeUri")
                        if (treeUriStr.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "treeUri is required", null)
                        } else {
                            ioExecutor.execute {
                                try {
                                    val files = scanPdfFilesRecursive(Uri.parse(treeUriStr))
                                    mainHandler.post { result.success(files) }
                                } catch (e: Exception) {
                                    mainHandler.post {
                                        result.error(
                                            "SCAN_ERROR",
                                            e.message ?: "Failed to scan folder",
                                            null
                                        )
                                    }
                                }
                            }
                        }
                    }
                    "renderCoverThumbnail" -> {
                        val documentUriStr = call.argument<String>("documentUri")
                        val targetPath = call.argument<String>("targetPath")
                        val targetWidth = call.argument<Int>("targetWidth") ?: 360
                        if (documentUriStr.isNullOrBlank() || targetPath.isNullOrBlank()) {
                            result.error(
                                "INVALID_ARGS",
                                "documentUri and targetPath are required",
                                null
                            )
                        } else {
                            ioExecutor.execute {
                                try {
                                    val pageCount = renderCoverThumbnailZeroCopy(
                                        Uri.parse(documentUriStr),
                                        File(targetPath),
                                        targetWidth
                                    )
                                    mainHandler.post { result.success(pageCount) }
                                } catch (e: Exception) {
                                    mainHandler.post {
                                        result.error(
                                            "THUMBNAIL_ERROR",
                                            e.message ?: "Failed to render cover thumbnail",
                                            null
                                        )
                                    }
                                }
                            }
                        }
                    }
                    "openDocument" -> {
                        val documentUriStr = call.argument<String>("documentUri")
                        if (documentUriStr.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "documentUri is required", null)
                        } else {
                            ioExecutor.execute {
                                try {
                                    val info = openSafDocument(Uri.parse(documentUriStr))
                                    mainHandler.post { result.success(info) }
                                } catch (e: Exception) {
                                    mainHandler.post {
                                        result.error(
                                            "OPEN_ERROR",
                                            e.message ?: "Failed to open PDF document",
                                            null
                                        )
                                    }
                                }
                            }
                        }
                    }
                    "readDocumentRange" -> {
                        val handle = call.argument<Int>("handle")
                        val position = call.argument<Number>("position")?.toLong()
                        val size = call.argument<Int>("size")
                        if (handle == null || position == null || size == null || size < 0) {
                            result.error(
                                "INVALID_ARGS",
                                "handle, position, and size are required",
                                null
                            )
                        } else {
                            ioExecutor.execute {
                                try {
                                    val bytes = readSafDocumentRange(handle, position, size)
                                    mainHandler.post { result.success(bytes) }
                                } catch (e: Exception) {
                                    mainHandler.post {
                                        result.error(
                                            "READ_ERROR",
                                            e.message ?: "Failed to read PDF bytes",
                                            null
                                        )
                                    }
                                }
                            }
                        }
                    }
                    "closeDocument" -> {
                        val handle = call.argument<Int>("handle")
                        if (handle != null) {
                            openDocuments.remove(handle)?.closeQuietly()
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun handlePickFolder(result: MethodChannel.Result) {
        if (pendingPickResult != null) {
            result.error("ALREADY_ACTIVE", "Folder picker is already open", null)
            return
        }
        pendingPickResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
            )
        }
        @Suppress("DEPRECATION")
        startActivityForResult(intent, REQUEST_CODE_OPEN_DOCUMENT_TREE)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_CODE_OPEN_DOCUMENT_TREE) return

        val callback = pendingPickResult ?: return
        pendingPickResult = null

        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            callback.success(null)
            return
        }

        val treeUri = data.data!!
        try {
            val takeFlags = data.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION
            contentResolver.takePersistableUriPermission(
                treeUri,
                if (takeFlags != 0) takeFlags else Intent.FLAG_GRANT_READ_URI_PERMISSION
            )
        } catch (_: SecurityException) {
            // Some providers may not grant persistable permission; continue with temporary grant.
        }

        val folderName = DocumentFile.fromTreeUri(this, treeUri)?.name ?: "Selected Folder"
        callback.success(
            mapOf(
                "uri" to treeUri.toString(),
                "name" to folderName
            )
        )
    }

    private fun hasPersistedReadPermission(treeUriStr: String): Boolean {
        val target = Uri.parse(treeUriStr)
        return contentResolver.persistedUriPermissions.any { perm ->
            perm.uri == target && perm.isReadPermission
        }
    }

    private fun scanPdfFilesRecursive(treeUri: Uri): List<Map<String, Any>> {
        val results = mutableListOf<Map<String, Any>>()
        val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED
        )

        fun traverse(parentDocId: String, relativeFolder: String) {
            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
            contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
                val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                val sizeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
                val modIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)

                while (cursor.moveToNext()) {
                    if (idIdx < 0 || nameIdx < 0 || mimeIdx < 0) continue
                    val docId = cursor.getString(idIdx) ?: continue
                    val name = cursor.getString(nameIdx) ?: continue
                    val mime = cursor.getString(mimeIdx) ?: ""

                    // Skip hidden folders/files starting with '.'
                    if (name.startsWith(".")) continue

                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                        val nextFolder = if (relativeFolder.isEmpty()) name else "$relativeFolder/$name"
                        traverse(docId, nextFolder)
                    } else if (
                        mime.equals("application/pdf", ignoreCase = true) ||
                        name.endsWith(".pdf", ignoreCase = true)
                    ) {
                        val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                        val size = if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) cursor.getLong(sizeIdx) else 0L
                        val lastModified = if (modIdx >= 0 && !cursor.isNull(modIdx)) cursor.getLong(modIdx) else 0L
                        results.add(
                            mapOf(
                                "uri" to docUri.toString(),
                                "name" to name,
                                "folderPath" to relativeFolder,
                                "sizeBytes" to size,
                                "lastModified" to lastModified
                            )
                        )
                    }
                }
            }
        }

        traverse(rootDocId, "")
        return results
    }

    /**
     * Renders page 1 of a SAF PDF directly from its ParcelFileDescriptor using Android's
     * built-in PdfRenderer without copying the PDF to app storage.
     */
    private fun renderCoverThumbnailZeroCopy(
        documentUri: Uri,
        targetFile: File,
        targetWidth: Int
    ): Int {
        val pfd = contentResolver.openFileDescriptor(documentUri, "r")
            ?: throw IllegalStateException("Unable to open file descriptor for $documentUri")

        pfd.use { descriptor ->
            PdfRenderer(descriptor).use { renderer ->
                val pageCount = renderer.pageCount
                if (pageCount <= 0) return 0

                renderer.openPage(0).use { page ->
                    val width = max(120, targetWidth)
                    val aspect = if (page.width > 0 && page.height > 0) {
                        page.height.toDouble() / page.width.toDouble()
                    } else {
                        1.414
                    }
                    val height = (width * aspect).roundToInt().coerceIn(120, 640)

                    val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                    try {
                        val canvas = Canvas(bitmap)
                        canvas.drawColor(Color.WHITE)
                        page.render(
                            bitmap,
                            null,
                            null,
                            PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY
                        )

                        targetFile.parentFile?.mkdirs()
                        val tempFile = File(targetFile.parentFile, "${targetFile.name}.tmp")
                        FileOutputStream(tempFile).use { out ->
                            bitmap.compress(Bitmap.CompressFormat.JPEG, 80, out)
                            out.flush()
                        }
                        if (targetFile.exists()) {
                            targetFile.delete()
                        }
                        if (!tempFile.renameTo(targetFile)) {
                            tempFile.copyTo(targetFile, overwrite = true)
                            tempFile.delete()
                        }
                    } finally {
                        bitmap.recycle()
                    }
                }
                return pageCount
            }
        }
    }

    private fun openSafDocument(documentUri: Uri): Map<String, Any> {
        val pfd = contentResolver.openFileDescriptor(documentUri, "r")
            ?: throw IllegalStateException("Unable to open file descriptor for $documentUri")
        val inputStream = FileInputStream(pfd.fileDescriptor)
        val channel = inputStream.channel
        val size = try {
            val chSize = channel.size()
            if (chSize > 0L) chSize else pfd.statSize
        } catch (_: Exception) {
            pfd.statSize
        }
        if (size <= 0L) {
            try { channel.close() } catch (_: Exception) {}
            try { inputStream.close() } catch (_: Exception) {}
            try { pfd.close() } catch (_: Exception) {}
            throw IllegalStateException("PDF file is empty or size unavailable")
        }

        val handle = nextHandleId.getAndIncrement()
        openDocuments[handle] = OpenSafDocument(pfd, inputStream, channel, size)
        val candidateFdPath = "/proc/self/fd/${pfd.fd}"
        val fdPath = if (File(candidateFdPath).canRead()) candidateFdPath else null
        return mapOf(
            "handle" to handle,
            "fileSize" to size,
            "fdPath" to (fdPath ?: "")
        )
    }

    private fun readSafDocumentRange(handle: Int, position: Long, size: Int): ByteArray {
        val doc = openDocuments[handle]
            ?: throw IllegalStateException("Document handle $handle is closed")
        if (position >= doc.size || size == 0) {
            return ByteArray(0)
        }
        val toRead = min(size.toLong(), doc.size - position).toInt()
        val array = ByteArray(toRead)
        val buffer = ByteBuffer.wrap(array)

        var totalRead = 0
        var offset = position
        while (totalRead < toRead) {
            val read = doc.channel.read(buffer, offset)
            if (read <= 0) break
            totalRead += read
            offset += read
        }
        return if (totalRead == toRead) array else array.copyOf(totalRead)
    }

    override fun onDestroy() {
        for (doc in openDocuments.values) {
            doc.closeQuietly()
        }
        openDocuments.clear()
        ioExecutor.shutdownNow()
        super.onDestroy()
    }
}
