package com.hashare.hashare

import org.junit.Assert.*
import org.junit.Test

class ReleaseApkTest {
    @Test fun matchesExactArchitectureAndBuild() {
        val names = listOf("arm64", "armv7", "x86", "x86_64", "x86-debug").map {
            "hAshare-0.2.0-27-$it.apk"
        } + listOf("hAshare-0.2.0-28-x86.apk","hAshare-0.1.3-99-x86.apk")
        assertEquals(28, ReleaseApk.choose(names, listOf("x86"), "0.2.0")?.build)
        assertEquals(3, ReleaseApk.choose(names, listOf("x86_64","x86"), "0.2.0")?.index)
        assertEquals(1, ReleaseApk.choose(names, listOf("armeabi-v7a"), "0.2.0")?.index)
        assertEquals(0, ReleaseApk.choose(names, listOf("arm64-v8a"), "0.2.0")?.index)
        assertNull(ReleaseApk.choose(names, listOf("mips"), "0.2.0"))
        assertNull(ReleaseApk.choose(names.takeLast(3), listOf("x86_64"), "0.2.0"))
    }
}
