import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseKeyFile = rootProject.file("key.properties")
val releaseKeys = Properties().apply {
    if (releaseKeyFile.isFile) releaseKeyFile.inputStream().use { load(it) }
}

android {
    namespace = "org.mewx.wenku8_flutter"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.eurekaimer.yohaku"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["wenkuAppLabel"] = "Yohaku"
        // Build libmobi + JNI wrapper for optional offline MOBI import.
        externalNativeBuild.cmake.targets.addAll(listOf("mobi", "wenku_mobi"))
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
        }
    }

    if (releaseKeyFile.isFile) {
        signingConfigs.create("distribution") {
            keyAlias = releaseKeys.getProperty("keyAlias")
            keyPassword = releaseKeys.getProperty("keyPassword")
            storeFile = rootProject.file(requireNotNull(releaseKeys.getProperty("storeFile")))
            storePassword = releaseKeys.getProperty("storePassword")
        }
    }

    buildTypes {
        release {
            proguardFile(file("document-import.pro"))
            // Uses untracked key.properties when present; falls back to debug
            // signing for local verification builds.
            signingConfig = signingConfigs.getByName(
                if (releaseKeyFile.isFile) "distribution" else "debug"
            )
        }
    }

    // Standalone downloads trade install-time extraction for smaller APKs.
    if (providers.gradleProperty("yohakuCompressNativeLibs").orNull == "true") {
        packaging.jniLibs.useLegacyPackaging = true
    }

    // Match native document import libraries to the selected Flutter targets.
    val targets = project.findProperty("target-platform")?.toString()
    if (targets != null) {
        val platformAbis = mapOf(
            "android-arm" to "armeabi-v7a",
            "android-arm64" to "arm64-v8a",
            "android-x64" to "x86_64",
        )
        val targetAbis = targets.split(",").map { platform ->
            platformAbis[platform] ?: error("Unsupported Flutter target platform: $platform")
        }
        // Prebuilt AARs can contribute ABIs that CMake never builds.
        for (abi in platformAbis.values + "x86") {
            if (abi !in targetAbis) packaging.jniLibs.excludes.add("lib/$abi/*.so")
        }
        // Native Flutter plugins run their own CMake builds independently of :app.
        rootProject.subprojects {
            val module = this
            pluginManager.withPlugin("com.android.library") {
                module.extensions.getByType<com.android.build.api.dsl.LibraryExtension>()
                    .defaultConfig.externalNativeBuild.cmake.abiFilters.addAll(targetAbis)
            }
        }
        defaultConfig {
            externalNativeBuild.cmake.abiFilters.addAll(targetAbis)
            // Flutter populates defaultConfig with all ABIs unless it controls APK splits.
            if (project.findProperty("split-per-abi")?.toString()?.toBoolean() != true) {
                ndk.abiFilters.clear()
                ndk.abiFilters.addAll(targetAbis)
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("com.github.albfernandez:juniversalchardet:2.0.4")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs_nio:2.1.5")
}
