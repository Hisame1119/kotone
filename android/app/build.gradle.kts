import java.io.File
import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseSigning = keystorePropertiesFile.exists()
val resolvedKeystoreFile: File? =
    if (hasReleaseSigning) {
        FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
        val rawPath = keystoreProperties.getProperty("storeFile")?.trim().orEmpty()
        val storePasswordVal = keystoreProperties.getProperty("storePassword").orEmpty()
        val keyAliasVal = keystoreProperties.getProperty("keyAlias").orEmpty()
        val keyPasswordVal = keystoreProperties.getProperty("keyPassword").orEmpty()
        if (rawPath.isEmpty() ||
            storePasswordVal.isBlank() ||
            keyAliasVal.isBlank() ||
            keyPasswordVal.isBlank()
        ) {
            throw org.gradle.api.GradleException(
                "android/key.properties is incomplete; storeFile, storePassword, keyAlias, and keyPassword are required.",
            )
        }
        val f = File(rawPath)
        val resolved = if (f.isAbsolute) f else rootProject.file(rawPath)
        if (!resolved.exists()) {
            throw org.gradle.api.GradleException(
                "Keystore file referenced by android/key.properties does not exist: ${resolved.path}",
            )
        }
        resolved
    } else {
        null
    }

val discordSdkAar = file("libs/discord_partner_sdk.aar")
val hasDiscordSdkAar = discordSdkAar.exists()
val hasDiscordSdkSources = file("src/discordSdk/kotlin").exists()
val requireDiscordSdk =
    System.getenv("KOTONE_REQUIRE_DISCORD_SDK") == "true" ||
        project.findProperty("requireDiscordSdk")?.toString() == "true"
if (requireDiscordSdk && (!hasDiscordSdkAar || !hasDiscordSdkSources)) {
    throw org.gradle.api.GradleException(
        "KOTONE_REQUIRE_DISCORD_SDK is enabled, but android/app/libs/discord_partner_sdk.aar or src/discordSdk/kotlin is missing.",
    )
}
val enableDiscordSdk = hasDiscordSdkAar && hasDiscordSdkSources

android {
    namespace = "io.github.hisame1119.ytm_lyrics"
    // The Cast plugin needs 37.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets {
        getByName("main") {
            java.srcDir(
                if (enableDiscordSdk) "src/discordSdk/kotlin" else "src/noDiscordSdk/kotlin",
            )
        }
    }

    if (enableDiscordSdk) {
        buildFeatures {
            prefab = true
        }
        externalNativeBuild {
            cmake {
                path = file("src/main/cpp/CMakeLists.txt")
            }
        }
    }

    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }

    defaultConfig {
        applicationId = "io.github.hisame1119.ytm_lyrics"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        if (enableDiscordSdk) {
            externalNativeBuild {
                cmake {
                    // The SDK exposes a C ABI, so the C++ runtime stays private.
                    arguments("-DANDROID_STL=c++_static")
                    // Match the ABIs shipped by Flutter; the SDK also has x86.
                    abiFilters("arm64-v8a", "armeabi-v7a", "x86_64")
                }
            }
        }
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = resolvedKeystoreFile
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig =
                if (hasReleaseSigning) {
                    signingConfigs.getByName("release")
                } else {
                    signingConfigs.getByName("debug")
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
    if (enableDiscordSdk) {
        implementation(files(discordSdkAar))
    }
}
