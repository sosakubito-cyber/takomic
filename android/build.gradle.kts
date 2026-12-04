plugins {
    id("com.android.application") version "9.5.3" apply false
    id("org.jetbrains.kotlin.plugin.compose") version "2.5.0" apply false
}

// Build outputs go next to the toolchain (e.g. F:\AndroidDev\build) when TAKOMIC_BUILD_DIR is set
// by env.ps1 / env.cmd / env.sh, so the drive that holds the repository stays free.
System.getenv("TAKOMIC_BUILD_DIR")?.takeIf { it.isNotBlank() }?.let { dir ->
    allprojects { layout.buildDirectory.set(file("$dir/${if (this == rootProject) "root" else name}")) }
}
