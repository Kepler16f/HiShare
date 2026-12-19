package com.hashare.hashare

internal data class ReleaseApk(val index: Int, val name: String, val build: Int) {
    companion object {
        fun choose(names: List<String>, abis: List<String>, version: String): ReleaseApk? {
            val aliases = mapOf("arm64-v8a" to "arm64", "armeabi-v7a" to "armv7",
                "x86_64" to "x86_64", "x86" to "x86")
            for (abi in abis) {
                val suffix = aliases[abi] ?: continue
                val pattern = Regex("hAshare-" + Regex.escape(version) + "-([0-9]+)-$suffix[.]apk", RegexOption.IGNORE_CASE)
                names.mapIndexedNotNull { index, name ->
                    pattern.matchEntire(name)?.groupValues?.get(1)?.toIntOrNull()?.let {
                        ReleaseApk(index, name, it)
                    }
                }.maxByOrNull { it.build }?.let { return it }
            }
            return null
        }
    }
}
