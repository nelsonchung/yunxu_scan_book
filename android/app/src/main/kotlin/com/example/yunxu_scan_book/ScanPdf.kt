package com.example.yunxu_scan_book

import java.io.File
import java.io.OutputStream
import java.util.Locale
import kotlin.math.roundToInt

// Stream camera JPEGs directly. Both halves reference the same image object,
// so a long book never needs to retain decoded bitmaps or duplicate page data.
internal class ScanPdf(private val output: OutputStream) {
    private var position = 0L
    private val offsets = mutableListOf(0L)
    private val pages = mutableListOf<Int>()

    private fun write(text: String) {
        val bytes = text.toByteArray(Charsets.US_ASCII)
        output.write(bytes)
        position += bytes.size
    }

    private fun beginObject(): Int {
        offsets.add(position)
        val id = offsets.size
        write("$id 0 obj\n")
        return id
    }

    init {
        write("%PDF-1.4\n")
    }

    fun append(file: File, width: Int, height: Int, orientation: Int, split: Double, rtl: Boolean) {
        require(width > 1 && height > 1)
        val image = beginObject()
        val size = file.length()
        write("<< /Type /XObject /Subtype /Image /Width $width /Height $height " +
            "/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length $size >>\nstream\n")
        val copied = file.inputStream().use { it.copyTo(output) }
        check(copied == size)
        position += copied
        write("\nendstream\nendobj\n")

        // EXIF orientations in PDF's bottom-left coordinate system.
        val transform = when (orientation) {
            2 -> "-1 0 0 1 1 0"
            3 -> "-1 0 0 -1 1 1"
            4 -> "1 0 0 -1 0 1"
            5 -> "0 -1 -1 0 1 1"
            6 -> "0 -1 1 0 0 1"
            7 -> "0 1 1 0 0 0"
            8 -> "0 1 -1 0 1 0"
            else -> "1 0 0 1 0 0"
        }
        val w = if (orientation in 5..8) height else width
        val h = if (orientation in 5..8) width else height
        val cut = (split * w).roundToInt().coerceIn(1, w - 1)
        val ranges = when {
            split == 0.0 -> listOf(0 to w)
            rtl -> listOf(cut to w, 0 to cut)
            else -> listOf(0 to cut, cut to w)
        }
        for ((start, end) in ranges) {
            val commands = "q\n${w / 4.0} 0 0 ${h / 4.0} ${-start / 4.0} 0 cm\n$transform cm\n/Photo Do\nQ\n"
            val content = beginObject()
            write("<< /Length ${commands.length} >>\nstream\n${commands}endstream\nendobj\n")
            pages.add(beginObject())
            write("<< /Type /Page /Parent 1 0 R /MediaBox [0 0 ${(end - start) / 4.0} ${h / 4.0}] " +
                "/Resources << /XObject << /Photo $image 0 R >> >> /Contents $content 0 R >>\nendobj\n")
        }
    }

    fun finish() {
        offsets[0] = position
        write("1 0 obj\n")
        write("<< /Type /Pages /Count ${pages.size} /Kids [")
        for (page in pages) write("$page 0 R ")
        write("] >>\nendobj\n")
        val catalog = beginObject()
        write("<< /Type /Catalog /Pages 1 0 R >>\nendobj\n")
        val xref = position
        write("xref\n0 ${offsets.size + 1}\n0000000000 65535 f \n")
        for (offset in offsets) {
            require(offset < 10_000_000_000L)
            write(String.format(Locale.ROOT, "%010d 00000 n \n", offset))
        }
        write("trailer\n<< /Size ${offsets.size + 1} /Root $catalog 0 R >>\nstartxref\n$xref\n%%EOF\n")
    }
}
