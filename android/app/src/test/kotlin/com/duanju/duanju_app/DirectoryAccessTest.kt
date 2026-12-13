package com.duanju.duanju_app

import java.io.File
import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Test

class DirectoryAccessTest {
    @Test fun createsNestedDirectoryAndCleansProbe() {
        val root = Files.createTempDirectory("watcher-access-").toFile()
        try {
            val directory = File(root, "custom/downloads")
            assertTrue(DirectoryAccess.writable(directory.path))
            assertTrue(directory.isDirectory)
            assertEquals(0, directory.list()!!.size)
        } finally { root.deleteRecursively() }
    }
    @Test fun preservesExistingFilesAndRejectsFileAsDirectory() {
        val root = Files.createTempDirectory("watcher-access-").toFile()
        try {
            val original = File(root, "existing.txt")
            original.writeText("preserved")
            assertTrue(DirectoryAccess.writable(root.path))
            assertEquals("preserved", original.readText())
            assertFalse(DirectoryAccess.writable(original.path))
            assertEquals(1, root.list()!!.size)
        } finally { root.deleteRecursively() }
    }
    @Test fun rejectsRelativeAndVirtualPaths() {
        for (path in listOf("", "relative/downloads", "content://documents/tree/test", "bad\u0000path")) {
            assertFalse(DirectoryAccess.writable(path))
        }
    }
}
