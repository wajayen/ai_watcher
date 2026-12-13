package com.duanju.duanju_app

import java.io.File
import java.io.FileOutputStream

object DirectoryAccess {
    fun writable(path: String): Boolean {
        val directory = File(path)
        if (!directory.isAbsolute || path.contains('\u0000')) return false
        var probe: File? = null
        var renamed: File? = null
        return try {
            if (!directory.exists() && !directory.mkdirs()) return false
            if (!directory.isDirectory || directory.list() == null) return false
            probe = File.createTempFile(".watcher-access-", ".tmp", directory)
            FileOutputStream(probe).use { it.write(byteArrayOf(3, 7, 9)); it.fd.sync() }
            if (!probe.readBytes().contentEquals(byteArrayOf(3, 7, 9))) return false
            renamed = File(directory, probe.name + ".renamed")
            if (!probe.renameTo(renamed)) return false
            renamed.delete()
        } catch (_: Exception) {
            false
        } finally {
            probe?.delete()
            renamed?.delete()
        }
    }
}
